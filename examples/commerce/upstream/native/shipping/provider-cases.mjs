import {it} from "node:test"
import {expect} from "expect"

// Slice provider: the fulfillment-provider listing declaration that no other suite pins.
//
// Pinned byte-for-byte from integration-tests/modules/__tests__/fulfillment-providers/index.spec.ts,
// lines 31-47, at Medusa commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in
// provider.ranges.json and re-read from that git object by source-check.mjs here. The four Admin
// provider declarations in the two sibling fulfillment-provider.spec.ts files are already pinned by
// ../../fulfillment/admin-fulfillment-providers.mjs and
// ../../fulfillment/admin-stock-location-providers.mjs (sources.json keys
// adminFulfillmentProviders and adminStockLocationProviders), so this slice holds only this
// remaining declaration.
//
// Bodies below are byte-exact upstream text. Free identifiers supplied by the runner: api and
// adminHeaders, both taken straight from the native market directory with no response rewriting.
export function cases({api, adminHeaders}) {
      it("should list all fulfillment providers", async () => {
        const response = await api.get(
          `/admin/fulfillment-providers`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.fulfillment_providers).toEqual(
          expect.arrayContaining([
            { id: "manual_test-provider", is_enabled: true },
            {
              id: "manual-calculated_test-provider-calculated",
              is_enabled: true,
            },
          ])
        )
      })
}
