// Runs the pinned native Admin variant option batch cases against the market server only.
import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {cases} from "./variant-options-cases.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api, adminHeaders}] = directories()

// These nine titles are in the harness's optionsCases set, so it rebuilds baseProduct with its
// size/color options and seeds colorOption and sizeOption over Admin HTTP before every case.
// The name must stay "market": that is the native server and what keys the usd/eur/dkk regions.
products({name: "market", api, adminHeaders}, cases)
