import {before,describe} from "node:test"
import {readFileSync} from "node:fs"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const shippingProviderId = "manual_test-provider"
// RuleOperator.EQ as @medusajs/utils names it at the pinned commit.
const RuleOperator = {EQ: "eq"}

// setupTaxStructure files four country regions and five provinces under them, each carrying its
// own default rate, through the tax module service. The Admin route takes one region per request
// from the same body, so the fixture walks the same two lists. The pinned rate overrides hang off
// placeholder product and product type ids that no line of this order carries, so they cannot
// move these totals and stay with the module spec.
const countries = [
  {country_code:"US", provider_id:"tp_system",
    default_tax_rate:{name:"US Default Rate", rate:2, code:"US_DEF"}},
  {country_code:"DK", provider_id:"tp_system",
    default_tax_rate:{name:"Denmark Default Rate", rate:25, code:"DK_DEF"}},
  {country_code:"DE", provider_id:"tp_system",
    default_tax_rate:{code:"DE19", name:"Germany Default Rate", rate:19}},
  {country_code:"CA", provider_id:"tp_system",
    default_tax_rate:{name:"Canada Default Rate", rate:5, code:"CA_DEF"}},
]
const provinces = [
  {country_code:"US", province_code:"CA", default_tax_rate:{rate:5, name:"CA Default Rate", code:"CADEFAULT"}},
  {country_code:"US", province_code:"NY", default_tax_rate:{rate:6, name:"NY Default Rate", code:"NYDEFAULT"}},
  {country_code:"US", province_code:"FL", default_tax_rate:{rate:4, name:"FL Default Rate", code:"FLDEFAULT"}},
  {country_code:"CA", province_code:"QC", default_tax_rate:{rate:2, name:"QC Default Rate", code:"QCDEFAULT"}},
  {country_code:"CA", province_code:"BC", default_tax_rate:{rate:2, name:"BC Default Rate", code:"BCDEFAULT"}},
]

