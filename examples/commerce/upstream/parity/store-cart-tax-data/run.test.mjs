import {describe,before,after} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {name,api,adminHeaders} of directories()) {
  const market = name==="market"
  const admin = async (path,body) => (await api.post("/admin/"+path, body, adminHeaders)).data
  const region = {}, product = {}, salesChannel = {}
  // The original sends only the publishable key header from the Store, so the cases run on a
  // shopper client of their own while Admin cleanup keeps its own identity, as beside it.
  const shopper = api.create({headers: market ? {Authorization: "Bearer alice"} : {}})
  const storeHeaders = {headers: {}}
  const created = []

  async function key(channel) {
    const {api_key} = await admin("api-keys", {title: "cart tax data", type: "publishable"})
    await admin("api-keys/"+api_key.id+"/sales-channels", {add: [channel.id]})
    storeHeaders.headers["x-publishable-api-key"] = market ? api_key.id : api_key.token
    created.push(["api-keys", api_key.id])
  }

  describe(name+" Store cart tax data",()=>{
    before(async()=>{
      // Upstream opens the GB tax region on the tax-data provider through the tax module. The
      // disposable Medusa app registers no tax provider module and this suite may not edit the
      // shared config or its installer, so the region is opened on the system provider the
      // confirmed tax-region suite uses. Market's tax region carries no default rate, so the
      // GB_STD rate is filed in its own registry, which counts hundredths of a percent.
      const {tax_region:zone} = await admin("tax-regions", market
        ? {country_code:"gb", provider_id:"tp_system"}
        : {country_code:"gb", provider_id:"tp_system",
          default_tax_rate:{name:"GB Standard Rate", rate:20, code:"GB_STD"}})
      created.push(["tax-regions", zone.id])
      if (market) created.push(["tax-rates", (await admin("tax-rates", {id:"parity-gb-std-"+
        randomUUID().slice(0,8), name:"GB Standard Rate", code:"GB_STD", country:"gb",
        rate:2000})).taxrate.id])

      const opened = await admin("sales-channels", market
        ? {name:"GB Webshop", id:"parity-gb-"+randomUUID().slice(0,8), kind:"online", currency:"gbp"}
        : {name:"GB Webshop", description:"channel"})
      Object.assign(salesChannel, opened.sales_channel ?? opened.channel)
      created.push(["sales-channels", salesChannel.id])
      await key(salesChannel)

      Object.assign(region, (await admin("regions", market
        ? {name:"GB", currency_code:"gbp"}
        : {name:"GB", currency_code:"gbp", countries:["gb"]})).region)
      created.push(["regions", region.id])

      const profile = market ? {}
        : {shipping_profile_id:(await admin("shipping-profiles",
          {name:"GB default", type:"default"})).shipping_profile.id}
      Object.assign(product, (await admin("products", {
        title:"Test Product", status:"published",
        sales_channels:[{id:salesChannel.id}],
        options:[{title:"Size", values:["S"]}],
        variants:[{title:"S", options:{Size:"S"}, manage_inventory:false,
          prices:[{amount:1000, currency_code:"gbp"}]}],
        ...profile})).product)
      created.push(["products", product.id])
      assert.ok(storeHeaders.headers["x-publishable-api-key"],"store client needs its key")
    })
    after(async()=>{
      for (const [path,id] of created.reverse())
        await api.delete("/admin/"+path+"/"+id, adminHeaders).catch(()=>{})
    })
    cases({api:shopper,storeHeaders,region,product,salesChannel})
  })
}
