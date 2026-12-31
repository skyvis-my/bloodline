// Local checkout invariants beyond the Medusa body pins.
import {before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {host, shippingAddressData} from "../promotions/fixture.mjs"

const h = host()
const post = async (path,body) => (await h.api.post("/store/"+path,body,h.storeHeaders)).data
async function ready() {
  const cart = await h.createCart({shipping_address:shippingAddressData})
  await post("carts/"+cart.id+"/shipping-methods",{option_id:h.shippingOption.id})
  const {payment_collection} = await post("payment-collections",{cart_id:cart.id})
  return {cart, select: () => post("payment-collections/"+payment_collection.id+"/payment-sessions",
    {provider_id:"pp_system_default"})}
}
describe("Store system checkout receipts", () => {
  before(async () => { await h.before(); await h.shipping() })

  it("binds completion to the selected version and replays the order", async () => {
    const {cart,select} = await ready()
    const complete = () => post("carts/"+cart.id+"/complete",{})
    await assert.rejects(complete(), e => e.response?.status === 400)
    await select()
    const first = await complete()
    assert.ok(first.order.id)
    await assert.rejects(h.api.post("/store/carts/"+cart.id+"/complete",{}, {
      headers:{...h.storeHeaders.headers, Authorization:"Bearer bob"},
    }), e => e.response?.status === 404)
    const again = await complete()
    assert.equal(again.order.id,first.order.id)
  })

  it("requires a new selection after changing the cart quantity", async () => {
    const {cart,select} = await ready()
    await select()
    await post("carts/"+cart.id+"/line-items/"+cart.items[0].id,{quantity:2})
    await assert.rejects(post("carts/"+cart.id+"/complete",{}), e => e.response?.status === 400)
    const current = (await h.api.get("/store/carts/"+cart.id,h.storeHeaders)).data.cart
    assert.equal(current.completed_at,null)
    assert.equal(current.items[0].quantity,2)
  })
})
