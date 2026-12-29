import {randomUUID} from "node:crypto"
import {describe,before} from "node:test"
import {cases} from "./cases.mjs"
import {paymentModule} from "../../payments/payment-module.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The original seeder reaches its 1272 total through a $100 variant, a $1100 shipping option
// priced per region and the 6% NY default rate from setupTaxStructure. Credit lines depend on
// the captured amount and the order total only, so this fixture reaches the same 1272 with one
// untaxed line and keeps the suite off the tax, fulfillment and inventory modules.
const ORDER_TOTAL = 1272
const PROVIDER = "pp_system_default"

for (const {api, name, adminHeaders} of directories()) {
  const market = name === "market"
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}
  const {Modules, getContainer} = paymentModule(market, api, adminHeaders)
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
  const base = {}
  // Authorizing and canceling a payment has no admin route on either server, so the module
  // object from payments/payment-module.mjs stands in for container.resolve(Modules.PAYMENT).
  // On Medusa those two calls shell out to src/scripts/authorize.js.
  const container = {resolve: (key) => key === Modules.PAYMENT ? {
    ...getContainer().resolve(key),
    // The store route is the only session entry point here. It takes the amount from the
    // collection rather than the amount the original passes, so the extra intents cover the
    // remaining balance instead of the fixed 1272 and 75 of the original.
    createPaymentSession: async (collection) =>
      (await api.post("/store/payment-collections/" + collection + "/payment-sessions",
        {provider_id: PROVIDER}, storeHeaders)).data.payment_collection.payment_sessions[0],
  } : getContainer().resolve(key)}

  async function createOrderSeeder() {
    let cart = (await api.post("/store/carts", {currency_code: "usd",
      email: "tony@stark-industries.com", region_id: base.region.id,
      sales_channel_id: base.salesChannel.id,
      items: [{quantity: 1, variant_id: base.variantId}]}, storeHeaders)).data.cart
    if (market) {
      const {data} = await api.post("/store/carts/" + cart.id + "/quote", {country: "us",
        address: "1 Main St", email: "tony@stark-industries.com", coupon: ""}, storeHeaders)
      cart = data.cart
    }
    const collection = (await api.post("/store/payment-collections", {cart_id: cart.id},
      storeHeaders)).data.payment_collection
    await api.post("/store/payment-collections/" + collection.id + "/payment-sessions",
      {provider_id: PROVIDER}, storeHeaders)
    const {order} = (await api.post("/store/carts/" + cart.id + "/complete", {}, market
      ? {headers: {...storeHeaders.headers, "Idempotency-Key": randomUUID(),
          "If-Match": '"' + cart.version + '"', Prefer: "return=representation"}}
      : storeHeaders)).data
    // Medusa selects the collection with its payments through the default admin order
    // projection. Market validates the fields its order route allowlists, so the fixture asks
    // for the same relations by name and the case reads them from the returned order.
    const {data} = await api.get("/admin/orders/" + order.id +
      (market ? "?fields=*payment_collections,*payment_collections.payments" : ""), adminHeaders)
    return {order: data.order}
  }

  describe(name + " Admin order cancel credit line", () => {
    before(async () => {
      const region = (await admin("regions", {name: "Credit line US", currency_code: "usd"})).region
      await admin("regions/" + region.id, {payment_providers: [PROVIDER]})
      // run.sh parity opens the retail channel Market matches carts against, and Medusa needs
      // a publishable key linked to the channel the variant sells through.
      const salesChannel = market ? {id: "retail"}
        : (await admin("sales-channels", {name: "first channel", description: "channel"})).sales_channel
      if (!market) {
        const key = (await admin("api-keys", {title: "Credit line key", type: "publishable"})).api_key
        await admin("api-keys/" + key.id + "/sales-channels", {add: [salesChannel.id]})
        storeHeaders.headers["x-publishable-api-key"] = key.token
      }
      const {product} = await admin("products", {title: "Credit line fixture", status: "published",
        sales_channels: [{id: salesChannel.id}],
        options: [{title: "size", values: ["large"]}],
        variants: [{title: "Test variant", sku: "credit-line-variant", manage_inventory: false,
          options: {size: "large"}, prices: [{currency_code: "usd", amount: ORDER_TOTAL}]}],
        ...(!market && {shipping_profile_id: (await admin("shipping-profiles",
          {name: "credit-line", type: "default"})).shipping_profile.id})})
      Object.assign(base, {region, salesChannel, variantId: product.variants[0].id})
    })
    cases({api, adminHeaders, Modules, container, createOrderSeeder})
  })
}
