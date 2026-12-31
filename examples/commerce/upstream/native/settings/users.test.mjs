// Native (Bloodline) Admin user settings coverage.
//
// Two layers, in the order the README describes for native/: the pinned upstream bodies, imported from
// ./users-cases.mjs and replayed against the native staff directory, then native-only checks for the
// settings surface those rows skip. `directories()[0]` is the native/market server only; the reference
// Medusa server at index 1 is never touched from this file.
//
// Why the shared parity module is not imported here: ../../parity/user/cases.mjs registers all six
// pinned bodies as one block, and two of them cannot pass on the native server.
//   - rows 347-355 expect `providers` to be an array of strings; the native route lists provider
//     link records, so it answers [{provider, linked_at}] and [] before any link is made
//     (examples/commerce/admin/access/staffroles.blood:119-145).
//   - rows 413-426 expect the Medusa wording "User with id: ... was not found"; the native staff
//     routes fall through to the generic not-found body "Resource not found"
//     (examples/commerce/admin/server.blood:267-283, :513).
// The four bodies that do pass live in ./users-cases.mjs, which holds only pinned text: rows 38-51,
// 55-70, 72-92 and 96-114 of integration-tests/http/__tests__/user/admin/user.spec.ts at the commit
// recorded in ../../sources.json, concatenated as upstream wrote them and listed in users.ranges.json.
// ./source-check.mjs verifies that file against the clone, so the bodies below cannot drift. Those are
// the same ranges parity/user/ranges.json pins and the same bytes parity/user/cases.mjs holds; this
// slice adds no upstream text of its own. Nothing else in this file is upstream text; every other body
// is written for the native contract and cites the route it checks.
//
// Seeding: every account arrives through POST /admin/users with an explicit id, the staff create
// path the native server exposes and Medusa does not (see ../../parity/user/run.test.mjs:9-30).
// Ids are fixed literals under "usr-settings-" so this suite cannot collide with a suite that ran
// earlier in the same database, notably the parity runner's literal "usr-admin-parity". The one
// exception, "admin", is the acting subject of the "Bearer admin" fixture identity and is required
// by the self-service routes; it is created and removed by a different subject because the native
// directory refuses to delete the actor it is acting as. Cleanup in each after() deletes only the
// ids this file created.
import { describe, before, after, it } from "node:test";
import assert from "node:assert/strict";
import { expect } from "expect";
import { directories } from "../../currency/currency-fixture.mjs";
import { cases } from "./users-cases.mjs";

const [{ api, adminHeaders, storeHeaders }] = directories();

// The seven columns the directory stores and reports. The detail read, the create reply and the
// list rows are all built from this set (examples/commerce/admin/access/users.blood:229-293).
const FIELDS = ["created_at", "email", "first_name", "id", "last_name", "role", "updated_at"];

// Same tenant, another subject (examples/commerce/storefront/auth.blood:9). It is the only way to
// remove the row whose identifier is the "Bearer admin" subject.
const colleague = { headers: { Authorization: "Bearer colleague" } };

// Axios rejects on 4xx, so the upstream `.catch((e) => e)` idiom is reused; here it resolves to the
// response either way, which keeps the status probes one line long.
const settled = (call) => call.then((response) => response, (error) => error.response);

async function create(user) {
  const response = await api.post("/admin/users", user, adminHeaders);
  assert.equal(response.status, 200, "seed " + user.id);
  return response.data.user;
}

// Deletes exactly the ids this file created. A refusal is ignored: the row is either gone or was
// never created, and every list assertion below filters on its own ids.
async function erase(headers, ...ids) {
  for (const id of ids) {
    await api.delete("/admin/users/" + id, headers).catch(() => null);
  }
}

describe("native Admin users · pinned upstream bodies", () => {
  const user = {};
  before(async () => {
    Object.assign(user, await create({
      id: "usr-settings-admin",
      email: "admin@medusa.js",
      role: "admin",
      first_name: "Admin",
      last_name: "User",
    }));
  });
  after(async () => erase(adminHeaders, "usr-settings-admin"));

  // Reproduces the effect of Medusa's database snapshot for this directory: POST /admin/users is the
  // only writer into market.users (examples/commerce/admin/access/users.blood:305), and the invite flow
  // merely reads the table to detect a taken address (admin/access/invites.blood:456). So while this
  // group is live the tenant holds exactly the row it seeds, which is what the whole-list assertions in
  // the pinned bodies need, whatever order the suites ran in. Every other group here filters its reads
  // on its own ids and erases them in its own after().
  cases({ api, adminHeaders, user });
});

