// Runs the pinned Admin product-option cases against the native market server only.
import assert from "node:assert/strict"
import {afterEach, before, beforeEach, describe} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./product-options-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

describe("native Admin product options", () => {
  // Upstream fills option1 and option2 in a beforeEach and reads their ids inside the bodies,
  // so the fixture rows keep one identity and are refilled before every case.
  const option1 = {}
  const option2 = {}
  const seed = async (target, body) => {
    const {data: {product_option: row}} = await api.post("/admin/product-options", body, adminHeaders)
    assert.ok(row?.id, "native Admin refused " + JSON.stringify(body))
    for (const key of Object.keys(target)) delete target[key]
    Object.assign(target, row)
  }
  // Medusa starts with an empty registry. Detach the demo product's seeded option.
  before(async () => {
    await api.post("/admin/products/tea/options/batch", {add: [], remove: ["opt_pack"]}, adminHeaders)
  })
  const sweep = async () => {
    const {data: {product_options}} = await api.get("/admin/product-options", adminHeaders)
    for (const row of product_options) {
      if (["option1","option2","option3"].includes(row.title))
        await api.delete("/admin/product-options/" + row.id, adminHeaders)
    }
  }
  beforeEach(async () => {
    await sweep()
    await seed(option1, {title: "option1", values: ["A", "B", "C"]})
    await seed(option2, {title: "option2", values: ["D", "E"], is_exclusive: true})
  })
  afterEach(sweep)
  cases({api, adminHeaders, option1, option2})
})