// createOrderSeeder checks out one unit of a 100-cent variant against a fresh USD region with a
// New York address and reads the order back through Admin. The seeder also registers a shipping
// option, but only the addShippingMethodToCartWorkflow call that withoutShipping:true never
// reaches reads it, so the fixture leaves that option out.
async function seed({name,api,adminHeaders,order,item,location,returnShippingOption,outboundShippingOption}) {
  const market = name==="market"
  const {key}=JSON.parse(readFileSync(process.env.FIXTURE))
  const storeHeaders={headers:market?{Authorization:"Bearer alice"}:{"x-publishable-api-key":key}}
  const admin=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const store=async(path,body)=>(await api.post("/store/"+path,body,storeHeaders)).data

  const regions={}
  for (const asked of countries) {
    // Market files a tax region without a rate at all. The rate a cart quotes is the tenant
    // store setting compiled into the app, 500 bps for the demo storefront, rather than the 6 %
    // this order's New York province carries, so no Admin request here reaches these totals.
    const {tax_region}=await admin("tax-regions",market?
      {country_code:asked.country_code,provider_id:asked.provider_id}:asked)
    regions[asked.country_code]=tax_region.id
  }
  for (const asked of provinces) {
    const {tax_region}=await admin("tax-regions",market?
      {country_code:asked.country_code,province_code:asked.province_code,
        parent_id:regions[asked.country_code]}:
      {...asked,parent_id:regions[asked.country_code]})
    regions[asked.province_code]=tax_region.id
  }

  const {region}=await admin("regions",
    {payment_providers:["pp_system_default"],name:"Test region",currency_code:"usd"})
  const {sales_channel}=await admin("sales-channels",{name:"first channel",description:"channel"})
  const {stock_location:warehouse}=await admin("stock-locations",{name:"test location"})
  // Market names an inventory item after its sku and refuses requires_shipping, which only a
  // calculated shipping option reads.
  const {inventory_item}=await admin("inventory-items",market?{sku:"test-variant"}:
    {sku:"test-variant",requires_shipping:false})
  const stocked=inventory_item.id
  await admin("inventory-items/"+stocked+"/location-levels",
    {location_id:warehouse.id,stocked_quantity:10})
  await admin("stock-locations/"+warehouse.id+"/sales-channels",{add:[sales_channel.id],remove:[]})
  const {product}=await admin("products",{title:"Test fixture",status:"published",
    sales_channels:[{id:sales_channel.id}],
    options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
    variants:[{title:"Test variant",sku:"test-variant",
      inventory_items:[{inventory_item_id:stocked,required_quantity:1}],
      prices:[{currency_code:"usd",amount:100}],options:{size:"large",color:"green"}}]})
  const email="tony@stark-industries.com"
  const items=[{quantity:1,variant_id:product.variants[0].id}]
  // The pinned cart ships to New York, the province the 6 % default rate reads. Market quotes a
  // country destination and takes the address through the quote request instead.
  const {cart}=market?await store("carts",{region_id:region.id,sales_channel_id:sales_channel.id,
    email,items}):await store("carts",{currency_code:"usd",email,region_id:region.id,
      shipping_address:{address_1:"test address 1",address_2:"test address 2",city:"ny",
        country_code:"us",province:"ny",postal_code:"94016"},
      billing_address:{address_1:"test billing address 1",address_2:"test billing address 2",
        city:"ny",country_code:"us",province:"ny",postal_code:"94016"},
      sales_channel_id:sales_channel.id,items})
  // Market prices a cart on request and keys completion on that quote.
  const {version}=market?await store("carts/"+cart.id+"/quote",
    {email,address:"test address 1",country:"us",coupon:""}):{version:undefined}
  const {payment_collection}=await store("payment-collections",{cart_id:cart.id})
  await store("payment-collections/"+payment_collection.id+"/payment-sessions",
    {provider_id:"pp_system_default"})
  const {order:placed}=await api.post("/store/carts/"+cart.id+"/complete",{},
    {headers:market?{...storeHeaders.headers,"If-Match":'"'+version+'"',
      "Idempotency-Key":randomUUID(),Prefer:"return=representation"}:storeHeaders.headers})

  const {shipping_profile}=await admin("shipping-profiles",{name:"Test",type:"default"})
  Object.assign(location,(await admin("stock-locations",{name:"Test location"})).stock_location)
  // Market files a set under a known type and refuses the pinned free-form one, and answers the
  // association route with the location the set hangs off, which the pinned fields carry too.
  const attached=await api.post("/admin/stock-locations/"+location.id+
    "/fulfillment-sets?fields=*fulfillment_sets",{name:"Test",type:market?"shipping":"test-type"},
    adminHeaders)
  Object.assign(location,attached.data.stock_location)
  const {fulfillment_set}=await admin("fulfillment-sets/"+location.fulfillment_sets[0].id+
    "/service-zones",{name:"Test",geo_zones:[{type:"country",country_code:"us"}]})
  // The pinned spec re-reads the item by sku through the list route, which Market registers and
  // does not answer, so the fixture keeps the row the create call returned there.
  const shelved=(market?{inventory_items:[inventory_item]}:
    await api.get("/admin/inventory-items?sku=test-variant",adminHeaders)).data.inventory_items[0]
  await admin("inventory-items/"+shelved.id+"/location-levels",
    {location_id:location.id,stocked_quantity:10})
  await admin("stock-locations/"+location.id+"/fulfillment-providers",{add:[shippingProviderId]})
  const returnPayload={name:"Return shipping",
    service_zone_id:fulfillment_set.service_zones[0].id,
    shipping_profile_id:shipping_profile.id,
    provider_id:shippingProviderId,
    price_type:"flat",
    type:{label:"Test type",description:"Test description",code:"test-code"},
    prices:[{currency_code:"usd",amount:15}],
    rules:[{operator:RuleOperator.EQ,attribute:"is_return",value:"true"}]}
  const outboundPayload={name:"Oubound shipping",
    service_zone_id:fulfillment_set.service_zones[0].id,
    shipping_profile_id:shipping_profile.id,
    provider_id:shippingProviderId,
    price_type:"flat",
    type:{label:"Test type",description:"Test description",code:"test-code"},
    prices:[{currency_code:"usd",amount:0}],
    rules:[{operator:RuleOperator.EQ,attribute:"is_return",value:"false"},
      {operator:RuleOperator.EQ,attribute:"enabled_in_store",value:"true"}]}
  // Market registers one flat amount per country and currency: no provider, price type, service
  // zone, option type or rule set to select a return or an outbound leg, so only the two amounts
  // the case spends carry over.
  Object.assign(returnShippingOption,(await admin("shipping-options",market?
    {id:"rma-return",name:returnPayload.name,country:"us",currency:"usd",amount:15}:returnPayload)).shipping_option)
  Object.assign(outboundShippingOption,(await admin("shipping-options",market?
    {id:"rma-outbound",name:outboundPayload.name,country:"us",currency:"usd",amount:0}:outboundPayload)).shipping_option)

  Object.assign(order,(await api.get("/admin/orders/"+placed.id,adminHeaders)).data.order)
  Object.assign(item,order.items[0])
  // The pinned snapshot at the end of beforeAll restores the database ahead of every case. This
  // spec declares one case, so nothing has to be reset between runs.
}

for (const store of directories()) {
  const order={},item={},location={},returnShippingOption={},outboundShippingOption={}
  describe(store.name+" Admin rma flows",()=>{
    before(async()=>seed({...store,order,item,location,returnShippingOption,outboundShippingOption}))
    cases({api:store.api,adminHeaders:store.adminHeaders,order,item,location,
      returnShippingOption,outboundShippingOption})
  })
}
