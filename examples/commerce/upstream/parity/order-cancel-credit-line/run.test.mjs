import {randomUUID} from "node:crypto"
import {describe,before,after} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The original seeder reaches its 1272 total through a $100 variant, a $1100 shipping option
// priced per region and the 6% NY default rate from setupTaxStructure. Credit lines depend on
// the captured amount and the order total only, so the paired fixture reaches the same 1272 with
// one untaxed line and keeps the suite off the tax, fulfillment and inventory modules. The native
// subject completes a cart only through a retail channel and a serviced location, so that lane
// splits the same 1272 across a 972 line and the 300 flat option its seed builds.
const ORDER_TOTAL = 1272
const SHIPPING_TOTAL = 300
const LINE_TOTAL = ORDER_TOTAL - SHIPPING_TOTAL
const PROVIDER = "pp_system_default"
const Modules = {PAYMENT: "payment", LOCKING: "locking"}
// Market's refund takes the amount and a printable reason and refuses anything else
// (native/sql/42_refund.sql:26-45); the pinned body carries only the amount.
const REFUND_REASON = "Pre-cancellation refund"
const native = process.env.COMMERCE_SUBJECT === "native"
const EMAIL = "tony@stark-industries.com"
const SHIP = {address_1: "test address 1", address_2: "test address 2", city: "ny",
  country_code: "us", province: "ny", postal_code: "94016"}
const BILL = {...SHIP, address_1: "test billing address 1", address_2: "test billing address 2"}

