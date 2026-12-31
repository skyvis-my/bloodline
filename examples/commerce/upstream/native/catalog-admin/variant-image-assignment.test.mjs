// Runs the pinned Admin variant-image batch cases against the native market server only.
import assert from "node:assert/strict"
import {afterEach, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./variant-image-assignment-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

describe("native Admin variant image assignment", () => {
  // Both pinned describes build their own product, variants and images inside the body, so this
  // runner seeds nothing and passes no fixture rows. It only keeps the products those bodies mint
  // from leaking into the catalog the neighbouring slices count on.
  const created = []
  api.interceptors.response.use((response) => {
    const route = (response.config.url ?? "").split("?")[0]
    if (response.config.method === "post" && route === "/admin/products" && response.data?.product?.id) {
      created.push(response.data.product.id)
    }
    return response
  })
  afterEach(async () => {
    while (created.length) {
      await api.delete("/admin/products/" + created.pop(), adminHeaders).catch(() => {})
    }
  })
  cases({api, adminHeaders})
})
