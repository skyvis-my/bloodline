import {it,beforeEach} from "node:test"
import {expect} from "expect"

export function cases(service){
        let stockLocation
        beforeEach(async () => {
          stockLocation = await service.createStockLocations({
            name: "location",
            address: { city: "city", address_1: "street", country_code: "US" },
          })
        })
        it("should update an address", async () => {
          const data = {
            id: stockLocation.address.id,
            city: "updated city",
            address_1: "updated address_1",
            country_code: "updated country_code",
          }
          const location = await (service as any).updateStockLocationAddresses(
            data
          )

          expect(location).toEqual(expect.objectContaining(data))
        })
}
