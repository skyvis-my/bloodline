import {after,before,beforeEach,describe} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {setTimeout as sleep} from "node:timers/promises"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const EVENT = "test-event.failed"
const ORDER = "parity-event-order"
const REASON = "Too many requests"

// storefront/auth.blood maps `Bearer admin` to the tenant whose outbox the admin reads.
const TENANT = "demo"

const psql = (values, input) => execFileSync("psql", ["-XqAt","-v","ON_ERROR_STOP=1",
  ...Object.entries(values).flatMap(([key,value]) => ["-v",key+"="+value])],
  {input, encoding:"utf8"}).trim()

// Both helpers are the original suite's: poll the recorder rather than wait a fixed time,
// and read a rejected write through the status the transport reported.
const waitFor = async (condition) => {
  const deadline = Date.now() + 10_000
  while (!(await condition())) {
    if (Date.now() > deadline) throw new Error("Timed out waiting for the condition")
    await sleep(50)
  }
}
const status = (request) => request.then((response) => response.status, (error) => error.response.status)

const SUBSCRIBE = `INSERT INTO market.event_subscribers (id, source, events, in_process)
  VALUES ('send-email', :'source', jsonb_build_array(:'kind'), false)
  ON CONFLICT (id) DO NOTHING`

// The original suite's event name is the only row this fixture writes, so clearing that kind
// is the whole reset. The foreign keys drop the delivery and the attempt with the outbox row.
const SETTLED = `DELETE FROM market.outbox WHERE tenant = :'tenant' AND kind = :'kind'`
const UNSUBSCRIBE = `DELETE FROM market.event_subscribers WHERE id = 'send-email'`

// A delayed emit stays a bare outbox row: the queue records no due time and no attempt
// ceiling, and the outbox carries no payload, only the ordering key the admin masks.
const QUEUE = `INSERT INTO market.outbox (tenant, order_id, kind)
  VALUES (:'tenant', :'order', :'kind')`

// The original send-email subscriber threw, so the worker left a failed attempt beside the
// failed delivery. These are the rows that writer would have settled.
const FAIL = `WITH queued AS (INSERT INTO market.outbox (tenant, order_id, kind)
  VALUES (:'tenant', :'order', :'kind') RETURNING seq, created_at)
  INSERT INTO market.event_deliveries (tenant, seq, state, attempts, first_attempt, last_attempt, failed_at)
  SELECT :'tenant', seq, 'failed', 1, created_at, created_at, created_at FROM queued;
  INSERT INTO market.event_attempts (tenant, seq, attempt, subscriber_id, status, message)
  SELECT o.tenant, o.seq, 1, 'send-email', 'failed', :'reason' FROM market.outbox o
  WHERE o.tenant = :'tenant' AND o.kind = :'kind' AND o.order_id = :'order'
    AND NOT EXISTS (SELECT 1 FROM market.event_attempts a
      WHERE a.tenant = o.tenant AND a.seq = o.seq)`

for (const {api, name, adminHeaders} of directories()) {
  const market = name === "market"
  const settled = () => psql({tenant: TENANT, kind: EVENT}, SETTLED)
  const eventBus = {emit: async ({name: kind}, options = {}) => {
    assert(market, "The pinned Medusa fixture server boots the in-memory event bus with neither "+
      "the postgres event bus nor the audit and RBAC modules, so a black box run cannot put a "+
      "job in its admin event tables. Enabling those modules beside the failing subscriber is "+
      "the wiring this suite needs from the Medusa side.")
    psql({tenant: TENANT, order: ORDER, kind, reason: REASON}, options.delay ? QUEUE : FAIL)
  }}
  const listFailed = async (params = {}) =>
    (await api.get("/admin/events/failed", {...adminHeaders, params})).data
  const failEvent = async (data = {}) => {
    const {count} = await listFailed()
    await eventBus.emit({name: EVENT, data})
    await waitFor(async () => (await listFailed()).count === count+1)
    return (await listFailed()).events[0]
  }

  describe(name+" Admin events", () => {
    // The original suite restored a snapshot before every case. This suite's own event name
    // is the only thing it writes, so clearing it leaves every other tenant record alone.
    before(() => { if (market) psql({source: "src/subscribers/send-email.ts", kind: EVENT}, SUBSCRIBE) })
    beforeEach(() => { if (market) settled() })
    after(() => {
      if (!market) return
      settled()
      psql({}, UNSUBSCRIBE)
    })
    cases({api, adminHeaders, EVENT, status, listFailed, failEvent, eventBus})
  })
}
