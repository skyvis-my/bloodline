// Native Admin shipping-profile contract slice. The body below is a byte-exact copy of the
// Medusa v2.25.6 Admin spec at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in profile.ranges.json and
// verified against the git objects by source-check.mjs in this folder. Do not edit the
// pinned region: profile.test.mjs supplies api and adminHeaders and owns all setup/teardown.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders}) {
      it("should test the entire lifecycle of a shipping profile", async () => {
        const payload = {
          name: "test-profile-2023",
          type: "custom",
        }

        // Create
        const {
          data: { shipping_profile },
          status,
        } = await api.post("/admin/shipping-profiles", payload, adminHeaders)

        expect(status).toEqual(200)
        expect(shipping_profile).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            created_at: expect.any(String),
            updated_at: expect.any(String),
            ...payload,
          })
        )

        // List
        const {
          data: { shipping_profiles },
        } = await api.get("/admin/shipping-profiles", adminHeaders)

        expect(shipping_profiles.length).toEqual(1)

        // Retrieve
        const {
          data: { shipping_profile: retrievedProfile },
        } = await api.get(
          `/admin/shipping-profiles/${shipping_profile.id}`,
          adminHeaders
        )

        expect(status).toEqual(200)
        expect(retrievedProfile).toEqual(
          expect.objectContaining({
            id: shipping_profile.id,
            updated_at: expect.any(String),
            created_at: expect.any(String),
          })
        )

        // update
        const {
          data: { shipping_profile: updatedProfile },
        } = await api.post(
          `/admin/shipping-profiles/${shipping_profile.id}`,
          {
            name: "test-profile-updated",
            type: "express",
            metadata: {
              my_new_key: "my_new_value",
            },
          },
          adminHeaders
        )

        expect(status).toEqual(200)
        expect(updatedProfile).toEqual(
          expect.objectContaining({
            id: shipping_profile.id,
            name: "test-profile-updated",
            type: "express",
            metadata: {
              my_new_key: "my_new_value",
            },
            updated_at: expect.any(String),
            created_at: expect.any(String),
          })
        )

        // Delete
        const { data } = await api.delete(
          `/admin/shipping-profiles/${shipping_profile.id}`,
          adminHeaders
        )

        expect(data).toEqual({
          id: retrievedProfile.id,
          object: "shipping_profile",
          deleted: true,
        })

        await api
          .get(`/admin/shipping-profiles/${shipping_profile.id}`, adminHeaders)
          .catch((err) => {
            expect(err.response.status).toEqual(404)
          })
      })
}
