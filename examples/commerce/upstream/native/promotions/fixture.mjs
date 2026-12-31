// Shared native host for the pinned promotion slices. The pinned bodies in *-cases.mjs are
// upstream's, byte for byte; everything they read from the outside — the client, the headers, the
// seeded catalog, the two module services one block resolves — comes from here, through the public
// HTTP routes of the market under test (COMMERCE_SUBJECT=native, MARKET_BASE from run.sh).
//
// Seeding follows upstream's shape so a refusal fails the case instead of handing the body a
// substitute record. The lifecycle mirrors dbUtils.snapshot()/restore(): before() builds the
// storefront once, reset() rebuilds the per-case records, after() releases what was created.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after as teardown, afterEach} from "node:test"
import {execFileSync} from "node:child_process"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native", "the promotion pins describe the native market")
const [{api, adminHeaders}] = directories()

// integration-tests/helpers/shipping-address-data.ts
export const shippingAddressData = {
  address_1: "test address 1",
  address_2: "test address 2",
  city: "SF",
  country_code: "US",
  province: "CA",
  postal_code: "94016",
}

// The store header set generateStoreHeaders() returns upstream, kept as a factory so a case that
// mints its own key gets its own header object. Upstream reads publishableKey.token; native answers
// store routes with the key row's id, the same value the sibling native hosts send.
export const generateStoreHeaders = ({publishableKey} = {}) => ({
  headers: {
    "x-publishable-api-key": publishableKey?.token ?? publishableKey ?? "",
    "content-type": "application/json",
    Authorization: "Bearer alice",
  },
})

// integration-tests/http/__fixtures__/product.ts at the pinned commit, the body several cart slices
// spread a product from. Only the identity fields are local: native keeps handles and skus unique
// and one database holds the whole run, so the bare "t-shirt" would collide with the first slice
// that publishes it. The getters hand every spread its own suffix, which is why the fixtures stay
// objects rather than frozen data.
export const medusaTshirtProduct = (run = "seed") => {
  let taken = 0
  const id = () => run + "-" + ++taken
  const prices = [{amount: 1500, currency_code: "usd"}, {amount: 1500, currency_code: "eur"},
    {amount: 1300, currency_code: "dkk"}]
  const variant = (color) => ({
    title: "S / " + color,
    sku: "SHIRT-S-" + color.toUpperCase() + "-" + id(),
    options: {Size: "S", Color: color},
    manage_inventory: false,
    prices,
  })
  return {
    title: "Medusa T-Shirt",
    get handle() {
      return "t-shirt-" + id()
    },
    status: "published",
    options: [{title: "Size", values: ["S"]}, {title: "Color", values: ["Black", "White"]}],
    get variants() {
      return [variant("Black"), variant("White")]
    },
  }
}

export const Modules = {PROMOTION: "promotion", CART: "cart"}

