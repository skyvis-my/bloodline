import {cases as groupCases} from "./group-prices.mjs"
import assert from "node:assert/strict"
import {describe,before,beforeEach,it} from "node:test"
import {randomUUID} from "node:crypto"
import {cases as sale} from "./sale-prices.mjs"
import {cases as tax} from "./tax-prices.mjs"

export async function preparePrices(name,api,adminHeaders,storeHeaders,fixture) {
  const market=name==="Market"
  const post=async(path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const region_id=market?(await post("regions",{name:"Tiers",currency_code:"usd"})).region.id:fixture.region
  const input={region_id,currency_code:"usd",sales_channel_id:market?"retail":fixture.retail}
  const publish=async(title,prices)=>(await post("products",{title,status:"published",
    sales_channels:[{id:input.sales_channel_id}],options:[{title:"Size",values:["S"]}],
    ...(!market?{shipping_profile_id:fixture.profile}:{}),
    variants:[{title:"S",sku:title,options:{Size:"S"},manage_inventory:false,prices}]
  })).product.variants[0].id
  const base={amount:4000,currency_code:"usd"}
  const saleId=await publish("tiered-shirt",[base])
  const list=await post("price-lists",{title:"tiered sale price list",description:"test",status:"active",type:"sale",
    prices:[{amount:3799,currency_code:"usd",variant_id:saleId,min_quantity:3,max_quantity:4},
            {amount:3599,currency_code:"usd",variant_id:saleId,min_quantity:5}]})
  assert.ok(list.price_list.id)
  const taxId=await publish("mixed-tax-shirt",[{...base,min_quantity:1,max_quantity:2},
    {amount:3000,currency_code:"usd",min_quantity:3,rules:{region_id}}])
  const create=async()=>(await api.post("/store/carts",input,storeHeaders)).data.cart
  return {saleId,taxId,create,post,publish,region_id,list}
}

export async function pricingTests(name,api,adminHeaders,storeHeaders,fixture,storeHeadersWithCustomer=storeHeaders) {
  const setup=await preparePrices(name,api,adminHeaders,storeHeaders,fixture)
  describe(name+" quantity prices",()=>{
    describe("customer group sale",()=>{
      const market=name==="Market"
      const cart={}, product={variants:[]}
      let id
      before(async()=>{
        const {post,create,publish}=setup
        if(market) await api.post("/store/customers",{email:"vip@example.test",first_name:"Alice",last_name:"Lee",phone:""},storeHeaders)
        const customerId=market?"alice":(await api.get("/store/customers/me",storeHeadersWithCustomer)).data.customer.id
        id=(await post("customer-groups",{name:"VIP"})).customer_group.id
        await post("customer-groups/"+id+"/customers",{add:[customerId]})
        const variant_id=await publish("vip-shirt",[{amount:1500,currency_code:"usd"}])
        product.variants.push({id:variant_id})
        const sale=(amount,extra)=>post("price-lists",{title:"VIP "+amount,description:"test",
          type:"sale",status:"active",prices:[{variant_id,amount,currency_code:"usd"}],...extra})
        await sale(350)
        await sale(200,{rules:{"customer.groups.id":[id]}})
        if(market){
          await sale(10,{ends_at:"2001-01-01T00:00:00Z"})
          await sale(20,{starts_at:"2099-01-01T00:00:00Z"})
          await assert.rejects(sale(30,{rules:{"customer.groups.id":[]}}),e=>e.response?.status===400)
        }
        Object.assign(cart,await create())
        const guest=(await api.post("/store/carts/"+cart.id+"/line-items",{variant_id,quantity:1},storeHeaders)).data.cart
        assert.equal(guest.items[0].unit_price,350)
        if(market){
          await assert.rejects(api.post("/store/carts/"+cart.id+"/customer",{subject:"bob"},storeHeaders),
            e=>e.response?.status===400)
          const preview=await api.get("/store/product-variants/"+variant_id+"?region_id="+setup.region_id+
            "&fields=calculated_price&quantity=1",storeHeaders)
          assert.equal(preview.data.variant.calculated_price.calculated_amount,200)
        }
      })
      groupCases({api,cart,product,storeHeadersWithCustomer})
      if(market) it("rejects a VIP quote after membership removal",async()=>{
        const path="/store/carts/"+(await setup.create()).id
        await api.post(path+"/line-items",{variant_id:product.variants[0].id,quantity:1},storeHeaders)
        await api.post(path+"/customer",{},storeHeadersWithCustomer)
        const quote=async()=>(await api.post(path+"/quote",{
          country:"us",address:"1 Main St",email:"vip@example.test",coupon:""
        },storeHeadersWithCustomer)).data.cart
        const priced=await quote()
        assert.equal(priced.quote.subtotal,20000)
        await setup.post("customer-groups/"+id+"/customers",{remove:["alice"]})
        await assert.rejects(api.post(path+"/complete",{},{headers:{...storeHeadersWithCustomer.headers,
          "If-Match":'"'+priced.version+'"',"Idempotency-Key":randomUUID()}}),e=>e.response?.status===412)
        assert.equal((await quote()).quote.subtotal,35000)
      })
    })
    before(async()=>{
      const {data:{price_preferences}}=await api.get("/admin/price-preferences",adminHeaders)
      const usd=price_preferences.find(p=>p.attribute==="currency_code" && p.value==="usd")
      if (usd) await setup.post("price-preferences/"+usd.id,{is_tax_inclusive:true})
      else await setup.post("price-preferences",{attribute:"currency_code",value:"usd",is_tax_inclusive:true})

    })
    for (const [label,cases] of [["saleId",sale],["taxId",tax]]) {
      describe(label,()=>{
        const tieredCart={}
        beforeEach(async()=>Object.assign(tieredCart,await setup.create()))
        const tieredVariantId=setup[label]
        cases({api,storeHeaders,tieredCart,tieredVariantId})
      })
    }
    it("selects the open-ended tier at five and reverts at two",async()=>{
      const {saleId,create}=setup
      const path="/store/carts/"+(await create()).id+"/line-items"
      const {data:{cart}}=await api.post(path,{variant_id:saleId,quantity:5},storeHeaders)
      assert.equal(cart.items[0].unit_price,3599)
      assert.equal(cart.items[0].compare_at_unit_price,4000)
      const updated=(await api.post(path+"/"+cart.items[0].id,{quantity:2},storeHeaders)).data.cart
      assert.equal(updated.items[0].unit_price,4000)
      assert.equal(updated.items[0].compare_at_unit_price,null)
    })
    if(name==="Market") it("matches previews to sale thresholds and rejects overlapping tiers atomically",async()=>{
      const {region_id,saleId,post}=setup
      const price=async qty=>(await api.get("/store/product-variants/"+saleId+"?region_id="+region_id+
        "&fields=calculated_price&quantity="+qty,storeHeaders)).data.variant.calculated_price
      assert.equal((await price(4)).calculated_amount,3799)
      assert.equal((await price(5)).calculated_amount,3599)
      const entry={amount:1,currency_code:"usd",variant_id:saleId,min_quantity:3,max_quantity:5}
      await assert.rejects(post("price-lists",{title:"Overlapping",type:"sale",status:"active",
        prices:[entry,{...entry,min_quantity:5,max_quantity:10}]}),e=>e.response?.status===400)
      assert.equal((await price(5)).calculated_amount,3599)
    })
    if(name==="Market") it("rejects a stale quote after a price list is deleted",async()=>{
      const {saleId,create,list}=setup
      const path="/store/carts/"+(await create()).id
      await api.post(path+"/line-items",{variant_id:saleId,quantity:3},storeHeaders)
      const price=async()=>(await api.post(path+"/quote",{country:"us",address:"1 Main St",email:"tiers@example.test",coupon:""},storeHeaders)).data.cart
      const finish=cart=>api.post(path+"/complete",{},{headers:{...storeHeaders.headers,
        "If-Match":'"'+cart.version+'"',"Idempotency-Key":randomUUID()}})
      const quoted=await price()
      assert.equal(quoted.quote.subtotal,3*379900)
      await api.delete("/admin/price-lists/"+list.price_list.id,adminHeaders)
      await assert.rejects(finish(quoted),e=>e.response?.status===412)
      const fresh=await price()
      assert.equal(fresh.quote.subtotal,3*400000)
      assert.equal((await finish(fresh)).data.order.items[0].unit_price,400000)
    })
  })
}
