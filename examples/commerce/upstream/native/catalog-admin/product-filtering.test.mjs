// Runs the pinned native Admin product filtering cases against the market server only.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {cases} from "./product-filtering-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

// The filter counts are pinned to the four-product fixture, so the seed of base/proposed/
// published/deleted products plus collections, type, tags and the shipping profile is
// rebuilt over Admin HTTP before every case and swept afterwards. Price-list and
// sales-channel rows that a case creates itself are tracked by the fixture's interceptor.
products({name: "market", api, adminHeaders}, cases)