describe("native Admin users · response field shape", () => {
  const user = {};
  before(async () => {
    Object.assign(user, await create({
      id: "usr-settings-shape",
      email: "shape@settings-users.test",
      role: "staff",
      first_name: "Ada",
      last_name: "Lovelace",
    }));
  });
  after(async () => erase(adminHeaders, "usr-settings-shape"));

  it("reports the stored columns and nothing else", async () => {
    expect(Object.keys(user).sort()).toEqual(FIELDS);
    // BREAKING: upstream keeps role and api_token out of the V2 user body. The native directory does
    // store a role handle, and it reports no api_token, avatar_url, metadata or last_login_at.
    expect(user).not.toHaveProperty("api_token");
    expect(user.role).toEqual("staff");
    expect(user.created_at).toEqual(expect.any(String));
  });

  it("wraps the single read in one user member", async () => {
    const { data } = await api.get("/admin/users/" + user.id, adminHeaders);
    expect(Object.keys(data)).toEqual(["user"]);
    expect(data.user.email).toEqual("shape@settings-users.test");
  });

  it("wraps the list in the paging envelope and repeats the row shape", async () => {
    const { data } = await api.get("/admin/users?email=shape@settings-users.test", adminHeaders);
    expect(Object.keys(data).sort()).toEqual(["count", "limit", "offset", "users"]);
    expect(data.users.length).toEqual(1);
    expect(Object.keys(data.users[0]).sort()).toEqual(FIELDS);
    expect(data.users[0]).toEqual(user);
  });

  it("answers an unknown id with the generic not-found body", async () => {
    const response = await settled(api.get("/admin/users/usr-settings-absent", adminHeaders));
    expect(response.status).toEqual(404);
    // Adaptation: rows 413-426 expect Medusa's named wording. The native staff routes carry the
    // fault code in `error` and a fixed detail string in `message`.
    expect(response.data).toEqual({ error: "missing", message: "Resource not found" });
  });
});

