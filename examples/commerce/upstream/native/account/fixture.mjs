// Shared native fixtures for the account suites. Setup only: the pinned bodies stay untouched.
// Every call goes through the same Admin and Store HTTP routes the paired reference run uses for
// the "market" directory, so these helpers stay valid wherever native runs.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"

export const address = {first_name:"Tony",last_name:"Stark",address_1:"1 Main Street",
  city:"Brooklyn",province:"NY",postal_code:"11201",country_code:"us"}

export function native() {
  const [{api, adminHeaders}] = directories()
  return {api, adminHeaders, admin:async (path, body) =>
    (await api.post("/admin/" + path, body, adminHeaders)).data}
}

export const bearer = token => ({headers:{Authorization:"Bearer " + token}})

// Native identities are host subjects, so a shopper exists once the demo seed runs and
// registration is idempotent per subject. Read first so repeated suites keep exact counts.
export async function shopper(api, email, token) {
  const found = await api.get("/store/customers/me", {headers:{...bearer(token).headers},
    validateStatus:status => status === 200 || status === 404})
  if (found.status === 200) return found.data.customer
  await api.post("/store/customers", {email, first_name:"Tony", last_name:"Stark"},
    {headers:{...bearer(token).headers}, validateStatus:status => status === 200 || status === 409})
  return (await api.get("/store/customers/me", bearer(token))).data.customer
}

// One published variant with a stocked level and a flat US option, mirroring the confirmed
// Store orders fixture so quotes price the same way on both lanes.
export async function seedCatalog({api, admin, tag}) {
  const {stock_location:location} = await admin("stock-locations", {name:"Account depot " + tag, address:{address_1:"1 Main St",country_code:"US"}})
  await admin("stock-locations/" + location.id + "/fulfillment-providers", {add:["manual_manual"]})
  const {shipping_profile:profile} = await admin("shipping-profiles",
    {name:"Account " + tag, type:"default"})
  const {stock_location:updated} = await admin("stock-locations/" + location.id +
    "/fulfillment-sets?fields=id,*fulfillment_sets", {name:"Account " + tag, type:"shipping"})
  const zoneId = "account-" + tag
  await admin("fulfillment-sets/" + updated.fulfillment_sets[0].id + "/service-zones",
    {id:zoneId, name:"Account coverage " + tag, country:"us"})
  const {shipping_option:shippingOption} = await admin("shipping-options", {
    name:"Account shipping " + tag, service_zone_id:zoneId, shipping_profile_id:profile.id,
    provider_id:"manual_manual", price_type:"flat",
    type:{label:"Ground", description:"Ground shipping", code:"account-" + tag.slice(0, 8)},
    prices:[{currency_code:"usd", amount:300}],
  })
  const {inventory_item:inventory} = await admin("inventory-items", {sku:"account-" + tag})
  await admin("inventory-items/" + inventory.id + "/location-levels",
    {location_id:location.id, stocked_quantity:5})
  const {product} = await admin("products", {
    title:"Account fixture " + tag, status:"published", shipping_profile_id:profile.id,
    options:[{title:"Size", values:["S"]}],
    variants:[{title:"Small", sku:"account-" + tag, options:{Size:"S"},
      prices:[{currency_code:"usd", amount:1000}],
      inventory_items:[{inventory_item_id:inventory.id, required_quantity:1}]}],
  })
  assert.ok(product.variants?.[0]?.id, "native fixture variant missing")
  return {region:"reg_us", salesChannel:"retail", location, profile, shippingOption, product,
    variant:product.variants[0]}
}

// Native prices a quote and completes the cart under that version, so the upstream request bodies
// stay unchanged and only the fulfillment and completion legs differ from the reference server.
export async function seedOrder({api, admin, adminHeaders, catalog, email, token, quantity = 1, attach = true}) {
  const headers = bearer(token)
  const {data:{cart}} = await api.post("/store/carts", {
    region_id:catalog.region, email, items:[{variant_id:catalog.variant.id, quantity}],
    shipping_address:address, billing_address:address,
  }, headers)
  assert.ok(cart?.id, "native refused the storefront cart body")
  const cartPath = "/store/carts/" + cart.id
  if (attach) await api.post(cartPath + "/customer", {}, headers)
  const {data:{cart:quoted}} = await api.post(cartPath + "/quote", {email, country:"us",
    province:"ny", address:address.address_1, coupon:"", option_id:catalog.shippingOption.id}, headers)
  assert.ok(quoted.quote, "native returned no quote for the seeded cart")
  const completeHeaders = {headers:{...headers.headers, "Idempotency-Key":randomUUID(),
    "If-Match":'"' + quoted.version + '"', Prefer:"return=representation"}}
  const {data:{payment_collection:payment}} = await api.post("/store/payment-collections",
    {cart_id:cart.id}, headers)
  await api.post("/store/payment-collections/" + payment.id + "/payment-sessions",
    {provider_id:"pp_system_default"}, headers)
  const placed = (await api.post(cartPath + "/complete", {}, completeHeaders)).data.order
  assert.ok(placed?.id, "native completed no order for the seeded cart")
  const read = (await api.get("/admin/orders/" + placed.id, adminHeaders)).data.order
  assert.ok(read?.id, "native lost the order it completed")
  assert.ok(read.items?.[0]?.id, "native order omitted its line item ID")
  return {order:read, cart:quoted}
}

export async function placeGuestOrder(setup, email) {
  const catalog = await seedCatalog({...setup, tag:randomUUID()})
  const {order} = await seedOrder({...setup, catalog, email, token:"alice", attach:false})
  return {catalog, order}
}

// Read the guest's test delivery, never the stored order digest or a response field.
export function getTransferToken(orderId) {
  const token = execFileSync("psql", ["-XqAt", "-U", "transfer_fixture",
    "-v", "ON_ERROR_STOP=1", "-v", "order=" + orderId], {
    encoding: "utf8", env: {...process.env, PGPASSWORD: process.env.TRANSFER_FIXTURE_PASSWORD},
    input: "SELECT token FROM public.transfer_test_mail WHERE order_id=:'order';"
  }).trim()
  assert.ok(/^[0-9a-f]{64}$/.test(token), "expected one guest approval delivery")
  return token
}
