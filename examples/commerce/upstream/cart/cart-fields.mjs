import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,storeHeaders}) {
      it("should honour a middleware allowing extra fields", async () => {
        const response = await api.get(
          `/store/carts/${cart.id}?fields=%2Bregion.created_at`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.cart.region.created_at).toBeDefined()
      })
      it("should still strip fields that were not allowed", async () => {
        const response = await api.get(
          `/store/carts/${cart.id}?fields=%2Bregion.metadata`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.cart.region.metadata).toBeUndefined()
      })
}
