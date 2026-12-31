import {it} from "node:test"
import {expect} from "expect"

// Slice label: the one upstream body that ships a label over HTTP and asserts the label object.
//
// Pinned from integration-tests/modules/__tests__/fulfillment/index.spec.ts, line 244-282, at Medusa
// commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9. There is no shipping-label spec in
// integration-tests/http/__tests__ at this commit: label_url appears in only four spec files and
// tracking_number in the same four, and POST /admin/fulfillments/:id/shipment is the sole HTTP route
// a label travels on. This is the fulfillment label surface, not the Settings property-label feature
// that native /admin/property-labels serves.
//
// Bodies below are byte-exact upstream text. Free identifiers are supplied by the runner: api,
// adminHeaders, the fulfillment module service stand-in, the seeded stock location, the provider id
// and the fixture that files a fulfillment for the shipment to carry.
export function cases({api, adminHeaders, service, location, providerId, setupFullDataFulfillmentStructure}) {
      it("should update a fulfillment to be shipped", async () => {
        await setupFullDataFulfillmentStructure(service, {
          providerId,
          locationId: location.id,
        })

        const [fulfillment] = await service.listFulfillments()

        const response = await api.post(
          `/admin/fulfillments/${fulfillment.id}/shipment`,
          {
            labels: [
              {
                tracking_number: "test-tracking-number",
                tracking_url: "https://example.com/tracking",
                label_url: "https://example.com/label",
              },
            ],
          },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.fulfillment).toEqual(
          expect.objectContaining({
            id: fulfillment.id,
            shipped_at: expect.any(String),
            marked_shipped_by: expect.any(String),
            labels: [
              expect.objectContaining({
                id: expect.any(String),
                tracking_number: "test-tracking-number",
                tracking_url: "https://example.com/tracking",
                label_url: "https://example.com/label",
              }),
            ],
          })
        )
      })
}
