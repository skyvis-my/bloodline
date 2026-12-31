// Native Admin fulfillment-provider listing contract suite: the one provider declaration that no
// other suite pins.
//
// The four Admin provider bodies (the GET /admin/fulfillment-providers pair and the
// POST /admin/stock-locations/:id/fulfillment-providers pair) are already pinned by
// ../../fulfillment/admin-fulfillment-providers.mjs and
// ../../fulfillment/admin-stock-location-providers.mjs under the sources.json keys
// adminFulfillmentProviders and adminStockLocationProviders, and both are counted in the repo's
// confirmed Admin coverage. Re-pinning them here would double-count them, so this slice carries only
// integration-tests/modules/__tests__/fulfillment-providers/index.spec.ts:31-47.
//
// Market only, like the rest of native/: the native directory of the currency fixture gives the
// Axios client at MARKET_BASE and the demo admin bearer. The pinned body is a single read, so the
// runner creates, links and retires nothing; it only checks which parts of the upstream provider
// registration the native database actually serves.
//
//   node --test examples/commerce/upstream/native/shipping/provider.test.mjs
//
// Requires the native server, so sh examples/commerce/run.sh native contracts shipping sets FIXTURE
// and MARKET_BASE. Without them the whole suite skips instead of trying to reach a server.
import {describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./provider-cases.mjs"

const ready = process.env.FIXTURE && process.env.MARKET_BASE
describe("native Admin fulfillment provider listing", {skip: !ready}, () => {
  if (!ready) return
  const {api, adminHeaders} = directories().find(row => row.name === "market")
  cases({api, adminHeaders})
})