describe("native Admin users · pagination and filters", () => {
  before(async () => {
    for (const [at, last] of [["one", "alpha"], ["two", "beta"], ["three", "gamma"]]) {
      await create({
        id: "usr-settings-c-" + at,
        email: at + "@paging.settings.test",
        role: "staff",
        first_name: "casey",
        last_name: last,
      });
    }
  });
  after(async () => erase(adminHeaders, "usr-settings-c-one", "usr-settings-c-two",
    "usr-settings-c-three"));

  const PAGING = "q=paging.settings";

  it("defaults to a 50 row window and echoes the paging pair", async () => {
    const { data } = await api.get("/admin/users?" + PAGING, adminHeaders);
    expect(data.count).toEqual(3);
    expect(data.limit).toEqual(50);
    expect(data.offset).toEqual(0);
    expect(data.users.map((row) => row.id)).toEqual([
      "usr-settings-c-one",
      "usr-settings-c-three",
      "usr-settings-c-two",
    ]);
  });

  it("cuts the page but keeps the filtered total", async () => {
    const { data } = await api.get("/admin/users?" + PAGING + "&limit=2", adminHeaders);
    expect(data.users.length).toEqual(2);
    expect(data.count).toEqual(3);
    expect(data.limit).toEqual(2);
    expect(data.offset).toEqual(0);
  });

  it("walks the remaining rows with offset", async () => {
    const { data } = await api.get("/admin/users?" + PAGING + "&limit=2&offset=2", adminHeaders);
    expect(data.users.map((row) => row.id)).toEqual(["usr-settings-c-two"]);
    expect(data.count).toEqual(3);
    expect(data.offset).toEqual(2);
  });

  it("keeps the count on a page past the final match", async () => {
    const { data } = await api.get("/admin/users?" + PAGING + "&offset=10", adminHeaders);
    expect(data.users).toEqual([]);
    expect(data.count).toEqual(3);
    expect(data.offset).toEqual(10);
  });

  it("treats a zero width as a count-only read", async () => {
    const { data } = await api.get("/admin/users?" + PAGING + "&limit=0", adminHeaders);
    expect(data.users).toEqual([]);
    expect(data.count).toEqual(3);
    expect(data.limit).toEqual(0);
  });

  it("filters on exact email, first name and last name values", async () => {
    const byEmail = await api.get("/admin/users?email=two@paging.settings.test", adminHeaders);
    expect(byEmail.data.users.map((row) => row.id)).toEqual(["usr-settings-c-two"]);
    expect(byEmail.data.count).toEqual(1);

    const byName = await api.get("/admin/users?first_name=casey&last_name=beta", adminHeaders);
    expect(byName.data.users.map((row) => row.id)).toEqual(["usr-settings-c-two"]);

    // BREAKING: these three names are equality matches, so a partial value finds nothing, unlike the
    // contains match the free text term uses.
    const partial = await api.get("/admin/users?last_name=bet", adminHeaders);
    expect(partial.data.users).toEqual([]);
    expect(partial.data.count).toEqual(0);
  });

  it("reads an id array filter and orders the rows by identifier", async () => {
    const { data } = await api.get(
      "/admin/users?id%5B0%5D=usr-settings-c-three&id%5B1%5D=usr-settings-c-one&id%5B2%5D=absent-one",
      adminHeaders
    );
    expect(data.users.map((row) => row.id)).toEqual([
      "usr-settings-c-one",
      "usr-settings-c-three",
    ]);
    expect(data.count).toEqual(2);
  });

  it("searches free text across the address and names, never the identifier", async () => {
    const byIdFragment = await api.get("/admin/users?q=usr-settings-c", adminHeaders);
    expect(byIdFragment.data.users).toEqual([]);
    expect(byIdFragment.data.count).toEqual(0);

    const byAddress = await api.get("/admin/users?q=one@paging", adminHeaders);
    expect(byAddress.data.users.map((row) => row.id)).toEqual(["usr-settings-c-one"]);

    const byName = await api.get("/admin/users?q=lph", adminHeaders);
    expect(byName.data.users.map((row) => row.id)).toEqual(["usr-settings-c-one"]);
  });

  it("combines a term with the window", async () => {
    const { data } = await api.get("/admin/users?q=casey&limit=1&offset=1", adminHeaders);
    expect(data.count).toEqual(3);
    expect(data.users.length).toEqual(1);
    expect(data.users[0].id).toEqual("usr-settings-c-three");
  });

  it("refuses filters, ordering and windows it does not read", async () => {
    // Native tightening: the list reads a closed schema (users.blood:135-151), so a role filter, a
    // sort key, a field selection or an out-of-range window refuses the query whole instead of
    // being ignored.
    for (const raw of [
      "role=admin",
      "role_id=staff",
      "sort=email",
      "fields=id",
      "expand=role",
      "order=email.desc",
      "created_at=1735689600",
      "unknown=1",
      "limit=101",
      "limit=-1",
      "limit=1e3",
      "limit=10000000",
      "offset=10001",
      "q=",
      "q=%20",
      "email=not-an-address",
      "id=Bad%20Id",
    ]) {
      const response = await settled(api.get("/admin/users?" + raw, adminHeaders));
      expect([raw, response.status]).toEqual([raw, 400]);
    }
  });
});