export function host() {
  const run = randomUUID().slice(0, 8)
  const region = {}
  const salesChannel = {}
  const shippingProfile = {}
  const shippingOption = {}
  const product = {}
  const customer = {}
  const cart = {}
  const tshirt = medusaTshirtProduct(run)
  const publishableRef = {}
  // Live header objects: cases({...}) is called while the file is collected, before before() mints
  // the key, so the header value is filled in place the way native/visibility.test.mjs does it.
  const storeHeaders = generateStoreHeaders({publishableKey: {token: ""}})
  const storeHeadersWithCustomer = generateStoreHeaders({publishableKey: {token: ""}, customer: true})
  const records = {api, adminHeaders, region, salesChannel, shippingProfile, shippingOption,
    product, customer, cart}
  const created = []
  let keys = 0
  let restoreChannel, observer, caseKey, storeId
  const caseRegions = [], caseSkus = []
  afterEach(async () => {
    while (caseSkus.length) {
      const [id, variant] = caseSkus.pop()
      await admin("products/"+id+"/variants/"+variant, {sku:"retired-"+randomUUID()})
    }
    while (caseRegions.length) {
      const id = caseRegions.pop()
      await admin("regions/"+id, {countries:[]})
    }
    if (caseKey) {
      await admin("stores/"+caseKey.store, {default_sales_channel_id:salesChannel.id})
      caseKey = undefined
    }
  })
  const admin = async (path, body) =>
    (await api.post("/admin/" + path, body, adminHeaders)).data
  const take = (path, row) => {
    created.push([path, row.id])
    return row
  }
  const listed = async (path, key) =>
    (await api.get(path, adminHeaders).catch(() => ({data: {}}))).data?.[key] ?? []

  // dbUtils.restore() upstream dropped every row a case created; one database holds this whole run,
  // so a host settles a snapshot after seeding and releases whatever a case added on top of it.
  const janitor = (path, key, route) => {
    const keep = new Set()
    return {
      async settle() {
        for (const {id} of await listed(path, key)) keep.add(id)
      },
      async release() {
        for (const {id} of await listed(path, key))
          if (!keep.has(id)) await api.delete("/admin/" + route + "/" + id,
            {...adminHeaders, validateStatus: (s) => s < 300 || s === 404 || s === 409}).catch(() => {})
      },
    }
  }

  // The pinned bodies resolve these two services through the Medusa container. An HTTP runner
  // holds no container, so the same calls go to the routes that create the same records; a
  // refusal surfaces as the case failing rather than as a substitute shape.
  const promotionModuleService = {
    async createPromotions(body) {
      const {promotion} = await admin("promotions", body)
      assert.ok(promotion?.id, "native refused the upstream promotion body")
      return promotion
    },
    async listPromotions() {
      return listed("/admin/promotions?limit=100", "promotions")
    },
  }
  const cartModuleService = {
    async createCarts(body) {
      // The module accepts explicit fixture IDs. Store writes still use
      // server-generated IDs, so only the temporary test role can rename one.
      assert.equal(body.items.length,1)
      const [item] = body.items
      assert.match(item.id,/^[a-z0-9_-]{1,64}$/)
      const row = take("products", (await admin("products", {
        title:item.title, handle:"concurrent-fixture", status:"published",
        shipping_profile_id:shippingProfile.id, sales_channels:[{id:salesChannel.id}],
        options:[{title:"Size",values:["S"]}],
        variants:[{title:"S",options:{Size:"S"},manage_inventory:false,
          prices:[{currency_code:body.currency_code,amount:item.unit_price}]}],
      })).product)
      const cart = await createCart({currency_code:body.currency_code,
        items:[{variant_id:row.variants[0].id, quantity:item.quantity}]})
      const id = cart.items[0].id
      assert.match(id,/^cali_[a-f0-9]{32}$/)
      const changed = execFileSync("psql", ["-XAtq","-v","ON_ERROR_STOP=1","-U","promotion_fixture",
        "-c", `UPDATE public.promotion_fixture_lines SET id='${item.id}' WHERE id='${id}' RETURNING id`],
        {encoding:"utf8",env:{...process.env,PGPASSWORD:process.env.PROMOTION_FIXTURE_PASSWORD}})
      assert.equal(changed.trim(),item.id)
      return cart
    },
  }
  // Expose the native workflow result separately from the persisted cart.
  const updateCartPromotionsWorkflow = () => ({
    async run({input}) {
      assert.equal(input.action, "add")
      const {data} = await api.post("/store/carts/" + input.cart_id + "/promotions",
        {promo_codes: input.promo_codes}, storeHeaders)
      return {result: data.cart}
    },
  })

  const appContainer = {
    resolve(module) {
      assert.equal(module, Modules.PROMOTION, "pinned body resolves an unbuilt module: " + module)
      return promotionModuleService
    },
  }
  // Each key must be able to read the fixture channel.
  const generatePublishableKey = async () => {
    const {api_key} = await admin("api-keys",
      {title: "Promotion key " + run + "-" + ++keys, type: "publishable"})
    assert.ok(api_key?.id, "native refused the publishable key body")
    take("api-keys", api_key)
    await admin("api-keys/" + api_key.id + "/sales-channels", {add: [salesChannel.id]})
    caseKey = {id:api_key.id, store:storeId}
    return {...api_key, token: api_key.id}
  }

  async function before() {
    Object.assign(shippingProfile, take("shipping-profiles",
      (await admin("shipping-profiles", {name: "Promotions " + run, type: "default"})).shipping_profile))
    const channel = await admin("sales-channels", {name: "Promotions " + run})
    Object.assign(salesChannel, take("sales-channels", channel.sales_channel ?? channel.channel))
    const {api_key} = await admin("api-keys", {title: "Promotions " + run, type: "publishable"})
    take("api-keys", api_key)
    await admin("api-keys/" + api_key.id + "/sales-channels", {add: [salesChannel.id]})
    // Native answers with the key row's id, the same value the parity fixture sends.
    Object.assign(publishableRef, {id: api_key.id ?? api_key.token})
    assert.ok(publishableRef.id, "native returned no publishable key")
    for (const headers of [storeHeaders, storeHeadersWithCustomer])
      headers.headers["x-publishable-api-key"] = publishableRef.id

    const auth = {headers: {Authorization: "Bearer alice"}}
    const existing = await api.get("/store/customers/me", {...auth, validateStatus: (s) => s === 200 || s === 404})
    Object.assign(customer, (existing.status === 200 ? existing
      : await api.post("/store/customers", {
        email: "promo-" + run + "@example.test", first_name: "Tony", last_name: "Stark",
      }, auth)).data.customer)
    assert.ok(customer.id, "native has no customer for the cart cases")

    Object.assign(region, (await api.get("/store/regions/reg_us",
      generateStoreHeaders({publishableKey: publishableRef.id, customer: true}))).data.region)
    assert.equal(region?.currency_code, "usd", "native region reg_us is not the usd seed")

    const preferences = (await api.get("/admin/price-preferences", adminHeaders)).data.price_preferences
    if (!(preferences ?? []).some((row) => row.attribute === "currency_code" && row.value === "usd"))
      take("price-preferences", (await admin("price-preferences",
        {attribute: "currency_code", value: "usd", is_tax_inclusive: true})).price_preference)

    take("tax-rates", (await admin("tax-rates", {id:"promo-tax-"+run, country:"us",
      name:"US default", code:"USDEFAULT", rate:500, is_default:true})).taxrate)
    const [store] = (await api.get("/admin/stores", adminHeaders)).data.stores
    await admin("stores/"+store.id, {default_sales_channel_id:salesChannel.id})
    restoreChannel = () => admin("stores/"+store.id, {default_sales_channel_id:store.default_sales_channel_id})
    storeId = store.id
    await createProduct(product)
    // Native scopes keys to channels and uses the store default for products
    // published without explicit channels. Mirror each case's new Webshop.
    observer = api.interceptors.response.use(async response => {
      const {url,method} = response.config
      if (method !== "post") return response
      if (caseKey && url === "/admin/sales-channels") {
        const channel = response.data.sales_channel.id
        await admin("api-keys/"+caseKey.id+"/sales-channels", {add:[channel]})
        await admin("stores/"+storeId, {default_sales_channel_id:channel})
      }
      if (url === "/admin/regions") caseRegions.push(response.data.region.id)
      if (url === "/admin/products") {
        for (const v of response.data.product.variants ?? [])
          if (v.sku === "special-shirt") caseSkus.push([response.data.product.id,v.id])
      }
      return response
    })
  }

  // The upstream tshirt, published into the channel: two variants at 1500 usd, which is the price
  // the pinned cart totals are written against.
  async function createProduct(into) {
    const {product: row} = await admin("products", {
      ...tshirt,
      shipping_profile_id: shippingProfile.id,
      sales_channels: [{id: salesChannel.id}],
    })
    assert.ok(row?.variants?.[0]?.id, "native refused the upstream product body")
    Object.assign(into, row)
    return into
  }

  // A promotion the cases read through the outer record, kept live the way upstream's beforeAll
  // leaves `promotion` bound.
  async function seedPromotion(into, body) {
    const {promotion: row} = await admin("promotions", body)
    assert.ok(row?.id, "native refused the upstream promotion seed")
    created.push(["promotions", row.id])
    return Object.assign(into, row)
  }

  // The store route needs a shipping option for the cart completion cases, built the same way the
  // parity fixture walks stock locations, fulfillment sets and service zones.
  async function shipping() {
    if (shippingOption.id) return shippingOption
    const location = take("stock-locations",
      (await admin("stock-locations", {name: "Promotion warehouse " + run, address: {country_code:"us",address_1:"1 Market St"}})).stock_location)
    const path = "stock-locations/" + location.id
    await admin(path + "/sales-channels", {add: [salesChannel.id]})
    await admin(path + "/fulfillment-providers", {add: ["manual_manual"]})
    const {stock_location} = await admin(path + "/fulfillment-sets?fields=id,*fulfillment_sets",
      {name: "Promotion fulfillment " + run, type: "shipping"})
    const set = stock_location.fulfillment_sets[0]
    const {fulfillment_set} = await admin("fulfillment-sets/" + set.id + "/service-zones",
      {name: "Promotion delivery " + run, geo_zones: [{type: "country", country_code: "us"}]})
    const {shipping_option} = await admin("shipping-options", {
      name: "Promotion shipping " + run, service_zone_id: fulfillment_set.service_zones[0].id,
      shipping_profile_id: shippingProfile.id, provider_id: "manual_manual", price_type: "flat",
      type: {label: "Promotion shipping", description: "Promotion shipping prices", code: "promo-" + run},
      prices: [
        {currency_code: "usd", amount: 1000},
        {currency_code: "usd", amount: 0, rules: [{attribute: "item_total", operator: "gt", value: 5000}]},
      ],
      rules: [],
    })
    Object.assign(shippingOption, take("shipping-options", shipping_option))
    return shippingOption
  }

  async function createCart(extra = {}, headers = null) {
    const {cart} = (await api.post("/store/carts", {
      currency_code: "usd",
      region_id: region.id,
      sales_channel_id: salesChannel.id,
      items: [{variant_id: product.variants[0].id, quantity: 1}],
      ...extra,
    }, headers ?? storeHeaders)).data
    assert.ok(cart?.id, "native refused the upstream cart body")
    return cart
  }

  // cart is a describe-level binding upstream re-seeds in beforeEach, so the cases keep reading the
  // same object: the new row is assigned into the live record instead of replacing it.
  async function seedCart(into, extra = {}, headers = null) {
    return Object.assign(into, await createCart(extra, headers))
  }

  // A host's own seed row, retired before it is rebuilt so a case never reads a mutated leftover.
  const drop = async (route, id) => {
    if (!id) return
    await api.delete("/admin/" + route + "/" + id,
      {...adminHeaders, validateStatus: (s) => s < 300 || s === 404 || s === 409}).catch(() => {})
  }

  // cart.spec.ts lines 185-210: the active coupon the outer cart body carries in promo_codes. Hosts
  // that need it retired between cases rebuild the same row, so one id is never left mutated.
  async function applyCoupon(into) {
    await drop("promotions", into.id)
    return seedPromotion(into, {
      code: "PROMOTION_APPLIED",
      type: "standard",
      status: "active",
      application_method: {
        type: "fixed",
        target_type: "items",
        allocation: "each",
        value: 100,
        max_quantity: 1,
        currency_code: "usd",
        target_rules: [{attribute: "items.product_id", operator: "in", values: [product.id]}],
      },
    })
  }

  async function after() {
    api.interceptors.response.eject(observer)
    if (restoreChannel) await restoreChannel()
    for (const [path, id] of created.reverse())
      await api.delete("/admin/" + path + "/" + id,
        {...adminHeaders, validateStatus: (s) => s < 300 || s === 404 || s === 409}).catch(() => {})
  }

  teardown(after)
  return {
    api, adminHeaders, region, salesChannel, shippingProfile, shippingOption, product, customer,
    cart, storeHeaders, storeHeadersWithCustomer, medusaTshirtProduct: tshirt,
    records, before, after, admin, take, listed, janitor, drop, createCart, seedCart, createProduct,
    seedPromotion, applyCoupon, shipping, appContainer, Modules, promotionModuleService, cartModuleService,
    updateCartPromotionsWorkflow,
    // Read after before() mints the key, so a host can hand the bundle straight to cases().
    get publishableKey() {
      return publishableRef.id
    },
    generatePublishableKey,
    generateStoreHeaders: (o = {}) => generateStoreHeaders({publishableKey: publishableRef.id, ...o}),
  }
}
