import {describe, it} from "node:test"
import assert from "node:assert/strict"
import {native, placeGuestOrder, shopper} from "./fixture.mjs"
import {cases} from "./transfer-guest-cases.mts"

const setup = native()
const {api, adminHeaders} = setup
const createOrderSeeder = () => placeGuestOrder(setup, "tony@stark-industries.com")

describe("native immediate Admin transfer to a guest", () => {
  cases({api, adminHeaders, user: {id: "admin"}, createOrderSeeder, container: undefined})

  it("refuses a registered recipient without changing the order", async () => {
    const {order} = await createOrderSeeder()
    const registered = await shopper(api, "bob@example.test", "bob")
    const path = "/admin/orders/" + order.id
    const response = await api.post(path + "/transfer/guest", {email: registered.email},
      {...adminHeaders, validateStatus: () => true})
    assert.equal(response.status, 400)
    assert.equal(response.data.type, "invalid_data")
    assert.equal(response.data.message, "Cannot transfer order: " + order.id +
      " to registered customer account: " + registered.email + ". Only guest customers are allowed.")
    assert.deepEqual((await api.get(path + "/changes", adminHeaders)).data.order_changes, [])
  })
})
