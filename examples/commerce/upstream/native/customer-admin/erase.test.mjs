// Native Admin customer deletion and identity erase: the two pinned declarations in
// ./erase-cases.mts, taken byte for byte from the commit in ../../sources.json and run against the
// market server only, the way the rest of native/ works.
//
// The pinned suite reaches into the auth module because Jest runs inside the Medusa process, and it
// reads auth_identity_id out of the JWT its auth provider mints. Neither holds here: the server is a
// separate process and native tokens are opaque, so the runner supplies two observers and each one
// reports only what the server really stored.
//
//   container.resolve(Modules.AUTH) answers with rows read out of the auth tables themselves,
//   selected by identity id and by provider entity_id. Nothing is synthesised: a row the case needs
//   is either there or the case fails.
//   jwt.decode(token) resolves the identity through the email the runner watched go into the register
//   request of that same case, because an opaque token carries nothing to decode. Exactly one
//   identity has to match, so a server that links identities differently fails here instead of
//   silently handing the case an id that matches nothing.
//
// The database is reached with the same local psql the suite launcher already uses, with every value
// passed as a psql variable so no case data is ever spliced into SQL text.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {beforeEach, describe} from "node:test"
import {cases} from "./erase-cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders, storeHeaders}] = directories()

const psql = (sql, vars = []) => execFileSync("psql",
  ["-Xq", "-At", "-v", "ON_ERROR_STOP=1", ...vars.flatMap((name) => ["-v", name]), "-c", sql],
  {encoding:"utf8"}).trim()

// Schema-agnostic on purpose: the identity rows live in whichever schema the server owns, and a name
// the runner invented would make every assertion below vacuous.
let identityTable, providerTable
const locate = (name) => {
  const found = psql("SELECT quote_ident(n.nspname)||'.'||quote_ident(c.relname) FROM pg_class c"
    + " JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','market')"
    + ` AND c.relname = '${name}' AND c.relkind = 'r'`
    + " ORDER BY array_position(ARRAY['public','market'],n.nspname) LIMIT 1")
  assert.ok(found, `native keeps no ${name} table`)
  return found
}

const Modules = {AUTH: "auth"}

// The pinned bodies call three auth-module methods. Each is answered from the stored rows.
const authModule = {
  async retrieveAuthIdentity(id) {
    identityTable ??= locate("auth_identity")
    const row = psql(`SELECT jsonb_build_object('id',a.id,'app_metadata',a.app_metadata)`
      + ` FROM ${identityTable} a WHERE a.id = :'id' AND a.deleted_at IS NULL`, ["id=" + id])
    // Upstream expects this to reject once the customer was the identity's only actor.
    if (!row) throw new Error("no auth identity " + id)
    return JSON.parse(row)
  },
  async listProviderIdentities(filter) {
    providerTable ??= locate("provider_identity")
    const out = psql(`SELECT json_agg(jsonb_build_object('id',p.id,'entity_id',p.entity_id))`
      + ` FROM ${providerTable} p WHERE p.entity_id = :'entity' AND p.deleted_at IS NULL`,
      ["entity=" + filter.entity_id])
    return out ? JSON.parse(out) : []
  },
  async updateAuthIdentities({id, app_metadata}) {
    identityTable ??= locate("auth_identity")
    psql(`UPDATE ${identityTable} a SET app_metadata =`
      + " COALESCE(a.app_metadata,'{}'::jsonb) || :'patch'::jsonb, updated_at = CURRENT_TIMESTAMP"
      + " WHERE a.id = :'id'", ["id=" + id, "patch=" + JSON.stringify(app_metadata)])
  },
}
const container = {
  resolve(name) {
    assert.equal(name, Modules.AUTH, "the runner can only answer for the auth module")
    return authModule
  },
}

// The register request is the only place the case's email is visible to the runner, and it is the
// same value the pinned body later queries provider identities by.
const issued = []
api.interceptors.response.use((response) => {
  if (response.config.method !== "post"
      || !/^\/auth\/customer\/[^/]+\/register$/.test(response.config.url ?? "")) return response
  let email
  try { email = JSON.parse(response.config.data).email } catch { /* keep undefined */ }
  issued.push({token: response.data?.token, email})
  return response
})
const jwt = {
  decode(token) {
    const entry = issued.find((row) => row.token === token)
    assert.ok(entry?.email, "the runner never saw the register request that minted this token")
    providerTable ??= locate("provider_identity")
    identityTable ??= locate("auth_identity")
    const rows = psql(`SELECT a.id FROM ${identityTable} a JOIN ${providerTable} p`
      + " ON p.auth_identity_id = a.id"
      + " WHERE p.entity_id = :'entity' AND a.deleted_at IS NULL", ["entity=" + entry.email])
    const ids = rows ? rows.split("\n") : []
    assert.equal(ids.length, 1,
      `native linked ${entry.email} to ${ids.length} auth identities, expected 1`)
    return {auth_identity_id: ids[0]}
  },
}

describe("native Admin customer deletion", () => {
  beforeEach(() => {
    // Each pinned body registers its own shopper with its own email, so no shared fixture is seeded
    // and no leftover row can settle an assertion about the identity it creates.
    issued.length = 0
  })
  cases({api, adminHeaders, storeHeaders, jwt, Modules, container})
})
