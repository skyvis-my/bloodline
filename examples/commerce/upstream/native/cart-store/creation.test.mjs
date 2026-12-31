// Host for the pinned Store cart creation contract: 5 upstream cases from
// cart/store/cart.spec.ts lines 226-262, 337-429, 431-579, 606-642 and 914-955, byte for byte in
// creation-cases.mjs (source-check.mjs proves it). Together they are the cart build contract this
// lane had never executed: the line projection a new cart returns, quantity-tier price resolution
// with the full totals set, two lines for one variant split by metadata, a sale price list with its
// compare-at, and the merge plus promotion adjustment when a line is added to an existing cart.
import {describe, before, beforeEach, afterEach} from "node:test"
import {cases} from "./creation-cases.mjs"
import {host, shippingAddressData, ProductStatus} from "./fixture.mjs"

const h = host()
const {api, adminHeaders, region, salesChannel, product, cart, promotion, storeHeaders,
  storeHeadersWithCustomer} = h

// Lines 337 and 431 both POST the same product handle and sku, which upstream separated with
// dbUtils.restore(). The host cannot retire records it never created, so the route is watched and
// whatever a case adds is released with it.
const inline = []
const releaseInline = async () => {
  const errors = []
  while (inline.length) {
    const id = inline.pop()
    await api.delete("/admin/products/" + id, adminHeaders).catch((error) => {
      if (![404, 409].includes(error.response?.status)) errors.push(error)
    })
  }
  if (errors.length) throw new AggregateError(errors, "inline product cleanup failed")
}

describe("native Store cart creation", () => {
  before(async () => {
    await h.before()
    api.interceptors.response.use((response) => {
      if (response.config?.method === "post" && response.config.url === "/admin/products") {
        const id = response.data?.product?.id
        if (id) inline.push(id)
      }
      return response
    })
  })
  beforeEach(async (t) => {
    await h.reset()
    // cart.spec.ts line 581: the active SALE list is created per test, never for the whole suite,
    // because left live it would re-price the carts that still expect 1500.
    if (t.name === "should successfully create cart with price from price list") {
      await h.seedPriceList(350)
    }
    // cart.spec.ts line 900: the merge case starts from a cart holding one of the same variant,
    // created as a guest with the active promotion code.
    if (t.name === "should add item to cart") await h.seedCart({}, false)
  })
  afterEach(releaseInline)
  cases({api, adminHeaders, storeHeaders, storeHeadersWithCustomer, region, salesChannel, product,
    cart, promotion, shippingAddressData, ProductStatus})
})
