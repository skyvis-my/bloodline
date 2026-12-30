import assert from "node:assert/strict"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./cases.mts"

const [{api,adminHeaders,storeHeaders}] = directories()
const promotionModuleService = {
  async createPromotions(body) {
    return (await api.post("/admin/promotions",body,adminHeaders)).data.promotion
  },
}
const cartModuleService = {
  async createCarts({currency_code,items}) {
    const id = process.env.CONCURRENT_CART
    assert.ok(id)
    const {data:{cart}} = await api.get("/store/carts/"+id,storeHeaders)
    assert.equal(cart.currency_code,currency_code)
    assert.equal(cart.items.length,items.length)
    assert.partialDeepStrictEqual(cart.items[0],items[0])
    assert.deepEqual(cart.items[0].adjustments,[])
    return cart
  },
}
cases({api,storeHeaders,promotionModuleService,cartModuleService})