describe("native Admin users · creation rules and duplicates", () => {
  after(async () => erase(adminHeaders, "usr-settings-dup", "usr-settings-sales",
    "usr-settings-mail", "usr-settings-twin"));

  it("needs exactly the five stored members", async () => {
    const base = { id: "usr-settings-mail", email: "mail@settings-users.test", role: "staff" };
    expect((await settled(api.post("/admin/users", base, adminHeaders))).status).toEqual(400);
    expect((await settled(api.post("/admin/users", {}, adminHeaders))).status).toEqual(400);

    // Native tightening: an upstream user carries avatar_url and metadata. The create route stores
    // five columns only (users.blood:93-100), so a foreign member refuses the row instead of being
    // dropped.
    const extra = { ...base, first_name: "Ada", last_name: "L",
      avatar_url: "https://cdn.test/a.png" };
    expect((await settled(api.post("/admin/users", extra, adminHeaders))).status).toEqual(400);
    expect((await settled(api.post("/admin/users",
      { ...base, first_name: "Ada", last_name: "L", email: "ada@" }, adminHeaders))).status)
      .toEqual(400);
  });

  it("validates the handle, the address and the role shape", async () => {
    const base = { id: "usr-settings-mail", email: "mail@settings-users.test", role: "staff",
      first_name: "Ada", last_name: "L" };
    for (const patch of [
      { id: "Bad Id" },
      { id: "usr/settings" },
      { id: "usr.settings" },
      { id: "-lead" },
      { email: "ada@host" },
      { email: "" },
      { role: "Staff" },
      { role: "-staff" },
      { role: "site ops" },
      { role: "" },
      { first_name: "   " },
    ]) {
      const response = await settled(api.post("/admin/users", { ...base, ...patch }, adminHeaders));
      expect([JSON.stringify(patch), response.status]).toEqual([JSON.stringify(patch), 400]);
    }

    // A blank name is a real empty value, and a dotted role handle is not one identifier.
    const sales = await create({ ...base, id: "usr-settings-sales", email: "sales@settings-users.test",
      role: "sales-2", first_name: "", last_name: "" });
    expect(sales.role).toEqual("sales-2");
    expect(sales.first_name).toEqual(null);
    expect(sales.last_name).toEqual(null);
  });

  it("conflicts on the stored identifier", async () => {
    const body = { id: "usr-settings-dup", email: "dup@settings-users.test", role: "staff",
      first_name: "Dupe", last_name: "Row" };
    await create(body);
    const response = await settled(api.post("/admin/users", body, adminHeaders));
    expect(response.status).toEqual(409);
    expect(response.data).toEqual({ error: "conflict",
      message: "Request conflicts with current state" });
  });

  it("keys the directory on the identifier, not the address", async () => {
    // Divergence, asserted so it stays visible: market.users declares PRIMARY KEY (tenant, id) and
    // no unique index on email (admin/migrations/30-39/33_users.sql:4-20), so a second account may
    // share an address. Upstream pins no duplicate-address case here because v2.25.6 has no
    // POST /admin/users at all, and Medusa rejects the duplicate at its user repository.
    await create({ id: "usr-settings-mail", email: "shared@settings-users.test", role: "staff",
      first_name: "First", last_name: "Of Two" });
    const twin = await create({ id: "usr-settings-twin", email: "shared@settings-users.test",
      role: "admin", first_name: "Second", last_name: "Of Two" });
    expect(twin.email).toEqual("shared@settings-users.test");

    const { data } = await api.get("/admin/users?email=shared@settings-users.test", adminHeaders);
    expect(data.count).toEqual(2);
    expect(data.users.map((row) => row.id)).toEqual(["usr-settings-mail", "usr-settings-twin"]);
  });
});

