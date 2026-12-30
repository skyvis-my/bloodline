// Comparison client for Medusa scenarios that omit native checkout evidence.
// Keep the raw requests available separately. Never replace an API response.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"

export function checkoutClient(api) {
  const carts = new Map()
  return {
    get: api.get.bind(api),
    async post(path,body,options) {
      if (path === "/store/carts") {
        const response = await api.post(path,body,options)
        carts.set(response.data.cart.id, {
          address:body.shipping_address, codes:body.promo_codes ?? [], key:randomUUID(),
        })
        return response
      }
      if (path === "/store/payment-collections") {
        const cart = carts.get(body.cart_id)
        assert.ok(cart, "the checkout client must have created this cart")
        const {data:{cart:quoted}} = await api.post("/store/carts/"+body.cart_id+"/quote", {
          country:cart.address.country_code.toLowerCase(), province:cart.address.province,
          address:cart.address.address_1, email:"limits@example.test", coupons:cart.codes,
        },options)
        assert.ok(quoted.quote)
        assert.equal(quoted.id,body.cart_id)
        const response = await api.post(path,body,options)
        assert.equal(response.data.payment_collection.amount,quoted.total)
        cart.version = quoted.version
        return response
      }
      const complete = path.match(/^\/store\/carts\/([^/]+)\/complete$/)
      if (complete) {
        const cart = carts.get(complete[1])
        assert.ok(cart?.version, "a reviewed quote is required before checkout")
        return api.post(path,body,{...options,headers:{...options.headers,
          "If-Match":'"'+cart.version+'"',"Idempotency-Key":cart.key,
        }})
      }
      return api.post(path,body,options)
    }
  }
}
