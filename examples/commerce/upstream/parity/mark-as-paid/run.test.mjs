import {describe} from "node:test"
import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const email="mark-as-paid@medusa.js"
const password="counter-sale-password"

// The original suite authenticates every admin request with a token for the user
// createAdminUser writes through the user and auth modules, and the case under test
// reads that id back as the author of the capture. Medusa mints the same actor over
// the staff invite flow: an invite, a password of the invitee's own choosing, the
// redemption, then a sign-in whose token carries the user id. Market names its acting
// principal in the bearer credential the harness hands it, so the fixture writes the
// staff record that credential stands for and asks the endpoint every client uses to
// learn who it is acting as.
async function actor({name,api,adminHeaders}){
  if(name==="medusa"){
    const {data:{invite}}=await api.post("/admin/invites",{email},adminHeaders)
    assert.ok(invite?.token,"Medusa shows the invite token to the granting actor")
    const {data:{token}}=await api.post("/auth/user/emailpass/register",{email,password})
    const {data:{user}}=await api.post("/admin/invites/accept?token="+invite.token,
      {first_name:"Admin",last_name:"Counter"},{headers:{authorization:"Bearer "+token}})
    const {data:{token:session}}=await api.post("/auth/user/emailpass",{email,password})
    return {adminUser:user,adminHeaders:{headers:{authorization:"Bearer "+session}}}
  }
  await api.post("/admin/users",{id:"admin",email,first_name:"Admin",last_name:"Counter",
    role:"admin"},{...adminHeaders,validateStatus:(status)=>status===200||status===409})
  return {adminUser:(await api.get("/admin/users/me",adminHeaders)).data.user,adminHeaders}
}

for(const store of directories()){
  const {name,api}=store
  const market=name==="market"
  const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
  const {adminUser,adminHeaders}=await actor(store)
  const storeHeaders=market?{headers:{authorization:"Bearer alice"}}
    :{headers:{"x-publishable-api-key":fixture.key}}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const salesChannel=market?"retail":fixture.retail
  // The settlement needs a quoted order, so the region must cover the destination country. Natively
  // "us" belongs to the seeded reg_us, which also ships linked to pp_system_default
  // (native/sql/63_regions.sql:1-13), and a fresh Admin region cannot claim it
  // (native/settings/region-admin.test.mjs:26-28). That row is the standing equivalent of the
  // original suite's seeder region.
  const region=market
    ?(await api.get("/admin/regions/reg_us",adminHeaders)).data.region
    :(await api.get("/admin/regions/"+fixture.region,adminHeaders)).data.region
  await admin("regions/"+region.id,{payment_providers:["pp_system_default"]})
  // POST /admin/products natively is shop.publish, which owns four members and refuses every other
  // (native/sql/11_publish.sql:13-24). It mints the variant as variant_<id> and the product document
  // carries no variants array (native/sql/11_publish.sql:32-46), so the handle is derived, not read
  // back. unit_price keeps the pinned variant price of 150.
  const sku="mark-as-paid-shirt"
  const {product}=await admin("products",market
    ?{id:sku,title:"Counter shirt",unit_price:150,stock:100}
    :{title:"Counter shirt",status:"published",sales_channels:[{id:salesChannel}],
      shipping_profile_id:fixture.profile,
      options:[{title:"Size",values:["S"]}],
      variants:[{title:"S",sku,options:{Size:"S"},manage_inventory:false,
        prices:[{currency_code:"usd",amount:150}]}]})
  const variantId=market?"variant_"+sku:product.variants[0].id

  // The original beforeAll turns one seeder into one order that every case shares.
  // A case opens its own collection, and Market allows one manual collection per
  // order, so the fixture places a fresh order for each collection on both servers.
  // Each case still starts exactly where the original did: an unpaid order with a
  // collection that has never been captured.
  async function place(){
    // Natively the sales channel arrives with the publishable key, not the body: shop.cart_create
    // reads it from the key's channel set and refuses the member when the caller carries no key
    // (native/sql/20_cart.sql:179,204-213), and this lane authenticates as the "alice" subject.
    const {data:{cart}}=await api.post("/store/carts",{region_id:region.id,
      ...(!market?{sales_channel_id:salesChannel}:{}),email:"counter@example.test",
      items:[{variant_id:variantId,quantity:1}],
      ...(!market?{shipping_address:{first_name:"Alex",last_name:"Lee",address_1:"1 Main St",
        city:"Boston",province:"MA",postal_code:"02108",country_code:"us"}}:{})},storeHeaders)
    const path="/store/carts/"+cart.id
    if(market){
      const {data:{cart:quoted}}=await api.post(path+"/quote",
        {email:"counter@example.test",address:"1 Main St",country:"us",coupon:""},storeHeaders)
      return (await api.post(path+"/complete",{},{headers:{...storeHeaders.headers,
        "If-Match":'"'+quoted.version+'"',"Idempotency-Key":randomUUID(),
        Prefer:"return=representation"}})).data.order
    }
    const {data:{shipping_options}}=await api.get("/store/shipping-options?cart_id="+cart.id,storeHeaders)
    await api.post(path+"/shipping-methods",{option_id:shipping_options[0].id},storeHeaders)
    return (await api.post(path+"/complete",{},storeHeaders)).data.order
  }

  const order={}

  async function createCollection(){
    Object.assign(order,await place())
    return (
      await api.post(
        "/admin/payment-collections",
        { order_id: order.id, amount: 100 },
        adminHeaders
      )
    ).data.payment_collection
  }

  async function getCollectionPayments(collectionId) {
    const { data } = await api.get(
      `/admin/orders/${order.id}?fields=id,*payment_collections.payments`,
      adminHeaders
    )
    return data.order.payment_collections.find(
      (pc) => pc.id === collectionId
    ).payments
  }

  describe(name+" Admin mark as paid",()=>{
    cases({api,adminHeaders,order,adminUser,createCollection,getCollectionPayments})
  })
}
