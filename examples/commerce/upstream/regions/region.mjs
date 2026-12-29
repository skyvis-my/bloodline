import {it} from "node:test"
import {expect} from "expect"
import assert from "node:assert/strict"

const Modules = {REGION:"region",PAYMENT:"payment"}
const ContainerRegistrationKeys = {REMOTE_LINK:"remoteLink"}
export function cases({api,storeHeaders,adminHeaders,region}) {
  const container = {
    resolve(key) {
      assert.equal(key,ContainerRegistrationKeys.REMOTE_LINK)
      return {
        async create(links) {
          for (const {region,payment} of links) {
            await api.post("/admin/regions/"+region.region_id,
              {payment_providers:[payment.payment_provider_id]},adminHeaders)
          }
        }
      }
    }
  }
      it("should list payment providers", async () => {
        const remoteLink = container.resolve(
          ContainerRegistrationKeys.REMOTE_LINK
        )

        let response = await api.get(
          `/store/regions/${region.id}?fields=*payment_providers`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.region.payment_providers).toEqual([])

        await remoteLink.create([
          {
            [Modules.REGION]: { region_id: region.id },
            [Modules.PAYMENT]: { payment_provider_id: "pp_system_default" },
          },
        ])

        response = await api.get(
          `/store/regions/${region.id}?fields=*payment_providers`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.region.payment_providers).toEqual([
          expect.objectContaining({
            id: "pp_system_default",
          }),
        ])
      })
}
