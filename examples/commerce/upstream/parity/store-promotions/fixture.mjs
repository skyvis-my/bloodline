import {after, afterEach, before, describe} from "node:test"
import {randomUUID} from "node:crypto"

const shippingAddressData = {
  address_1: "test address 1",
  address_2: "test address 2",
  city: "SF",
  country_code: "US",
  province: "CA",
  postal_code: "94016",
}

const promotionCodes = new Set([
  "PROMOTION_APPLIED", "HALF_OFF", "TEST_PROMO", "ENDING_PROMO", "PROMOTION_TEST",
  "PROMOTION_TAX_INCLUSIVE_50", "PROMOTION_TAX_INCLUSIVE_100",
  "PROMOTION_TAX_EXCLUSIVE", "PROMOTION_TAX_INCLUSIVE", "SAME_PRODUCT_PROMOTION",
  "PERCENTAGE_PROMOTION", "ONCE_PROMO_FIXED", "ONCE_PROMO_DISTRIBUTE",
  "ONCE_PROMO_PERCENTAGE", "CUSTOMER_ONLY",
])

export function register({api, name, adminHeaders}, cases, ranges) {
  const market = name === "market"
  if (process.env.COMMERCE_SUBJECT === "native" && !market) return
  const run = randomUUID().slice(0, 8)
  const guestHeaders = {headers: market ? {Authorization: "Bearer bob"} : {}}
  const storeHeaders = {headers: market ? {Authorization: "Bearer alice"} : {}}
  const storeHeadersWithCustomer = {headers: {}}
  const region = {}, noAutomaticRegion = {}, salesChannel = {}, product = {}, shippingProfile = {}
  const shippingOption = {}, customer = {}
  const created = []
  let restoreChannel
  let percentagePromotion
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data
  const take = (path, row) => {
    created.push([path, row.id])
    return row
  }

  async function clearPromotions() {
    const {data} = await api.get("/admin/promotions",
      {...adminHeaders, params: {code: Array.from(promotionCodes), limit: 100}})
    for (const row of data.promotions ?? []) {
      if (promotionCodes.has(row.code)) await api.delete("/admin/promotions/" + row.id, adminHeaders)
    }
  }

  async function createAuthenticatedCustomer(api, headers, info) {
    if (market) {
      const jwt = info.email.startsWith("pepper") ? "bob" : "alice"
      const options = {headers: {...headers.headers, Authorization: "Bearer " + jwt}}
      const existing = await api.get("/store/customers/me", {
        ...options, validateStatus: status => status === 200 || status === 404,
      })
      const data = existing.status === 200 ? existing.data
        : (await api.post("/store/customers", info, options)).data
      return {customer: data.customer, jwt}
    }
    const credentials = {email: info.email, password: randomUUID()}
    const auth = "/auth/customer/emailpass"
    const signup = await api.post(auth + "/register", credentials)
    const {data} = await api.post("/store/customers", info, {
      headers: {...headers.headers, Authorization: "Bearer " + signup.data.token},
    })
    const signin = await api.post(auth, credentials)
    return {customer: data.customer, jwt: signin.data.token}
  }

  async function createCart(headers = storeHeaders, extra = {}) {
    const {data} = await api.post("/store/carts", {
      currency_code: "usd", sales_channel_id: salesChannel.id, region_id: region.id,
      shipping_address: shippingAddressData,
      items: [{variant_id: product.variants[0].id, quantity: 1}],
      ...extra,
    }, headers)
    // The native client explicitly links an authenticated customer's
    // cart, while Medusa resolves the customer during cart creation.
    if (market && headers !== storeHeaders && headers !== guestHeaders) {
      return (await api.post("/store/carts/" + data.cart.id + "/customer", {}, headers)).data.cart
    }
    return data.cart
  }

  async function shipping() {
    if (shippingOption.id) return
    const location = take("stock-locations", (await admin("stock-locations", {name: "Promo warehouse " + run, address:{country_code:"us",address_1:"1 Market St"}})).stock_location)
    const path = "stock-locations/" + location.id
    await admin(path + "/sales-channels", {add: [salesChannel.id]})
    await admin(path + "/fulfillment-providers", {add: ["manual_manual"]})
    const {stock_location} = await admin(path + "/fulfillment-sets?fields=id,*fulfillment_sets",
      {name: "Promo fulfillment " + run, type: "shipping"})
    const set = stock_location.fulfillment_sets[0]
    const {fulfillment_set} = await admin("fulfillment-sets/" + set.id + "/service-zones", {
      name: "Promo delivery " + run, geo_zones: [{type: "country", country_code: "us"}],
    })
    const {shipping_option} = await admin("shipping-options", {
      name: "Promo shipping " + run, service_zone_id: fulfillment_set.service_zones[0].id,
      shipping_profile_id: shippingProfile.id, provider_id: "manual_manual", price_type: "flat",
      type: {label: "Promo shipping", description: "Promotion shipping prices", code: "promo-" + run},
      prices: [
        {currency_code: "usd", amount: 1000},
        {currency_code: "usd", amount: 0, rules: [{attribute: "item_total", operator: "gt", value: 5000}]},
      ],
      rules: [],
    })
    Object.assign(shippingOption, take("shipping-options", shipping_option))
  }

  async function createCartWithShippingMethod(quantity, promoCodes = [percentagePromotion.code]) {
    const cart = await createCart(storeHeaders, {
      email: "checkout-" + run + "@example.test", promo_codes: promoCodes,
      items: [{variant_id: product.variants[0].id, quantity}],
    })
    if (market) {
      await api.post("/store/carts/" + cart.id + "/quote", {
        email: cart.email, country: "us", province: "ca", address: shippingAddressData.address_1,
        coupons: promoCodes, option_id: shippingOption.id,
      }, storeHeaders)
    }
    return (await api.post("/store/carts/" + cart.id + "/shipping-methods",
      {option_id: shippingOption.id}, storeHeaders)).data.cart
  }

  async function prepare(index) {
    const [, line] = ranges[index]
    await clearPromotions()
    const {promotion} = await admin("promotions", {
      code: "PROMOTION_APPLIED", status: "active", type: "standard",
      application_method: {type: "fixed", target_type: "items", allocation: "each",
        value: 100, max_quantity: 1, currency_code: "usd",
        target_rules: [{attribute: "items.product_id", operator: "in", values: [product.id]}]},
    })
    if (line >= 1679 && line <= 1748) {
      await shipping()
      percentagePromotion = (await admin("promotions", {
        code: "HALF_OFF", status: "active", type: "standard",
        application_method: {type: "percentage", target_type: "items", allocation: "across",
          value: 50, currency_code: "usd",
          target_rules: [{attribute: "items.product_id", operator: "in", values: [product.id]}]},
      })).promotion
    }
    if (line === 3333 || line === 3547) await shipping()
    if (line === 7863 && !noAutomaticRegion.id) {
      Object.assign(noAutomaticRegion, take("regions", (await admin("regions", {
        name: "No automatic tax " + run, currency_code: "eur", automatic_taxes: false,
      })).region))
    }
    let customerPromotion
    if ([8724, 8745, 8771].includes(line)) {
      customerPromotion = (await admin("promotions", {
        code: "CUSTOMER_ONLY", status: "active", type: "standard",
        rules: [{attribute: "customer.id", operator: "in", values: [customer.id]}],
        application_method: {type: "fixed", target_type: "items", allocation: "each",
          value: 100, max_quantity: 1, currency_code: "usd"},
      })).promotion
    }
    const cart = [1478, 5665, 5745, 6934, 6952].includes(line)
      ? await createCart(storeHeaders, {promo_codes: [promotion.code]})
      : undefined
    return {cart, promotion, percentagePromotion, customerPromotion,
      storeHeaders: line === 8771 ? guestHeaders : storeHeaders}
  }

  describe(name + " Store cart promotions", () => {
    // Upstream rolls the catalog back between cases. Release only the
    // repeated SKU created by this fixture, using the public Admin API.
    const repeated = []
    let observer
    afterEach(async () => {
      while (repeated.length) {
        const [productId, variantId] = repeated.pop()
        await admin("products/" + productId + "/variants/" + variantId, {sku:"retired-" + randomUUID()})
      }
    })
    before(async () => {
      observer = api.interceptors.response.use(response => {
        if (response.config.method === "post" && response.config.url === "/admin/products") {
          const row = response.data.product
          for (const variant of row?.variants ?? []) {
            if (variant.sku === "special-shirt") repeated.push([row.id, variant.id])
          }
        }
        return response
      })
      Object.assign(shippingProfile, take("shipping-profiles", (await admin("shipping-profiles",
        {name: "Store promotions " + run, type: "default"})).shipping_profile))
      const result = await admin("sales-channels", {name: "Promotion sales " + run})
      Object.assign(salesChannel, take("sales-channels", result.sales_channel ?? result.channel))
      const {api_key} = await admin("api-keys", {title: "Store promotions " + run, type: "publishable"})
      take("api-keys", api_key)
      await admin("api-keys/" + api_key.id + "/sales-channels", {add: [salesChannel.id]})
      storeHeaders.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token
      guestHeaders.headers["x-publishable-api-key"] = storeHeaders.headers["x-publishable-api-key"]

      const authenticated = await createAuthenticatedCustomer(api, storeHeaders, {
        email: "tony-" + run + "@example.test", first_name: "Tony", last_name: "Stark",
      })
      Object.assign(customer, authenticated.customer)
      Object.assign(storeHeadersWithCustomer.headers, storeHeaders.headers,
        {Authorization: "Bearer " + authenticated.jwt})

      if (market) {
        take("tax-rates", (await admin("tax-rates", {id:"promo-tax-" + run, country:"us",
          name:"US default", code:"USDEFAULT", rate:500, is_default:true})).taxrate)
        const [store] = (await api.get("/admin/stores", adminHeaders)).data.stores
        await admin("stores/" + store.id, {default_sales_channel_id: salesChannel.id})
        restoreChannel = () => admin("stores/" + store.id, {default_sales_channel_id: store.default_sales_channel_id})
        Object.assign(region, (await api.get("/store/regions/reg_us", storeHeadersWithCustomer)).data.region)
      } else {
        Object.assign(region, take("regions", (await admin("regions", {
          name: "Promo US " + run, currency_code: "usd", countries: ["us"],
          payment_providers: ["pp_system_default"],
        })).region))
        const {tax_region} = await admin("tax-regions", {
          country_code: "us", provider_id: "tp_system",
          default_tax_rate: {name: "US default", rate: 5, code: "USDEFAULT"},
        })
        take("tax-regions", tax_region)
      }
      const preferences = (await api.get("/admin/price-preferences", adminHeaders)).data.price_preferences
      if (!(preferences ?? []).some(row => row.attribute === "currency_code" && row.value === "usd")) {
        const {price_preference} = await admin("price-preferences",
          {attribute: "currency_code", value: "usd", is_tax_inclusive: true})
        take("price-preferences", price_preference)
      }
      Object.assign(product, take("products", (await admin("products", {
        title: "Medusa T-Shirt", handle: "promo-shirt-" + run, status: "published",
        shipping_profile_id: shippingProfile.id, sales_channels: [{id: salesChannel.id}],
        options: [{title: "Size", values: ["S"]}],
        variants: [{title: "S", sku: "PROMO-SHIRT-" + run, manage_inventory: false,
          options: {Size: "S"}, prices: [{currency_code: "usd", amount: 1500}]}],
      })).product))
    })
    after(async () => {
      api.interceptors.response.eject(observer)
      await clearPromotions()
      if (restoreChannel) await restoreChannel()
      for (const [path, id] of created.reverse()) {
        await api.delete("/admin/" + path + "/" + id, {
          ...adminHeaders, validateStatus: status => status < 300 || status === 404 || status === 409,
        })
      }
    })
    cases({api, adminHeaders, storeHeaders, storeHeadersWithCustomer, region, noAutomaticRegion,
      salesChannel, shippingProfile, shippingAddressData, product, customer, shippingOption,
      createAuthenticatedCustomer, createCart, createCartWithShippingMethod, prepare})
  })
}
