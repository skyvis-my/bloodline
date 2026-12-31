// Pinned from Medusa 2.25.6 (099ee0fc). Each block is integration-tests/http/__tests__/price-list/admin/price-list.spec.ts
// at lines 314-324, 326-362, 683-704 and 708-721, byte for byte; source-check.mjs in
// ../../native/pricing-lane-admin proves it against the git objects. Assertions are never edited here.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,product1,pricelist1,pricelist1Prices,customerGroup1}) {
        it("removes configuration with update", async () => {
          const updateResult = await api.post(
            `/admin/price-lists/${pricelist1.id}`,
            { ends_at: null, starts_at: null, rules: {} },
            adminHeaders
          )
          expect(updateResult.status).toEqual(200)
          expect(updateResult.data.price_list.starts_at).toBeFalsy()
          expect(updateResult.data.price_list.ends_at).toBeFalsy()
          expect(updateResult.data.price_list.rules).toEqual({})
        })
        it("updates a price list", async () => {
          const payload = {
            title: "Loyalty Reward - Winter Sale",
            description: "Winter sale for our most loyal customers",
            type: "sale",
            status: "draft",
            starts_at: "2022-09-01T00:00:00.000Z",
            ends_at: "2022-12-31T00:00:00.000Z",
            rules: {
              "customer.groups.id": [customerGroup1.id],
            },
          }

          const response = await api.post(
            `/admin/price-lists/${pricelist1.id}`,
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_list).toEqual(
            expect.objectContaining({
              id: pricelist1.id,
              title: "Loyalty Reward - Winter Sale",
              description: "Winter sale for our most loyal customers",
              type: "sale",
              status: "draft",
              starts_at: "2022-09-01T00:00:00.000Z",
              ends_at: "2022-12-31T00:00:00.000Z",
              rules: {
                "customer.groups.id": [customerGroup1.id],
              },
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )
        })
        it("Deletes a price list", async () => {
          const response = await api.delete(
            `/admin/price-lists/${pricelist1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data).toEqual({
            id: pricelist1.id,
            object: "price_list",
            deleted: true,
          })

          const err = await api
            .get(`/admin/price-lists/${pricelist1.id}`, adminHeaders)
            .catch((e) => e)

          expect(err.response.status).toBe(404)
          expect(err.response.data.message).toEqual(
            `Price list with id: ${pricelist1.id} was not found`
          )
        })
        it("Deletes a variant and ensures that prices associated with the variant are deleted from PriceList", async () => {
          await api.delete(
            `/admin/products/${product1.id}/variants/${product1.variants[0].id}`,
            adminHeaders
          )

          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices.length).toEqual(0)
        })
}
