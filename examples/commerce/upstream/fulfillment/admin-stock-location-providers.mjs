import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,location}) {
      it("should add a fulfillment provider to a stock location successfully", async () => {
        const response = await api.post(
          `/admin/stock-locations/${location.id}/fulfillment-providers?fields=id,*fulfillment_providers`,
          { add: ["manual_test-provider"] },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.stock_location.fulfillment_providers).toEqual([
          expect.objectContaining({
            id: "manual_test-provider",
            is_enabled: true,
          }),
        ])
      })
      it("should detach a fulfillment provider from a stock location successfully", async () => {
        await api.post(
          `/admin/stock-locations/${location.id}/fulfillment-providers`,
          { add: ["manual_test-provider"] },
          adminHeaders
        )

        const response = await api.post(
          `/admin/stock-locations/${location.id}/fulfillment-providers?fields=id,*fulfillment_providers`,
          { remove: ["manual_test-provider"] },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.stock_location.fulfillment_providers).toHaveLength(
          0
        )
      })
}