for (const {api, name, adminHeaders} of directories()) {
  const market = name === "market"
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
  const base = {}
  const placed = {}

  // Market needs a replay key on every guarded admin write. Its capture command now takes an amount
  // in minor units and only falls back to the remaining authorization when the key is absent
  // (native/sql/41_capture.sql:74-85), so the pinned capture bodies are forwarded unchanged and a
  // partial capture settles as the partial capture the original sent. Anything besides an amount is
  // still a 400 there, which is why the refund arm keeps taking only the amount plus the printable
  // reason Market requires.
  const guarded = market ? api.interceptors.request.use(config => {
    const write = config.url?.match(/^\/admin\/payments\/[^/]+\/(capture|refund)$/)
    if (write) {
      config.headers["Idempotency-Key"] = randomUUID()
      if (write[1] === "refund" && config.data && config.data.reason === undefined)
        config.data = {...config.data, reason: REFUND_REASON}
    }
    return config
  }) : undefined

  // The payment module is reached over HTTP only, so nothing here shells out to a provider script
  // or to the ledger. Authorizing does have an admin route on both servers (upstream/routes.txt:332)
  // and its reply is {order, is_authorized}, so the handle the cases carry forward is the session
  // the payment was minted from.
  const payment = {
    // The store route is the only session entry point here. It takes the amount from the
    // collection rather than the amount the original passes, so the extra intents cover the
    // remaining balance instead of the fixed 1272 and 75 of the original. Market keeps one
    // session per collection and answers a repeat with the stored one
    // (examples/commerce/native/admin/orders/payments.blood:89-94).
    createPaymentSession: async (collection) =>
      (await api.post("/store/payment-collections/" + collection + "/payment-sessions",
        {provider_id: PROVIDER}, storeHeaders)).data.payment_collection.payment_sessions[0],
    authorizePaymentSession: async (session) =>
      ({id: session, is_authorized: (await admin("orders/" + placed.id + "/payment-sessions/authorize",
        {payment_session_id: session})).is_authorized}),
    // No route on either server reverses one payment: upstream/routes.txt lists a cancel arm for
    // orders, fulfillments, returns, claims, exchanges, drafts and transfers and none for payments.
    // Market refunds the outstanding balance inside POST /admin/orders/:id/cancel
    // (native/sql/50_fulfill.sql:56-77) and frees a session only by withdrawing the whole unsettled
    // collection, so the cases that cancel individual payments have nothing to call.
    cancelPayment: () => {
      throw new Error(name + " serves no HTTP route that cancels a single payment")
    },
  }
  const container = {resolve: (key) => {
    if (key !== Modules.PAYMENT) throw new Error("Unknown module")
    return payment
  }}

  async function createOrderSeeder() {
    // The native cart is served only under a channel-scoped key and needs both addresses before it
    // can price a fulfillment set, so it seeds the way order-read/checkout.mjs does.
    let cart = (await api.post("/store/carts", native
      ? {region_id: base.region.id, sales_channel_id: base.salesChannel.id, email: EMAIL,
        shipping_address: SHIP, billing_address: BILL,
        items: [{quantity: 1, variant_id: base.variantId}]}
      : {currency_code: "usd", email: EMAIL, region_id: base.region.id,
        sales_channel_id: base.salesChannel.id,
        items: [{quantity: 1, variant_id: base.variantId}]}, storeHeaders)).data.cart
    if (market) {
      const {data} = await api.post("/store/carts/" + cart.id + "/quote", native
        ? {email: EMAIL, address: SHIP.address_1, country: "us", province: SHIP.province,
          coupon: "", option_id: base.option.id}
        : {country: "us", address: "1 Main St", email: EMAIL, coupon: ""}, storeHeaders)
      cart = data.cart
    }
    const collection = (await api.post("/store/payment-collections", {cart_id: cart.id},
      storeHeaders)).data.payment_collection
    const session = (await api.post("/store/payment-collections/" + collection.id +
      "/payment-sessions", {provider_id: PROVIDER}, storeHeaders)).data.payment_collection
      .payment_sessions[0]
    const {order} = (await api.post("/store/carts/" + cart.id + "/complete", {}, market
      ? {headers: {...storeHeaders.headers, "Idempotency-Key": randomUUID(),
          "If-Match": '"' + cart.version + '"', Prefer: "return=representation"}}
      : storeHeaders)).data
    placed.id = order.id
    // An outstanding session records no payment row, so the cases would read payments[0] off an empty
    // relation. The admin authorize command is the only route here that settles one (40_payments.sql:385-391),
    // so the fixture drives it before projecting the order.
    await payment.authorizePaymentSession(session.id)
    // Market selects the collection with its payments through the payment picks its order route
    // allowlists, so the fixture asks for those relations by name and the case reads them from the
    // returned order.
    const {data} = await api.get("/admin/orders/" + order.id +
      (market ? "?fields=*payment_collections,*payment_collections.payments" : ""), adminHeaders)
    return {order: data.order}
  }

  describe(name + " Admin order cancel credit line", () => {
    before(async () => {
      if (native) {
        // The native subject ships no retail channel, no country-bearing location and no
        // storefront key, and completion needs all three, so this lane seeds them the way the
        // shared order-read checkout does but under the ids this suite owns. Only the fixed reg_us
        // region carries the default provider out of the box, so the seed files no region of its
        // own and the cart stays on that one.
        const mint = async (path, body) => (await api.post("/admin/" + path, body,
          {...adminHeaders, validateStatus: (status) => status < 300 || status === 409})).data
        const salesChannel = {id: "credit-line-retail"}
        await mint("sales-channels", {...salesChannel, name: "Credit line retail",
          kind: "retail", currency: "usd"})
        const {stock_location: filed} = await mint("stock-locations",
          {id: "credit-line-depot", name: "Credit line depot", country: "us"})
        const depot = filed ?? {id: "credit-line-depot"}
        const {api_key: key} = await mint("api-keys",
          {title: "Credit line storefront", type: "publishable"})
        if (key?.id) {
          await mint("api-keys/" + key.id + "/sales-channels", {add: [salesChannel.id]})
          storeHeaders.headers["x-publishable-api-key"] = key.id
        }
        await admin("stock-locations/" + depot.id + "/sales-channels", {add: [salesChannel.id]})
        await admin("stock-locations/" + depot.id + "/fulfillment-providers",
          {add: ["manual_manual"]})
        const {shipping_profile: profile} = await admin("shipping-profiles",
          {name: "credit-line", type: "default"})
        const {stock_location: serviced} = await admin("stock-locations/" + depot.id +
          "/fulfillment-sets?fields=*fulfillment_sets",
          {name: "Credit line dispatch", type: "shipping"})
        const zone = "credit-line-zone"
        await admin("fulfillment-sets/" + serviced.fulfillment_sets[0].id + "/service-zones",
          {id: zone, name: "Credit line US", country: "us"})
        const {shipping_option: option} = await admin("shipping-options",
          {name: "Credit line express", service_zone_id: zone, shipping_profile_id: profile.id,
            provider_id: "manual_manual", price_type: "flat",
            prices: [{currency_code: "usd", amount: SHIPPING_TOTAL}],
            type: {label: "Express", description: "Credit line express", code: "credit-line"}})
        const {inventory_item: inventory} = await admin("inventory-items",
          {sku: "credit-line-variant"})
        await admin("inventory-items/" + inventory.id + "/location-levels",
          {location_id: depot.id, stocked_quantity: 20})
        const {product} = await admin("products", {title: "Credit line fixture",
          status: "published", shipping_profile_id: profile.id,
          sales_channels: [{id: salesChannel.id}],
          options: [{title: "size", values: ["large"]}],
          variants: [{title: "Test variant", sku: "credit-line-variant", options: {size: "large"},
            inventory_items: [{inventory_item_id: inventory.id, required_quantity: 1}],
            prices: [{currency_code: "usd", amount: LINE_TOTAL}]}]})
        Object.assign(base, {region: {id: "reg_us"}, salesChannel, option,
          variantId: product.variants[0].id})
        return
      }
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
    if (guarded !== undefined) after(() => api.interceptors.request.eject(guarded))
    cases({api, adminHeaders, Modules, container, createOrderSeeder})
  })
}
