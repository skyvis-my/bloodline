// Runs the pinned native Admin product batch cases against the market server only.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {cases} from "./product-batch-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

// The batch rows assert live counts against the four-product snapshot (base, proposed,
// published plus a deleted row), so the fixture seed is rebuilt over Admin HTTP before every
// case and swept afterwards. "market" is the native server and the region setup key for the
// usd/eur/dkk prices the pinned bodies write.
products({name: "market", api, adminHeaders}, cases)