describe("native Admin users · the update surface", () => {
  const user = {};
  before(async () => {
    Object.assign(user, await create({
      id: "usr-settings-edit",
      email: "edit@settings-users.test",
      role: "staff",
      first_name: "Grace",
      last_name: "Hopper",
    }));
  });
  after(async () => erase(adminHeaders, "usr-settings-edit"));

  const patch = (body) => api.post("/admin/users/" + user.id, body, adminHeaders);

  it("writes the name it states and leaves the other alone", async () => {
    const { data } = await patch({ first_name: "Rear" });
    expect(data.user.first_name).toEqual("Rear");
    expect(data.user.last_name).toEqual("Hopper");
    expect(data.user.id).toEqual(user.id);
  });

  it("clears a name the body states as null", async () => {
    const { data } = await patch({ last_name: null });
    expect(data.user.last_name).toEqual(null);
    expect(data.user.first_name).toEqual("Rear");
    const again = await patch({ last_name: "Admiral" });
    expect(again.data.user.last_name).toEqual("Admiral");
  });

  it("refuses an address change, so email stays create-only", async () => {
    // BREAKING: upstream POST /admin/users/:id admits email, avatar_url and metadata. The native
    // route owns first_name and last_name only, and it refuses the whole body rather than dropping
    // the unknown member (users.blood:113-132).
    for (const body of [
      { email: "moved@settings-users.test" },
      { email: "moved@settings-users.test", first_name: "Moved" },
      { role: "owner" },
      { first_name: "Ada", role: "admin" },
      { id: "usr-settings-other" },
      { first_name: "Ada", avatar_url: "https://cdn.test/a.png" },
      { first_name: "   " },
      { first_name: 1 },
      { first_name: "Ada", last_name: "L", metadata: { desk: "north" } },
      {},
    ]) {
      const response = await settled(patch(body));
      expect([JSON.stringify(body), response.status]).toEqual([JSON.stringify(body), 400]);
    }
    const still = await api.get("/admin/users/" + user.id, adminHeaders);
    expect(still.data.user.email).toEqual("edit@settings-users.test");
    expect(still.data.user.role).toEqual("staff");
    expect(still.data.user.first_name).toEqual("Rear");
  });

  it("reports not found for an account the tenant does not hold", async () => {
    const response = await settled(api.post("/admin/users/usr-settings-absent",
      { first_name: "Nobody" }, adminHeaders));
    expect(response.status).toEqual(404);
  });
});

describe("native Admin users · role seats", () => {
  const user = {};
  const SEATS = (id) => "/admin/users/" + id + "/roles";
  before(async () => {
    Object.assign(user, await create({
      id: "usr-settings-seats",
      email: "seats@settings-users.test",
      role: "staff",
      first_name: "Seat",
      last_name: "Holder",
    }));
  });
  after(async () => erase(adminHeaders, "usr-settings-seats"));

  it("lists no seats for a fresh account", async () => {
    const { data } = await api.get(SEATS(user.id), adminHeaders);
    // Adaptation of rows 1072-1083: the empty list holds, and the native envelope adds the paging
    // pair with its fixed page width.
    expect(data).toEqual({ roles: [], count: 0, offset: 0, limit: 16 });
  });

  it("grants a seat and records who granted it", async () => {
    const { data } = await api.post(SEATS(user.id),
      { assignments: [{ role_id: "settings-auditor" }] }, adminHeaders);
    expect(data.roles).toEqual([
      expect.objectContaining({
        role: "settings-auditor",
        scope: null,
        scope_id: null,
        granted_by: "admin",
        granted_at: expect.any(String),
      }),
    ]);
    const listed = await api.get(SEATS(user.id), adminHeaders);
    expect(listed.data.count).toEqual(1);
  });

  it("grants the same seat twice without duplicating it", async () => {
    const again = await api.post(SEATS(user.id),
      { assignments: [{ role_id: "settings-auditor" }] }, adminHeaders);
    expect(again.data.roles.length).toEqual(1);
    const listed = await api.get(SEATS(user.id), adminHeaders);
    expect(listed.data.count).toEqual(1);
  });

  it("releases a batch of seats", async () => {
    await api.post(SEATS(user.id),
      { assignments: [{ role_id: "settings-desk" }] }, adminHeaders);
    const { data } = await api.delete(SEATS(user.id),
      { ...adminHeaders, data: { assignments: [{ role_id: "settings-auditor" },
        { role_id: "settings-desk" }] } });
    // Adaptation: rows 2843-2860 expect object "role_user"; the native receipt names "user_role".
    expect(data).toEqual({ ids: ["settings-auditor", "settings-desk"], object: "user_role",
      deleted: true });
    const listed = await api.get(SEATS(user.id), adminHeaders);
    expect(listed.data.roles).toEqual([]);
    expect(listed.data.count).toEqual(0);
  });

  it("refuses a seat the account never held", async () => {
    const response = await settled(api.delete(SEATS(user.id),
      { ...adminHeaders, data: { assignments: [{ role_id: "settings-ghost" }] } }));
    expect(response.status).toEqual(404);
  });

  it("refuses an empty batch, a half scope pair and a handle that is not one", async () => {
    for (const body of [
      { assignments: [] },
      { assignments: [{ role_id: "settings-auditor", scope: "store" }] },
      { assignments: [{ role_id: "Bad Role" }] },
      { assignments: [{ role: "settings-auditor" }] },
      { assignments: "settings-auditor" },
      {},
    ]) {
      const response = await settled(api.post(SEATS(user.id), body, adminHeaders));
      expect([JSON.stringify(body), response.status]).toEqual([JSON.stringify(body), 400]);
    }
  });

  it("keeps the seat routes inside the tenant and the identifier grammar", async () => {
    const absent = await settled(api.get(SEATS("usr-settings-absent"), adminHeaders));
    expect(absent.status).toEqual(404);
    // BREAKING: the sub-routes validate the identifier before the lookup (staffroles.blood:323-326),
    // so a malformed handle is a refusal rather than an empty search.
    const malformed = await settled(api.get(SEATS("Settings Desk"), adminHeaders));
    expect(malformed.status).toEqual(400);
    const foreign = await settled(api.get(SEATS(user.id), colleague));
    expect(foreign.status).toEqual(404);
    expect((await settled(api.get("/admin/users/" + user.id,
      storeHeaders))).status).toEqual(403);
  });
});

