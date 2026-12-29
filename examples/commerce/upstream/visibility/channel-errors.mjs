import {it} from "node:test"
import {expect} from "expect"

export function cases({api,publishableKey1,salesChannel2}) {
        it("should throw error when sales channel does not exist", async () => {
          let error = await api
            .get(`/store/products?sales_channel_id[]=does-not-exist`, {
              headers: { "x-publishable-api-key": publishableKey1.token },
            })
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            message: `Requested sales channel is not part of the publishable key`,
            type: "invalid_data",
          })
        })
        it("should throw error when sales channel not in publishable key", async () => {
          let error = await api
            .get(`/store/products?sales_channel_id[]=${salesChannel2.id}`, {
              headers: { "x-publishable-api-key": publishableKey1.token },
            })
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            message: `Requested sales channel is not part of the publishable key`,
            type: "invalid_data",
          })
        })
}
