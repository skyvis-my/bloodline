import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,container,Modules,ContainerRegistrationKeys,region}) {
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