describe("native Admin users · auth provider links and reset tokens", () => {
  const user = {};
  const LINKS = (id) => "/admin/users/" + id + "/auth-providers";
  const RESET = (id) => "/admin/users/" + id + "/reset-password";
  before(async () => {
    Object.assign(user, await create({
      id: "usr-settings-links",
      email: "links@settings-users.test",
      role: "staff",
      first_name: "Link",
      last_name: "Holder",
    }));
  });
  after(async () => erase(adminHeaders, "usr-settings-links", "usr-settings-mail"));

  it("lists an empty provider set for an account with no links", async () => {
    const { data } = await api.get(LINKS(user.id), adminHeaders);
    // Adaptation of rows 357-371, which need container.resolve(Modules.USER) to mint a user without
    // an auth identity. The native create route links nothing, so the state is reachable.
    expect(data).toEqual({ providers: [] });
  });

  it("links emailpass and lists the link record", async () => {
    const { data } = await api.post(LINKS(user.id),
      { add: ["emailpass"], remove: [] }, adminHeaders);
    // The rows 347-355 expectation cannot hold here: the native list carries the link record, not a
    // bare provider string.
    expect(data.providers).toEqual([
      { provider: "emailpass", linked_at: expect.any(String) },
    ]);
  });

  it("issues a reset token once an emailpass link exists, and rotates it", async () => {
    const issued = await api.post(RESET(user.id), undefined, adminHeaders);
    expect(issued.status).toEqual(200);
    expect(typeof issued.data.token).toEqual("string");
    expect(issued.data.token.length).toBeGreaterThan(0);
    // Adaptation of rows 374-411: only the issuing half is reachable. Upstream consumes the token at
    // POST /auth/user/emailpass/update, and the native server mounts no /auth routes at all
    // (guides/parity/p02_auth/02-native-audit.md:19-31), so it cannot become a new password here.
    const rotated = await api.post(RESET(user.id), undefined, adminHeaders);
    expect(rotated.data.token).not.toEqual(issued.data.token);
  });

  it("refuses a reset for an account that cannot reach a password", async () => {
    await create({ id: "usr-settings-mail", email: "lonely@settings-users.test", role: "staff",
      first_name: "No", last_name: "Link" });
    expect((await settled(api.post(RESET("usr-settings-mail"), undefined, adminHeaders))).status)
      .toEqual(400);
    const gone = await settled(api.post(RESET("usr-settings-absent"), undefined, adminHeaders));
    expect(gone.status).toEqual(404);
  });

  it("unlinks a provider and drops the reset path with it", async () => {
    const { data } = await api.post(LINKS(user.id),
      { add: [], remove: ["emailpass"] }, adminHeaders);
    expect(data).toEqual({ providers: [] });
    expect((await settled(api.post(RESET(user.id), undefined, adminHeaders))).status).toEqual(400);
  });

  it("refuses a batch that is empty, unknown, oversized or self-contradictory", async () => {
    for (const body of [
      { add: [], remove: [] },
      { add: ["emailpass"], remove: ["emailpass"] },
      { add: ["Emailpass"], remove: [] },
      { add: ["p1", "p2", "p3", "p4", "p5"], remove: [] },
      { add: ["emailpass"] },
      {},
    ]) {
      const response = await settled(api.post(LINKS(user.id), body, adminHeaders));
      expect([JSON.stringify(body), response.status]).toEqual([JSON.stringify(body), 400]);
    }
    const absent = await settled(api.post(LINKS("usr-settings-absent"),
      { add: ["emailpass"], remove: [] }, adminHeaders));
    expect(absent.status).toEqual(404);
  });
});

