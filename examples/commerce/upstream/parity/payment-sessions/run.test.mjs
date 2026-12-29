import {describe,before,beforeEach} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const email = "tony@stark-industries.com"
const password = "secret_password"
const shipping = {address_1:"test address 1",address_2:"test address 2",city:"ny",
  country_code:"us",province:"ny",postal_code:"94016"}
const billing = {address_1:"test billing address 1",address_2:"test billing address 2",city:"ny",
  country_code:"us",province:"ny",postal_code:"94016"}

// Both describes in the pinned spec carry a case with this title, and only the admin one opens a
// collection on a seeded order, so the runner keys its setup off the case that reads order.id.
const ADMIN_ORDER = "should create a payment session via the admin endpoint"

for (const {api,name,adminHeaders} of directories()) {
  const market = name === "market"
  const admin = async (path,body) => (await api.post("/admin/"+path,body,adminHeaders)).data
  const storeHeaders = {headers:{}}
  const storeHeadersWithCustomer = {headers:{}}
  const region = {}
  const salesChannel = {}
  const product = {}
  const order = {}

  // The original beforeAll turns the container's default channel into a storefront key and
  // registers one customer. Market names the storefront principal in the bearer credential and
  // sells through the channel the harness seeds, so its key is the host subject itself.
  async function prepare() {
    Object.assign(salesChannel, market ? {id:"retail"}
      : (await admin("sales-channels",{name:"Web",description:"Web"})).sales_channel)
    if (market) {
      storeHeaders.headers.Authorization = "Bearer alice"
    } else {
      const key = (await admin("api-keys",{title:"Payment sessions",type:"publishable"})).api_key
      await admin("api-keys/"+key.id+"/sales-channels",{add:[salesChannel.id],remove:[]})
      storeHeaders.headers["x-publishable-api-key"] = key.token
    }

    Object.assign(region, (await admin("regions", market
      ? {name:"United States",currency_code:"usd"}
      : {name:"United States",currency_code:"usd",countries:["us"],
        payment_providers:["pp_system_default"]})).region)
    // Market enables a provider on an existing region rather than in its create body.
    if (market) await admin("regions/"+region.id,{payment_providers:["pp_system_default"]})

    const shippingProfile = market ? null
      : (await admin("shipping-profiles",{name:"Test",type:"default"})).shipping_profile
    Object.assign(product, (await admin("products",{
      title:"test", status:"published", sales_channels:[{id:salesChannel.id}],
      ...(!market ? {shipping_profile_id:shippingProfile.id} : {}),
      options:[{title:"Size",values:["S"]}],
      variants:[{title:"Test variant",sku:"payment-sessions-shirt",options:{Size:"S"},
        manage_inventory:false,prices:[{currency_code:"usd",amount:150}]}],
    })).product)

    // The original signs the second store group in as the customer createAuthenticatedCustomer
    // registers. Market has no customer password route in this harness, so the signed-in shopper is
    // a host subject holding the same customer record the storefront create writes.
    if (market) {
      const shopper = {headers:{...storeHeaders.headers,Authorization:"Bearer bob"}}
      // Every candidate suite shares one Market tenant, so the record may already belong to the
      // subject. The read back is the state the original create left behind either way.
      await api.post("/store/customers",{email},
        {...shopper,validateStatus:status=>status===200||status===409})
      assert.ok((await api.get("/store/customers/me",shopper)).data.customer?.id,
        name+" has no customer for "+email)
      Object.assign(storeHeadersWithCustomer.headers,shopper.headers)
    } else {
      const signup = await api.post("/auth/customer/emailpass/register",{email,password})
      const registered = (await api.post("/store/customers",
        {email,first_name:"tony",last_name:"stark",metadata:{}},
        {headers:{...storeHeaders.headers,authorization:"Bearer "+signup.data.token}})).data.customer
      assert.ok(registered?.id,name+" registered no customer for "+email)
      const signin = await api.post("/auth/customer/emailpass",{email,password})
      Object.assign(storeHeadersWithCustomer.headers,
        storeHeaders.headers,{authorization:"Bearer "+signin.data.token})
    }

  }

  // The admin group seeds its order with createOrderSeeder, which walks a guest cart to a
  // completed order through the storefront routes. Medusa refuses to complete a cart that has no
  // payment session, so that leg collects first and the case opens a second collection on the
  // order. Market keeps one collection per order at one cart version, and the case under test asks
  // the admin route to open its own, so that checkout prices the cart and stops short of paying.
  async function place() {
    if (!market) {
      const {draft_order} = await admin("draft-orders",{
        email,region_id:region.id,sales_channel_id:salesChannel.id,
        shipping_address:shipping,billing_address:billing,
        items:[{variant_id:product.variants[0].id,quantity:1,unit_price:150}],
      })
      return (await admin("draft-orders/"+draft_order.id+"/convert-to-order",{})).order
    }
    const cart = (await api.post("/store/carts",{
      region_id:region.id, sales_channel_id:salesChannel.id,
      items:[{variant_id:product.variants[0].id,quantity:1}],
    },storeHeaders)).data.cart
    const quoted = (await api.post("/store/carts/"+cart.id+"/quote",
      {email,address:"1 Main St",country:"us",coupon:""},storeHeaders)).data.cart
    const headers = {headers:{...storeHeaders.headers,"If-Match":'"'+quoted.version+'"',
      "Idempotency-Key":randomUUID(),Prefer:"return=representation"}}
    const placed = (await api.post("/store/carts/"+cart.id+"/complete",{},headers)).data.order
    assert.ok(placed?.id,name+" completed no order for the seeded cart")
    return placed
  }

  describe(name+" payment sessions", () => {
    before(prepare)
    beforeEach(async t => {
      if (t.name === ADMIN_ORDER) Object.assign(order,await place())
    })
    cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,region,salesChannel,product,order})
  })
}
