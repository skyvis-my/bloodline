import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after,before,beforeEach,describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {name,api,adminHeaders} of directories()) {
  const market = name === "market"
  if (process.env.COMMERCE_SUBJECT === "native" && !market) continue
  const label = "Cart contract " + randomUUID().slice(0, 8)
  const region = {}, otherRegion = {}, noAutomaticRegion = {}
  const salesChannel = {}, shippingProfile = {}, product = {}, customer = {}, cart = {}
  const storeHeaders = {headers: market ? {Authorization:"Bearer bob"} : {}}
  const storeHeadersWithCustomer = {headers: market ? {Authorization:"Bearer alice"} : {}}
  const shippingAddressData = {country_code:"us",address_1:"1 Main St",city:"New York",postal_code:"10001"}
  const records = []
  async function create(resource, key, data) {
    const response = await api.post("/admin/"+resource, data, adminHeaders)
    const record = response.data[key]
    assert.ok(record?.id, "Missing " + key + " in response")
    records.push([resource,record.id])
    return record
  }
  async function countryRegion(country, currency_code) {
    const {data:{regions}} = await api.get("/admin/regions?limit=100"+(market ? "" : "&fields=*countries"), adminHeaders)
    return regions.find(row => row.currency_code === currency_code &&
      row.countries?.length === 1 && row.countries[0].iso_2 === country) ??
      await create("regions", "region", {name:label+" "+country, currency_code, countries:[country]})
  }

  describe(name+" Store cart creation and updates",()=>{
    before(async()=>{
      Object.assign(region, await countryRegion("us", "usd"))
      Object.assign(otherRegion, await countryRegion("dk", "dkk"))
      Object.assign(noAutomaticRegion, await create("regions", "region",
        {name:label+" no automatic taxes",currency_code:"eur",automatic_taxes:false}))
      Object.assign(shippingProfile, await create("shipping-profiles", "shipping_profile", {name:label,type:"default"}))
      Object.assign(salesChannel, await create("sales-channels", "sales_channel", {name:label}))
      const key = await create("api-keys", "api_key", {title:label,type:"publishable"})
      await api.post("/admin/api-keys/"+key.id+"/sales-channels", {add:[salesChannel.id]}, adminHeaders)
      storeHeaders.headers["x-publishable-api-key"] = market ? key.id : key.token
      storeHeadersWithCustomer.headers["x-publishable-api-key"] = storeHeaders.headers["x-publishable-api-key"]

      if (market) {
        Object.assign(customer,(await api.get("/store/customers/me",storeHeadersWithCustomer)).data.customer)
      } else {
        const credentials = {email:randomUUID()+"@example.test",password:randomUUID()}
        const registered = (await api.post("/auth/customer/emailpass/register",credentials)).data
        Object.assign(customer,(await api.post("/store/customers",{email:credentials.email},
          {headers:{...storeHeaders.headers,Authorization:"Bearer "+registered.token}})).data.customer)
        const signedIn = (await api.post("/auth/customer/emailpass",credentials)).data
        storeHeadersWithCustomer.headers.Authorization = "Bearer " + signedIn.token
      }

      Object.assign(product, await create("products","product",{
        title:label,status:"published",shipping_profile_id:shippingProfile.id,
        sales_channels:[{id:salesChannel.id}],
        options:[{title:"Size",values:["S"]}],
        variants:[{title:"S",sku:randomUUID(),options:{Size:"S"},manage_inventory:false,
          prices:[{amount:1500,currency_code:"usd"},{amount:1500,currency_code:"eur"},{amount:1300,currency_code:"dkk"}]}],
      }))
      const group = await create("customer-groups","customer_group",{name:label})
      await api.post("/admin/customer-groups/"+group.id+"/customers",{add:[market ? "alice" : customer.id]},adminHeaders)
      await create("price-lists","price_list",{
        title:label,description:label,status:"active",type:"sale",
        prices:[{amount:200,currency_code:"usd",variant_id:product.variants[0].id}],
        rules:{"customer.groups.id":[group.id]},
      })
    })

    beforeEach(async()=>{
      Object.assign(cart,(await api.post("/store/carts",{
        currency_code:"usd",sales_channel_id:salesChannel.id,region_id:region.id,
        shipping_address:shippingAddressData,items:[{variant_id:product.variants[0].id,quantity:1}],
      },storeHeaders)).data.cart)
    })

    after(async()=>{
      for (const [resource,id] of records.reverse()) {
        await api.delete("/admin/"+resource+"/"+id,adminHeaders).catch(error=>{
          if (![404,409].includes(error.response?.status)) throw error
        })
      }
    })
    cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,region,otherRegion,
      noAutomaticRegion,shippingAddressData,salesChannel,shippingProfile,product,customer,cart})
  })
}