describe("native Admin users · the acting subject", () => {
  // The demo bearer "admin" acts as subject "admin" in tenant "demo" (storefront/auth.blood:8), so
  // the self-service routes resolve against the row with that identifier. Upstream rows 117-141
  // reach the same state through createAdminUser, which writes the user and auth modules directly.
  before(async () => {
    await create({ id: "admin", email: "self@settings-users.test", role: "owner",
      first_name: "Self", last_name: "Service" });
  });
  after(async () => erase(colleague, "admin"));

  it("reads its own record through /admin/users/me", async () => {
    const { data } = await api.get("/admin/users/me", adminHeaders);
    expect(data.user).toEqual(expect.objectContaining({ id: "admin",
      email: "self@settings-users.test", role: "owner" }));
  });

  it("updates both names at once", async () => {
    // Native tightening: unlike POST /admin/users/:id, this route states both names or nothing
    // (staffroles.blood:76-82), so a one-sided patch is refused instead of treated as partial.
    const one = await settled(api.post("/admin/users/me", { first_name: "Jane" }, adminHeaders));
    expect(one.status).toEqual(400);
    const { data } = await api.post("/admin/users/me",
      { first_name: "Jane", last_name: "Roe" }, adminHeaders);
    expect(data.user).toEqual(expect.objectContaining({ id: "admin", first_name: "Jane",
      last_name: "Roe" }));
    const me = await api.get("/admin/users/me", adminHeaders);
    expect(me.data.user).toEqual(expect.objectContaining({ first_name: "Jane", last_name: "Roe" }));
  });

  it("refuses a shopper the self-service routes", async () => {
    expect((await settled(api.get("/admin/users/me", storeHeaders))).status).toEqual(403);
    expect((await settled(api.post("/admin/users/me",
      { first_name: "No", last_name: "Shop" }, storeHeaders))).status).toEqual(403);
  });
});

