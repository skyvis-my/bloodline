// Native Admin invite token rejection: the three pinned declarations in ./invitations-cases.mjs,
// taken byte for byte from the commit in ../../sources.json and run against the market server only,
// the way the rest of native/ works.
//
// These three declarations need no in-process module, so the only replacement here is the one SQL
// statement the expired-token body sends through dbConnection.raw. The runner recognises that
// statement and nothing else: an unexpected statement fails the case rather than being run against
// the server's database, and the invite id arrives as a psql variable so no value is spliced into SQL
// text.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {afterEach, beforeEach, describe} from "node:test"
import {cases} from "./invitations-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// The invite table is looked up instead of assumed, so a server that stores invites somewhere the
// runner cannot reach fails here rather than leaving the expiry untouched and the case green.
let inviteTable
const locate = () => {
  const found = execFileSync("psql", ["-Xq", "-At", "-v", "ON_ERROR_STOP=1", "-c",
    "SELECT quote_ident(n.nspname)||'.'||quote_ident(c.relname) FROM pg_class c"
    + " JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','market')"
    + " AND c.relname IN ('invite','invites') AND c.relkind = 'r'"
    + " ORDER BY array_position(ARRAY['public','market'],n.nspname) LIMIT 1"],
  {encoding:"utf8"}).trim()
  assert.ok(found, "native keeps no invite table")
  return found
}

const EXPIRED = /^\s*UPDATE\s+"?invite"? SET expires_at\s*=\s*NOW\(\)\s*-\s*INTERVAL '1 day'"? WHERE id = \?\s*$/
const dbConnection = {
  raw(statement, params = []) {
    if (EXPIRED.test(statement)) {
      inviteTable ??= locate()
      execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-v", "id=" + params[0], "-c",
        `UPDATE ${inviteTable} SET expires_at = NOW() - INTERVAL '1 day' WHERE id = :'id'`],
        {encoding:"utf8"})
      return
    }
    assert.fail("the runner only implements the expired-token update, got: " + statement)
  },
}

describe("native Admin invite token rejection", () => {
  const invite = {}
  // Upstream snapshots a database holding exactly one invite, created in beforeAll. The feed is
  // shared here, so each case starts from an empty table and recreates that one record.
  const clear = async () => {
    const {data} = await api.get("/admin/invites", adminHeaders).catch(() => ({}))
    for (const row of data?.invites ?? []) {
      await api.delete("/admin/invites/" + row.id, adminHeaders).catch(() => {})
    }
  }
  beforeEach(async () => {
    await clear()
    const created = await api.post("/admin/invites",
      {email: "invite@medusa-commerce.com"}, adminHeaders)
    assert.equal(created.status, 200, "native refused the pinned invite body")
    for (const key of Object.keys(invite)) delete invite[key]
    Object.assign(invite, created.data.invite)
    assert.ok(invite.id && invite.token, "native returned an invite without an id or a token")
  })
  afterEach(clear)
  cases({api, invite, dbConnection})
})
