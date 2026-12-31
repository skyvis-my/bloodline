// Runs the pinned native Admin product-image cases against the market server only.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {cases} from "./images-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

// The fixture seeds baseProduct with image-one and image-two and rebuilds every row before
// each case, so the update bodies that replace or clear images cannot leak between cases.
products({name: "market", api, adminHeaders}, cases)
