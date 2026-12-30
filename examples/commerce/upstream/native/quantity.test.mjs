import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after, before, beforeEach, describe} from "node:test"
import {directories} from "../currency/currency-fixture.mjs"
import {cases as saleCases} from "../pricing/sale-prices.mjs"
import {cases as taxCases} from "../pricing/tax-prices.mjs"
import {cases as groupCases} from "../pricing/group-prices.mjs"

const [{api, adminHeaders}] = directories()
const storeHeaders = {headers:{Authorization:"Bearer alice"}}
const preferences = "/admin/price-preferences"
const post = async (resource, body) => (await api.post(`/admin/${resource}`,body,adminHeaders)).data
const {region} = await post("regions",{name:"Native quantity prices",currency_code:"usd"})
const createCart = async () =>
  (await api.post("/store/carts",{region_id:region.id},storeHeaders)).data.cart

// Nested variant prices, their sale lists and Store cart amounts all use cents.
const base = {amount:4000,currency_code:"usd"}
async function publish(title, prices) {
  const {product} = await post("products",{
    title,status:"published",options:[{title:"Size",values:["S"]}],
    variants:[{title:"S",sku:randomUUID(),options:{Size:"S"},manage_inventory:false,prices}],
  })
  const id = product.variants[0]?.id
  assert.ok(id)
  return id
}

describe("native Store quantity sale prices", async () => {
  const tieredVariantId = await publish("Native quantity sale",[base])
  const {price_list} = await post("price-lists?fields=prices",{
    title:"Native quantity sale",description:"Quantity sale tiers",status:"active",type:"sale",
    prices:[{...base,variant_id:tieredVariantId,amount:3799,min_quantity:3,max_quantity:4},
            {...base,variant_id:tieredVariantId,amount:3599,min_quantity:5}],
  })
  assert.deepEqual(price_list.prices.map(p=>p.amount),[3799,3599])
  const tieredCart = {}
  beforeEach(async () => Object.assign(tieredCart,await createCart()))
  saleCases({api,storeHeaders,tieredCart,tieredVariantId})
})

describe("native Store quantity tax inclusivity", async () => {
  const tieredVariantId = await publish("Native quantity tax",[
    {...base,min_quantity:1,max_quantity:2},
    {...base,amount:3000,min_quantity:3,rules:{region_id:region.id}},
  ])
  const tieredCart = {}
  let previousCurrencyPreference
  let currencyPreference

  before(async () => {
    const {data:{price_preferences}} = await api.get(`${preferences}?attribute=currency_code&value=usd`,adminHeaders)
    previousCurrencyPreference = price_preferences[0]
    if (previousCurrencyPreference) {
      await api.post(`${preferences}/${previousCurrencyPreference.id}`,{is_tax_inclusive:true},adminHeaders)
    } else {
      currencyPreference = (await api.post(preferences,
        {attribute:"currency_code",value:"usd",is_tax_inclusive:true},adminHeaders)).data.price_preference
    }
    const {data} = await api.get(preferences+"?attribute=region_id&value="+region.id,adminHeaders)
    assert.equal(data.price_preferences.find(p=>p.value===region.id)?.is_tax_inclusive,false)
  })

  after(async () => {
    if (currencyPreference) await api.delete(`${preferences}/${currencyPreference.id}`,adminHeaders)
    if (previousCurrencyPreference) await api.post(`${preferences}/${previousCurrencyPreference.id}`,
      {is_tax_inclusive:previousCurrencyPreference.is_tax_inclusive},adminHeaders)
  })

  beforeEach(async () => Object.assign(tieredCart,await createCart()))
  taxCases({api,storeHeaders,tieredCart,tieredVariantId})
})

describe("native Store customer group sale", () => {
  const cart = {}
  const product = {variants:[]}
  before(async () => {
    const {region:memberRegion} = await post("regions",{
      name:"Member region",currency_code:"usd",is_tax_inclusive:true,
    })
    const {customer_group:group} = await post("customer-groups",{name:"Member pricing",members:["alice"]})
    const variant_id = await publish("Member shirt",[{...base,amount:1500}])
    product.variants.push({id:variant_id})
    for (const amount of [350,200]) {
      await post("price-lists",{title:"Member sale "+amount,type:"sale",status:"active",
        prices:[{variant_id,amount,currency_code:"usd"}],
        ...(amount===200 ? {rules:{"customer.groups.id":[group.id]}} : {})})
    }
    const {data} = await api.post("/store/carts",{
      region_id:memberRegion.id,items:[{variant_id,quantity:1}],
    },storeHeaders)
    Object.assign(cart,data.cart)
    assert.equal(cart.items[0].unit_price,350)
  })
  groupCases({api,cart,product,storeHeadersWithCustomer:storeHeaders})
})
