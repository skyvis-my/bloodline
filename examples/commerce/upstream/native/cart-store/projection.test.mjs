// Host for the pinned Store cart projection-scope contract: 5 upstream cases from
// cart/store/cart.spec.ts lines 2002-2085, 2422-2463, 5795-5838, 6342-6376 and 6793-6840, byte for
// byte in projection-cases.mjs (source-check.mjs proves it). These are the three gaps this lane had
// named and never measured: tax lines must follow the region's automatic-taxes flag and the shipping
// country when a cart changes region, a sale price list must survive a merged line as a compare-at,
// and a cart email must never impersonate a bound customer.
import {describe, before, beforeEach} from "node:test"
import {cases} from "./projection-cases.mjs"
import {host, shippingAddressData, ProductStatus, PriceListType} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, region, otherRegion, noAutomaticRegion, salesChannel, product, cart,
  promotion, customer, storeHeaders, storeHeadersWithCustomer} = h

describe("native Store cart projection scope", () => {
  before(h.before)
  beforeEach(async (t) => {
    await h.reset()
    // cart.spec.ts line 5505: every case in the POST /store/carts/:id describes starts from a guest
    // cart holding one t-shirt line and the active promotion code, shipped to CA.
    await h.seedCart({}, false)
    // cart.spec.ts line 2364: the unscoped SALE list is a per-test record, retired with the case.
    if (t.name === "should add price from price list and set compare_at_unit_price") {
      await h.seedPriceList(350)
    }
  })
  cases({api, adminHeaders, storeHeaders, storeHeadersWithCustomer, region, otherRegion,
    noAutomaticRegion, salesChannel, product, cart, promotion, customer, shippingAddressData,
    ProductStatus, PriceListType})
})
