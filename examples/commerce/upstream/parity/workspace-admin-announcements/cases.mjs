// Admin cloud announcement preference bodies pinned byte-for-byte from Medusa v2.25.6
// integration-tests/http/__tests__/cloud/admin/announcements.spec.ts at the commit recorded in
// ../../sources.json, concatenated in the pinned line ranges of ranges.json and verified by
// ../check.mjs, which reproduces this file from the pinned text.
//
// Five of the eleven declarations in that spec are plain Admin HTTP plus persisted state and are
// selected here: require-authentication (156-162), default-enabled (164-176), partial update keeps
// the others (178-197), preferences shared between users (199-216) and unknown category rejected
// (218-228). The other six read or assert through the Jest fetch spy on the Medusa Cloud API
// (81-87, 89-126, 128-138, 140-152, 230-247, 249-267); they are pinned under
// ../native/workspace-lane-admin/workspace-lane-admin-cases.mjs instead, because no fixture in this
// runner can install that interceptor.
//
// Contract these five rows fix for the native surface: the preference set is one row per tenant
// category, never per actor, so a second admin reads the first admin's choice; the projection is
// exactly {security, feature, cloud} booleans defaulting to true; an unlisted category is a 400 and
// writes nothing. Preferences carry no secret material, so the response is the whole record.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
      it("should require authentication", async () => {
        const error = await api
          .get("/admin/cloud/announcement-preferences")
          .catch((e) => e)

        expect(error.response.status).toEqual(401)
      })
      it("should enable every category by default", async () => {
        const response = await api.get(
          "/admin/cloud/announcement-preferences",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.announcement_preferences).toEqual({
          security: true,
          feature: true,
          cloud: true,
        })
      })
      it("should update a category and keep the others", async () => {
        const response = await api.post(
          "/admin/cloud/announcement-preferences",
          { cloud: false },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.announcement_preferences).toEqual({
          security: true,
          feature: true,
          cloud: false,
        })

        const { data } = await api.get(
          "/admin/cloud/announcement-preferences",
          adminHeaders
        )
        expect(data.announcement_preferences.cloud).toEqual(false)
      })
      it("should share the preferences between users", async () => {
        const otherHeaders = { headers: {} }
        await createAdminUser(dbConnection, otherHeaders, getContainer(), {
          email: "other@medusa.js",
        })

        await api.post(
          "/admin/cloud/announcement-preferences",
          { security: false },
          adminHeaders
        )

        const { data } = await api.get(
          "/admin/cloud/announcement-preferences",
          otherHeaders
        )
        expect(data.announcement_preferences.security).toEqual(false)
      })
      it("should reject unknown categories", async () => {
        const error = await api
          .post(
            "/admin/cloud/announcement-preferences",
            { marketing: false },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
      })
}
