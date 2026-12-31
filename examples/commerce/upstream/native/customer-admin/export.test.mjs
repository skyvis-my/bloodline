// Native Admin customer export: the three pinned declarations in ./export-cases.mjs, taken byte for
// byte from the commit in ../../sources.json and run against the market server only, the way the rest
// of native/ works. The Jest runner, its database snapshot, its in-process event bus and its
// temporary-directory file reader are replaced here by seeding through Admin HTTP, so every setup
// request below sends the pinned body and reads the pinned envelope key: a server that refuses it
// fails the case instead of being handed a substitute shape.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {afterEach, beforeEach, describe} from "node:test"
import {cases} from "./export-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// Upstream getCSVContents maps the notification file URL onto a file in the Jest host's temporary
// directory and reads it with fs/promises. The native server keeps the exported sheet in its own
// artifact store, so the URL is fetched over Admin HTTP and the stored text is returned unchanged:
// the pinned bodies do their own JSON.parse and csv2json on it.
const readExportFile = async (url) => {
  const {data} = await api.get(url, adminHeaders)
  const content = typeof data === "string" ? data : data?.artifact?.content ?? data?.content
  assert.equal(typeof content, "string", "native answered no export file for " + url)
  return content
}

// The pinned suite decodes csv with json-2-csv csv2json, whose default parseValue runs JSON.parse on
// every field. That package is not a dependency of this harness and adding it would edit the shared
// upstream/package.json, so this keeps the same RFC 4180 splitting and the same typing, including ""
// staying "" and true becoming true.
const typed = (value) => {
  try { return JSON.parse(value) } catch { return value }
}
function csv2json(text) {
  const rows = []
  let row = [], value = "", quoted = false, at = 0
  while (at < text.length) {
    const char = text[at]
    if (quoted) {
      if (char !== "\"") { value += char; at++; continue }
      if (text[at + 1] === "\"") { value += "\""; at += 2; continue }
      quoted = false; at++; continue
    }
    if (char === "\"" && value === "") { quoted = true; at++; continue }
    if (char === ",") { row.push(value); value = ""; at++; continue }
    if (char === "\r") { at++; continue }
    if (char === "\n") { row.push(value); rows.push(row); row = []; value = ""; at++; continue }
    value += char; at++
  }
  if (value !== "" || row.length) { row.push(value); rows.push(row) }
  const header = rows.shift() ?? []
  return rows.map((fields) => Object.fromEntries(header.map((name, index) => [name, typed(fields[index] ?? "")])))
}

// The pinned bodies assert notifications.length is exactly 1, so the feed really has to start empty;
// a Jest snapshot is not available here. The notification table is looked up rather than assumed, and
// a server that keeps its feed somewhere the runner cannot see fails the case instead of asserting
// against a feed the export never wrote to.
let feedTable
const locate = (candidates) => {
  const found = execFileSync("psql", ["-Xq", "-At", "-v", "ON_ERROR_STOP=1", "-c",
    "SELECT quote_ident(n.nspname)||'.'||quote_ident(c.relname) FROM pg_class c JOIN pg_namespace n"
    + " ON n.oid=c.relnamespace WHERE n.nspname IN ('public','market') AND c.relname IN ("
    + candidates.map((name) => "'" + name + "'").join(",") + ") AND c.relkind IN ('r','v')"
    + " ORDER BY array_position(ARRAY['public','market'],n.nspname) LIMIT 1"],
  {encoding:"utf8"}).trim()
  assert.ok(found, "native keeps no notification table named " + candidates.join(" or "))
  return found
}
const clearFeed = async () => {
  feedTable ??= locate(["notification", "notifications"])
  execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-c", "DELETE FROM " + feedTable],
    {encoding:"utf8"})
  const {data} = await api.get("/admin/notifications", adminHeaders)
  assert.equal((data?.notifications ?? []).length, 0, "the Admin notification feed did not empty")
}

// Upstream blocks on the in-process event bus until export-customers' notification subscriber
// finishes. There is no bus here, so the wait observes the row that subscriber writes: a record in
// the Admin notification feed, which clearFeed has already emptied. A server whose subscriber never
// runs fails the case on the event it is waiting for rather than hanging.
const BUDGET = 20000
const Modules = {NOTIFICATION: "notification", AUTH: "auth"}
const CommonEvents = {CREATED: "created"}
const eventBus = {
  async wait() {
    const started = Date.now()
    for (;;) {
      const {data} = await api.get("/admin/notifications", adminHeaders).catch(() => ({}))
      if ((data?.notifications ?? []).length) return
      if (Date.now() - started > BUDGET) {
        assert.fail("native emitted no notification.created for the customer export")
      }
      await new Promise((resolve) => setTimeout(resolve, 250))
    }
  },
}
const TestEventUtils = {
  waitSubscribersExecution(event, bus) {
    assert.equal(event, Modules.NOTIFICATION + ".notification." + CommonEvents.CREATED,
      "the runner can only observe the notification created subscriber")
    return bus.wait()
  },
}

const created = []
api.interceptors.response.use((response) => {
  if (response.config.method === "post" && response.config.url === "/admin/customers") {
    const id = response.data?.customer?.id
    if (id) created.push("/admin/customers/" + id)
  }
  return response
})

describe("native Admin customer export", () => {
  const customer = {}
  const otherCustomer = {}
  const seed = async () => {
    // The pinned beforeAll bodies, sent as written.
    const jane = (await api.post("/admin/customers", {
      email: "jane@example.com", first_name: "Jane", last_name: "Doe", company_name: "Acme",
    }, adminHeaders)).data.customer
    assert.ok(jane?.id, "native refused the pinned customer body")
    Object.assign(customer, jane)
    const address = await api.post(`/admin/customers/${jane.id}/addresses`, {
      first_name: "Jane", last_name: "Doe", address_1: "123 Main St", city: "Berlin",
      country_code: "de", postal_code: "10115",
    }, adminHeaders)
    assert.equal(address.status, 200, "native refused the pinned address body")
    const john = (await api.post("/admin/customers", {
      email: "john@example.com", first_name: "John", last_name: "Smith",
    }, adminHeaders)).data.customer
    assert.ok(john?.id, "native refused the second pinned customer body")
    Object.assign(otherCustomer, john)
  }
  const emptyCustomers = async () => {
    const {data} = await api.get("/admin/customers?limit=200", adminHeaders)
    for (const row of data?.customers ?? []) {
      await api.delete("/admin/customers/" + row.id, adminHeaders).catch(() => {})
    }
    const rest = await api.get("/admin/customers?limit=200", adminHeaders)
    assert.equal((rest.data?.customers ?? []).length, 0, "the customer table did not empty")
  }
  beforeEach(async () => {
    await emptyCustomers()
    await clearFeed()
    await seed()
  })
  afterEach(async () => {
    while (created.length) await api.delete(created.pop(), adminHeaders).catch(() => {})
  })
  cases({api, adminHeaders, customer, otherCustomer, Modules, CommonEvents, TestEventUtils,
    eventBus, readExportFile, csv2json})
})
