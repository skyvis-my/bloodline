// Cloud-gated bodies pinned byte-for-byte from Medusa v2.25.6 at the commit recorded in
// ../../sources.json, concatenated in the pinned line ranges of workspace-lane-admin.ranges.json and
// verified against the clone by ./source-check.mjs. Same contract as ../settings/source-check.mjs.
//
// This slice holds the lane p17_workspace admin declarations that no runner in this tree can execute.
// Seven of them read or assert through the Jest fetch spy installed on the Medusa Cloud API in
// integration-tests/http/__tests__/cloud/admin/announcements.spec.ts: the four GET
// /admin/cloud/announcements rows (81-87, 89-126, 128-138, 140-152) and the two rows that inspect the
// outgoing request (230-247, 249-267). Nothing in currency/currency-fixture.mjs can intercept a
// server-side fetch, so pinning them records the contract without implying an executed check. The
// seventh row is the authenticated feature-flag read (24-37), which needs only an Admin token: this
// group runs no runner, so that row counts as a source pin only. To execute it, add the row
// ["integration-tests/http/__tests__/feature-flag/admin/feature-flags.spec.ts", 24, 37] to
// ../../parity/feature-flags/ranges.json and the matching body to its cases.mjs, which already runs on
// both servers and is listed in confirmed.txt. See ../../../guides/parity/p17_workspace/PATCHES.md.
//
// This file is not valid JavaScript: the announcements bodies use the TypeScript non-null assertion
// operator (`fetchSpy.mock.calls.find(...)!`) at spec lines 123 and 241, so `node --check` rejects it.
// ../check.mjs only syntax-checks parity/ suite files, not native/ slices, so the pinned text stays
// byte-exact and unrun. A future native runner needs --experimental-strip-types, as ../locations/
// location-module.test.mjs already does for its .mts pin, and must not rewrite the assertion away.
//
// The announcements rows are the ones that fix the native Cloud proxy contract: only already-published
// rows appear, a future published_at is dropped, the projection is exactly
// {id, title, subtitle, content, image_url, type, link_url, admin_path, published_at} with absent
// fields nulled, link_url is rewritten under the organization path, and a Cloud error or an unreachable
// Cloud still answers 200 with an empty list rather than leaking the upstream failure. The request rows
// fix the category filter: disabling cloud sends type[]=security, type[]=incident, type[]=feature in
// that order, and disabling every category sends no request at all.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
      it("should require authentication", async () => {
        const error = await api
          .get("/admin/cloud/announcements")
          .catch((e) => e)

        expect(error.response.status).toEqual(401)
      })
      it("should return the published announcements from Medusa Cloud", async () => {
        const response = await api.get(
          "/admin/cloud/announcements",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.announcements).toEqual([
          {
            id: "anno_feature",
            title: "Medusa MCP",
            subtitle: "Manage your store from your AI assistant",
            content: "<p>Connect your AI assistant.</p>",
            image_url: null,
            type: "feature",
            link_url: "https://cloud.medusajs.com/org_test/settings",
            admin_path: null,
            published_at: "2026-10-01T00:00:00.000Z",
          },
          {
            id: "anno_admin",
            title: "Ask AI about your orders",
            subtitle: null,
            content: null,
            image_url: null,
            type: "admin",
            link_url: null,
            admin_path: "/orders",
            published_at: "2026-09-01T00:00:00.000Z",
          },
        ])

        const [url, init] = fetchSpy.mock.calls.find(([input]) =>
          input.toString().startsWith(CLOUD_API_URL)
        )!
        expect(url.toString()).toContain(`${CLOUD_API_URL}/v1/announcements?`)
        expect(init.headers["x-medusa-organization"]).toEqual("org_test")
      })
      it("should return no announcements when the Cloud API responds with an error", async () => {
        cloudResponse = async () => new Response("{}", { status: 500 })

        const response = await api.get(
          "/admin/cloud/announcements",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.announcements).toEqual([])
      })
      it("should return no announcements when the Cloud API can't be reached", async () => {
        cloudResponse = async () => {
          throw new TypeError("fetch failed")
        }

        const response = await api.get(
          "/admin/cloud/announcements",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.announcements).toEqual([])
      })
      it("should only request the announcement types of the enabled categories", async () => {
        await api.post(
          "/admin/cloud/announcement-preferences",
          { cloud: false },
          adminHeaders
        )

        await api.get("/admin/cloud/announcements", adminHeaders)

        const [url] = fetchSpy.mock.calls.find(([input]) =>
          input.toString().startsWith(CLOUD_API_URL)
        )!
        expect(new URL(url.toString()).searchParams.getAll("type[]")).toEqual([
          "security",
          "incident",
          "feature",
        ])
      })
      it("should not request announcements when every category is disabled", async () => {
        await api.post(
          "/admin/cloud/announcement-preferences",
          { security: false, feature: false, cloud: false },
          adminHeaders
        )

        const response = await api.get(
          "/admin/cloud/announcements",
          adminHeaders
        )

        expect(response.data.announcements).toEqual([])
        expect(
          fetchSpy.mock.calls.some(([input]) =>
            input.toString().startsWith(CLOUD_API_URL)
          )
        ).toBe(false)
      })
      it("should return feature flags when authenticated as admin", async () => {
        const container = getContainer()
        await createAdminUser(dbConnection, adminHeaders, container)

        const response = await api.get("/admin/feature-flags", adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data).toHaveProperty("feature_flags")
        expect(response.data.feature_flags).toEqual(
          expect.objectContaining({
            view_configurations: false,
          })
        )
      })
}
