import assert from "node:assert/strict"
import {afterEach,beforeEach,describe,it} from "node:test"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const shippingAddressData = {
  address_1:"test address 1",address_2:"test address 2",city:"SF",
  country_code:"US",province:"CA",postal_code:"94016",
}
const ProductStatus = {PUBLISHED:"published"}
const PriceListStatus = {ACTIVE:"active"}
const PriceListType = {SALE:"sale"}

const [{api}] = directories()
const adminHeaders = {headers:{}}
const storeHeaders = {headers:{}}
const cart = {}, item = {}, product = {}, customerGroup = {}, region = {}, salesChannel = {}
const admin = async (path,body) => (await api.post(`/admin/${path}`,body,adminHeaders)).data
const store = async (path,body) => (await api.post(`/store/${path}`,body,storeHeaders)).data
const cleanup = []

// The pinned case creates this product through an internal workflow. Publish
// the same fixture through the real native Admin endpoint for the HTTP case.
const createProductsWorkflow = () => ({async run({input}) {
  const result = []
  for (const data of input.products) {
    const {product: created} = await admin("products",data)
    cleanup.push(() => api.delete(`/admin/products/${created.id}`,adminHeaders))
    result.push(created)
  }
  return {result}
}})

function identity(secondary) {
  delete storeHeaders.headers["x-publishable-api-key"]
  adminHeaders.headers.Authorization = `Bearer ${secondary ? "second-admin" : "admin"}`
  storeHeaders.headers.Authorization = `Bearer ${secondary ? "other" : "alice"}`
}

async function prepareQuantity() {
  const {data:{regions}} = await api.get("/admin/regions",adminHeaders)
  const us = regions.find(row => row.name === "US" && row.currency_code === "usd")
  const hasUS = regions.some(row => row.countries.some(country => country.iso_2 === "us"))
  Object.assign(region,us ?? (await admin("regions",{name:"US",currency_code:"usd",
    countries:hasUS ? [] : ["us"]})).region)
  const {sales_channel} = await admin("sales-channels",{name:`Line quantities ${randomUUID()}`})
  Object.assign(salesChannel,sales_channel)
  cleanup.push(() => api.delete(`/admin/sales-channels/${sales_channel.id}`,adminHeaders))
  const {api_key:key} = await admin("api-keys",{title:"Line quantity",type:"publishable"})
  await admin("api-keys/"+key.id+"/sales-channels",{add:[sales_channel.id]})
  storeHeaders.headers["x-publishable-api-key"]=key.id
  cleanup.push(() => api.delete("/admin/api-keys/"+key.id,adminHeaders))
  const {data:{stores}} = await api.get("/admin/stores",adminHeaders)
  const [storefront] = stores
  if (storefront) {
    await admin(`stores/${storefront.id}`,{default_sales_channel_id:sales_channel.id})
    cleanup.push(() => admin(`stores/${storefront.id}`,{default_sales_channel_id:storefront.default_sales_channel_id}))
  }
  const {data:{price_preferences}} = await api.get(
    "/admin/price-preferences?attribute=currency_code&value=usd",adminHeaders)
  const [prior] = price_preferences
  if (prior) {
    await admin(`price-preferences/${prior.id}`,{is_tax_inclusive:true})
    cleanup.push(() => admin(`price-preferences/${prior.id}`,{is_tax_inclusive:prior.is_tax_inclusive}))
  } else {
    const {price_preference} = await admin("price-preferences",{attribute:"currency_code",value:"usd",is_tax_inclusive:true})
    cleanup.push(() => api.delete(`/admin/price-preferences/${price_preference.id}`,adminHeaders))
  }
  const {taxrate} = await admin("tax-rates",{id:"line-tax-"+randomUUID(),country:"us",
    name:"CA Default Rate",is_default:true,rate:500,code:"CADEFAULT"})
  cleanup.push(() => api.delete(`/admin/tax-rates/${taxrate.id}`,adminHeaders))
}

describe("native Store cart line items",()=>{
  beforeEach(async t => {
    // The two pinned quantity cases create identical handles and SKUs. Keep
    // their live catalog records in separate fixture tenants.
    const quantity = t.name.includes("calculate prices based")
    identity(quantity && t.name.startsWith("should update"))
    if (quantity) {
      await prepareQuantity()
      return
    }

    Object.assign(cart,(await store("carts",{region_id:"reg_us"})).cart)
    if (t.name !== "should update cart's line item") return

    Object.assign(product,(await admin("products",{title:"Cart update shirt",status:"published",
      options:[{title:"Size",values:["S"]}],variants:[{title:"S",options:{Size:"S"},
        manage_inventory:false,prices:[{amount:1500,currency_code:"usd"}]}]})).product)
    cleanup.push(() => api.delete(`/admin/products/${product.id}`,adminHeaders))
    const {cart: populated} = await store(`carts/${cart.id}/line-items`,{variant_id:product.variants[0].id,quantity:1})
    Object.assign(item,populated.items[0])
    cleanup.push(() => api.delete(`/store/carts/${cart.id}/line-items/${item.id}`,storeHeaders))
    await store(`carts/${cart.id}/customer`,{})
    Object.assign(customerGroup,(await admin("customer-groups",{name:`Cart update ${randomUUID()}`,members:["alice"]})).customer_group)
    cleanup.push(() => api.delete(`/admin/customer-groups/${customerGroup.id}`,adminHeaders))
    cleanup.push(async () => {
      const {data:{price_lists}} = await api.get("/admin/price-lists?q=test+price+list",adminHeaders)
      for (const list of price_lists) {
        if (list.rules?.["customer.groups.id"]?.includes(customerGroup.id)) {
          await api.delete(`/admin/price-lists/${list.id}`,adminHeaders)
        }
      }
    })
  })

  afterEach(async () => {
    const errors = []
    while (cleanup.length) {
      try { await cleanup.pop()() } catch (error) { errors.push(error) }
    }
    if (errors.length) throw new AggregateError(errors,"Store line fixture cleanup failed")
  })

  it("accepts an explicit zero price for a free variant",async () => {
    const {product:free} = await admin("products",{title:"Free sample",status:"published",
      options:[{title:"Size",values:["S"]}],variants:[{title:"S",options:{Size:"S"},
        manage_inventory:false,prices:[{amount:0,currency_code:"usd"}]}]})
    cleanup.push(() => api.delete(`/admin/products/${free.id}`,adminHeaders))
    const path = `/store/carts/${cart.id}/line-items`
    const {data:{cart:updated}} = await api.post(path,
      {variant_id:free.variants[0].id,quantity:1},storeHeaders)
    const [line] = updated.items
    cleanup.push(() => api.delete(path+"/"+line.id,storeHeaders))
    assert.equal(line.unit_price,0)
    assert.equal(updated.total,0)
  })

  cases({api,adminHeaders,storeHeaders,cart,item,product,customerGroup,region,salesChannel,
    shippingAddressData,ProductStatus,PriceListStatus,PriceListType,createProductsWorkflow})
})
