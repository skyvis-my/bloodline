import {it} from "node:test"
import {expect} from "expect"

// Slice fulfillment-set: the Admin fulfillment-set RBAC pair that no parity suite pins.
//
// Pinned from integration-tests/http/__tests__/fulfillment/admin/fulfillment-sets-rbac.spec.ts,
// lines 87-97 and 99-110, at Medusa commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9. The five
// lifecycle bodies in the sibling fulfillment-sets.spec.ts are already pinned by
// ../../parity/fulfillment-sets/ranges.json, so this slice holds only the two RBAC declarations,
// which exercise POST /admin/fulfillment-sets/{id}/service-zones under two different actors.

// Bodies below are byte-exact upstream text. Free identifiers are supplied by the runner:
// api, the captured set id, the shared service zone payload, and the two actor header sets.
export function cases({api, fulfillmentSetId, serviceZone, creatorHeaders, editorHeaders}) {
      it("forbids adding a service zone without fulfillment_set:update", async () => {
        const error = await api
          .post(
            `/admin/fulfillment-sets/${fulfillmentSetId}/service-zones`,
            serviceZone,
            creatorHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(403)
      })
      it("allows adding a service zone with fulfillment_set:update", async () => {
        const response = await api.post(
          `/admin/fulfillment-sets/${fulfillmentSetId}/service-zones`,
          serviceZone,
          editorHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.fulfillment_set.service_zones).toEqual([
          expect.objectContaining({ name: "EU" }),
        ])
      })
}