describe("native Admin users · deletion, isolation and access", () => {
  before(async () => {
    await create({ id: "usr-settings-gone", email: "gone@settings-users.test", role: "staff",
      first_name: "Delete", last_name: "Me" });
    await create({ id: "usr-settings-back", email: "back@settings-users.test", role: "staff",
      first_name: "Delete", last_name: "Twice" });
    await create({ id: "admin", email: "subject@settings-users.test", role: "owner",
      first_name: "Subject", last_name: "Row" });
  });
  after(async () => erase(colleague, "admin"));
  // "gone" is deleted by the test that asserts its receipt; naming it here too means a failed
  // assertion cannot leave a staff row behind for the next run of the pinned whole-list body.
  after(async () => erase(adminHeaders, "usr-settings-back", "usr-settings-gone"));

  it("refuses a shopper the staff directory", async () => {
    for (const [method, call] of [
      ["GET", api.get("/admin/users", storeHeaders)],
      ["POST", api.post("/admin/users", { id: "usr-settings-nope",
        email: "nope@settings-users.test", role: "staff", first_name: "No", last_name: "Shop" },
        storeHeaders)],
      ["DELETE", api.delete("/admin/users/usr-settings-gone", storeHeaders)],
    ]) {
      const response = await settled(call);
      expect([method, response.status]).toEqual([method, 403]);
    }
  });

  it("hides the row from another tenant", async () => {
    expect((await settled(api.get("/admin/users/usr-settings-gone", colleague))).status).toEqual(200);
    const other = { headers: { Authorization: "Bearer second-admin" } };
    expect((await settled(api.get("/admin/users/usr-settings-gone", other))).status).toEqual(404);
    const listed = await api.get("/admin/users?q=gone@settings", other);
    expect(listed.data).toEqual({ users: [], count: 0, offset: 0, limit: 50 });
    expect((await settled(api.delete("/admin/users/usr-settings-gone", other))).status).toEqual(404);
  });

  it("refuses an account that deletes the subject it acts as", async () => {
    // Adaptation of rows 295-304: the guard compares the acting subject with the requested
    // identifier (users.blood:354-360), so natively the protected row is "admin" and the wording is
    // the generic invalid body rather than "A user cannot delete itself".
    const response = await settled(api.delete("/admin/users/admin", adminHeaders));
    expect(response.status).toEqual(400);
    expect((await api.get("/admin/users/admin", adminHeaders)).status).toEqual(200);
    expect((await api.delete("/admin/users/admin", colleague)).status).toEqual(200);
  });

  it("returns a deletion receipt and removes the row", async () => {
    const { data } = await api.delete("/admin/users/usr-settings-gone", adminHeaders);
    expect(data).toEqual({ id: "usr-settings-gone", object: "user", deleted: true });
    expect((await settled(api.get("/admin/users/usr-settings-gone", adminHeaders))).status)
      .toEqual(404);
    const listed = await api.get("/admin/users?email=gone@settings-users.test", adminHeaders);
    expect(listed.data.users).toEqual([]);
    expect(listed.data.count).toEqual(0);
  });

  it("lets the freed identifier be created again", async () => {
    const body = { id: "usr-settings-back", email: "back@settings-users.test", role: "staff",
      first_name: "Delete", last_name: "Twice" };
    expect((await api.delete("/admin/users/usr-settings-back", adminHeaders)).status).toEqual(200);
    const again = await create(body);
    expect(again.email).toEqual("back@settings-users.test");
    expect((await api.delete("/admin/users/usr-settings-back", adminHeaders)).status).toEqual(200);
  });

  it("reports not found when there is nothing to delete", async () => {
    const response = await settled(api.delete("/admin/users/usr-settings-absent", adminHeaders));
    expect(response.status).toEqual(404);
  });
});

// Gaps: upstream declarations in integration-tests/http/__tests__/user/admin/user.spec.ts that this
// slice does not run, each with the module or service it needs. None is faked.
//   143-190  "Deletes a user and its auth identity when the user is the only associated actor" -
//            reads public.auth_identity through dbConnection and signs in with x-medusa-access-token.
//   191-252  "Keeps the auth identity when another non-null actor type is still associated" - the
//            same, plus a customer auth identity created through Modules.AUTH.
//   253-294  "refuses to delete a user whose roles the actor can't grant" - RBAC policy checks and a
//            second admin actor minted with createAdminUser. The native self-delete guard is covered
//            above; the policy half is not.
//   306-344  "Deletes a user and their analytics config" - it.skip upstream as well, so this is not a
//            native gap.
//   347-355  "lists the auth providers the user can authenticate with" - response shape divergence,
//            asserted natively above instead of rewritten.
//   374-411  "returns a token that the user can use to reset their password" - the native admin route
//            issues and rotates the token (checked above), but consuming it needs
//            POST /auth/user/emailpass/update and the server mounts no /auth routes.
//   413-426  "throws when the user does not exist" - the 404 holds and is checked above; the Medusa
//            wording is not the native body.
//   428-462  "refuses to issue a token for another actor's login that shares the user's email" -
//            Modules.AUTH provider registration, which has no native counterpart.
//   463-529  "refuses to issue a token for a user whose roles the actor can't grant" - RBAC policies.
//   531-655  the five unauthorized-endpoint password reset cases - /auth/emailpass/* endpoints.
//   658-757  the three "User creation with roles" cases - createUsersWorkflow plus the Modules.RBAC
//            role catalog. The native create route stores one role handle and refuses a roles member.
//   758-916  the four granting actor role validation cases - rbac_context and policy ownership.
//   919-1424 the "User Roles Management" block. The native seat routes cover the empty list, grant,
//            idempotent regrant, batch release and the refusal set above; the role and policy
//            creation, the scope-membership checks and the single-role DELETE
//            (/admin/users/:id/roles/:role_id) need Modules.RBAC, so they are not exercised here.
