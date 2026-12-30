import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,storeHeadersWithCustomer,order}) {
      it("should successfully list non draft orders", async () => {
        const response = await api.get(
          `/store/orders`,
          storeHeadersWithCustomer
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])
      })
      it("should throw an error when customer isn't authenticated", async () => {
        const { response } = await api
          .get(`/store/orders`, storeHeaders)
          .catch((e) => e)

        expect(response.status).toEqual(401)
        expect(response.data.message).toEqual("Unauthorized")
      })
      it("should successfully fetch non draft order", async () => {
        const response = await api.get(
          `/store/orders/${order.id}`,
          storeHeadersWithCustomer
        )

        expect(response.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
          })
        )
      })
}
