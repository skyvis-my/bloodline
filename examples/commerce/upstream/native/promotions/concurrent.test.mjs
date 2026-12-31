// Host for the pinned concurrent-coupon contract: 1 upstream case, byte for byte in
// concurrent-cases.mts (source-check.mjs proves it). The case drives the promotion and cart module
// services directly, which an HTTP runner reaches through the routes that mint the same rows.
import {describe, afterEach, before} from "node:test"
import {cases} from "./concurrent-cases.mts"
import {host} from "./fixture.mjs"

const h = host()
const {api, storeHeaders, promotionModuleService, cartModuleService} = h
const promos = h.janitor("/admin/promotions?limit=100", "promotions", "promotions")

describe("native concurrent cart promotions", () => {
  before(async () => {
    await h.before()
    await promos.settle()
  })
  afterEach(promos.release)
  cases({api, storeHeaders, promotionModuleService, cartModuleService})
})
