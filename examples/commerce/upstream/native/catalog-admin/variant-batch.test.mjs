// Runs the pinned native Admin variant batch cases against the market server only.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {cases} from "./variant-batch-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

// Both bodies price variants in usd and dkk and one reads back *variants.prices, so the seed runs
// on the name the fixture keys its usd/eur/dkk region setup on: "market", not "native". The pinned
// describe mints its own two-variant product inside each body, so the case only needs the shipping
// profile and the product fixture the seed already hands over.
products({name: "market", api, adminHeaders}, cases)
