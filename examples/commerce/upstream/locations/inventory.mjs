import {cases as backorders} from "../cart/backorders.mjs"
import {describe,it,after} from "node:test"
import {randomUUID} from "node:crypto"
import assert from "node:assert/strict"
import {cases as availability} from "../cart/availability.mjs"
import {cases as fractional} from "../cart/fractional-checkout.mjs"
import {cases} from "./shared-inventory.mjs"

export async function inventory(name,api,adminHeaders,headers,fixture,customer=headers) {
  const market = name==="Market" || name==="Native"
  const admin = async (path,body)=>(await api.post("/admin/"+path,body,adminHeaders)).data
  const store = async (path,body)=>(await api.post("/store/"+path,body,headers)).data
  const location = market ? "kit-warehouse" : fixture.location
  const channel = name==="Native" ? (await admin("sales-channels",{name:"Kit retail"})).sales_channel.id : market ? "retail" : fixture.retail
  const region = name==="Native" ? "reg_us" : market ? (await admin("regions",{name:"US kits",currency_code:"usd"})).region.id : fixture.region
  if (name === "Native") {
    const {api_key} = await admin("api-keys",{title:"Kit storefront",type:"publishable"})
    await admin("api-keys/"+api_key.id+"/sales-channels",{add:[channel]})
    headers = {headers:{...headers.headers,"x-publishable-api-key":api_key.id}}
    customer = {headers:{...customer.headers,"x-publishable-api-key":api_key.id}}
  }
  if (market) {
    await admin("stock-locations",{id:location,name:"Warehouse",country:"us"})
    await admin("stock-locations/"+location+"/sales-channels",{add:[channel],remove:[]})
  }
  async function stock(sku,quantity) {
    const id = market ? sku : (await admin("inventory-items",{sku})).inventory_item.id
    if (name === "Native") {
      // {id,stock,unit_price} is diverted to product publishing here, so the kit components
      // must come from the inventory-item create path and carry their own shelf.
      await admin("inventory-items",{sku,title:sku})
      await admin("inventory-items/"+sku+"/location-levels",{location_id:location,stocked_quantity:quantity})
      return id
    }
    if (market) await admin("inventory-items",{id,title:sku,stock:0,unit_price:100})
    await admin("inventory-items/"+id+"/location-levels",market ?
      {id:"level-"+sku,location,available:quantity,reserved:0} :
      {location_id:location,stocked_quantity:quantity})
    return id
  }
  const bottle = await stock("bottle",10)
  const publish = async (title,variants)=>(await admin("products",{
    title,status:"published",sales_channels:[{id:channel}],
    ...(!market ? {shipping_profile_id:fixture.profile} : {}),
    options:[{title:"pack",values:variants.map(v=>v.title)}],
    variants:variants.map(({title,stock,price})=>({
      title,sku:title,options:{pack:title},prices:[{currency_code:"usd",amount:price}],
      inventory_items:stock.map(([inventory_item_id,required_quantity])=>({inventory_item_id,required_quantity}))
    }))
  })).product
  const product = await publish("Bottle kit",[
    {title:"2-pack",stock:[[bottle,2]],price:100},
    {title:"3-pack",stock:[[bottle,3]],price:140}
  ])
  const email="kits@example.test"
  async function prepare(items) {
    const {cart} = await store("carts",{region_id:region,sales_channel_id:channel,email,items,
      ...(!market ? {shipping_address:{first_name:"Alex",last_name:"Lee",address_1:"1 Main St",
        city:"Boston",province:"MA",postal_code:"02108",country_code:"us"}} : {})})
    if (market) {
      const {cart:priced} = await store("carts/"+cart.id+"/quote",{email,address:"1 Main St",country:"us",coupon:""})
      return {cart,storeHeaders:{headers:{...headers.headers,"If-Match":'"'+priced.version+'"',
        "Idempotency-Key":randomUUID()}}}
    }
    const {data:{shipping_options}} = await api.get("/store/shipping-options?cart_id="+cart.id,headers)
    await store("carts/"+cart.id+"/shipping-methods",{option_id:shipping_options[0].id})
    const {payment_collection} = await store("payment-collections",{cart_id:cart.id})
    await store("payment-collections/"+payment_collection.id+"/payment-sessions",{provider_id:"pp_system_default"})
    return {cart,storeHeaders:headers}
  }
  const ready = await prepare(product.variants.map(v=>({variant_id:v.id,quantity:1})))
  describe(name+" shared inventory",()=>{
    cases({api,...ready,adminHeaders,inventoryItem:{id:bottle},stockLocation:{id:location}})
    if (!market) return
    const holds = async ()=>(await api.get("/admin/reservations",adminHeaders)).data.reservations
    const finish = async ({cart,storeHeaders})=>api.post("/store/carts/"+cart.id+"/complete",{},storeHeaders)
    // Native shelves are addressed by item and location; the level-<sku> handle only exists
    // for the Market profile's legacy stock-levels rows.
    const level = async id=>name==="Native" ?
      {stock_level:(await api.get("/admin/inventory-items/"+id+"/location-levels?location_id="+location,
        adminHeaders)).data.location_levels[0]} :
      (await api.get("/admin/stock-levels/level-"+id,adminHeaders)).data
    it("rolls back partial component reservations and releases the exact holds on cancellation",async()=>{
      const lid = await stock("lid",2)
      const kit = await publish("Lidded bottle",[{title:"lidded",stock:[[bottle,1],[lid,2]],price:30}])
      const invalid = await prepare([{variant_id:kit.variants[0].id,quantity:1}])
      await admin("inventory-items/lid/location-levels/"+location,{stocked_quantity:1})
      const before = await level(bottle)
      assert.equal(before.stock_level.available,5)
      assert.equal(before.stock_level.reserved,5)
      const target = "inventory-items/"+bottle+"/location-levels/"+location
      await assert.rejects(admin(target,{available:10,reserved:0}),e=>e.response?.status===409)
      await assert.rejects(api.delete("/admin/"+target,adminHeaders),e=>e.response?.status===409)
      await assert.rejects(finish(invalid),e=>e.response?.status===409)
      assert.deepEqual(await level(bottle),before)
      assert.equal((await holds()).length,2)
      await admin("orders/"+ready.cart.id+"/fulfillment",{status:"cancelled"})
      assert.equal((await holds()).length,0)
      assert.equal((await level(bottle)).stock_level.available,10)
    })
    it("serializes competing orders and keeps sibling stock independent",async()=>{
      const blue = await stock("blue",1)
      const red = await stock("red",2)
      const sizes = await publish("Separate stock",[
        {title:"blue-pack",stock:[[blue,1]],price:10},
        {title:"red-pack",stock:[[red,1]],price:10}
      ])
      const order = size=>prepare([{variant_id:sizes.variants.find(v=>v.title===size+"-pack").id,quantity:1}])
      const carts = [await order("blue"),await order("blue")]
      const outcomes = await Promise.all(carts.map(c=>finish(c).catch(e=>e.response)))
      assert.deepEqual(outcomes.map(o=>o.status).sort(),[200,409])
      assert.equal((await level(blue)).stock_level.available,0)
      assert.equal((await level(red)).stock_level.available,2)
      const winner = carts[outcomes.findIndex(o=>o.status===200)]
      const redCart = await order("red")
      await finish(redCart)
      assert.equal((await level(red)).stock_level.reserved,1)
      await admin("orders/"+winner.cart.id+"/fulfillment",{status:"shipped"})
      assert.equal((await level(blue)).stock_level.reserved,0)
      assert.equal((await level(blue)).stock_level.available,0)
      await admin("orders/"+redCart.cart.id+"/fulfillment",{status:"cancelled"})
      assert.equal((await level(red)).stock_level.available,2)
      assert.equal((await holds()).length,0)
    })
  })

  const inventoryItem = (await admin("inventory-items",{sku:"strain",unit_of_measure:"lb"})).inventory_item
  const levels = "inventory-items/"+inventoryItem.id+"/location-levels"
  await admin(levels,{location_id:location,stocked_quantity:100})
  const weights = await publish("Measured goods",[
    {title:"quarter-pound",stock:[[inventoryItem.id,0.25]],price:100},
    {title:"half-pound",stock:[[inventoryItem.id,0.5]],price:180},
    {title:"pound",stock:[[inventoryItem.id,1]],price:350}
  ])
  const measured = await prepare(weights.variants.map(v=>({variant_id:v.id,quantity:1})))
  const context = {api,adminHeaders,inventoryItem,stockLocation:{id:location}}
  describe(name+" fractional availability",()=>{
    after(async()=>{ await admin(levels+"/"+location,{stocked_quantity:100}) })
    availability({...context,salesChannel:{id:channel},region:{id:region},
      shippingAddressData:{first_name:"Alex",last_name:"Lee",address_1:"1 Main St",
        city:"Boston",province:"MA",postal_code:"02108",country_code:"us"},
      storeHeadersWithCustomer:customer,storeHeaders:headers,
      quarterPound:weights.variants.find(v=>v.title==="quarter-pound")})
  })
  describe(name+" fractional checkout",()=>{
    fractional({...context,...measured})
    if (market) it("returns fractional stock exactly on cancellation",async()=>{
      await admin("orders/"+measured.cart.id+"/fulfillment",{status:"cancelled"})
      const {data} = await api.get("/admin/"+levels,adminHeaders)
      assert.equal(data.inventory_levels[0].available_quantity,100)
      assert.equal(data.inventory_levels[0].reserved_quantity,0)
    })
  })

  const delayed = (await admin("inventory-items",{sku:"delayed",unit_of_measure:"each"})).inventory_item
  const preorder = await publish("Advance orders",[
    {title:"preorder",stock:[[delayed.id,1]],price:10}
  ])
  const variant = preorder.variants[0].id
  const policy = "products/"+preorder.id+"/variants/"+variant
  const empty = async()=>(await store("carts",{region_id:region,sales_channel_id:channel,currency_code:"usd"})).cart
  const target = "inventory-items/"+delayed.id+"/location-levels"
  const add = async cart=>store("carts/"+cart.id+"/line-items",{variant_id:variant,quantity:1})
  if (market) await assert.rejects(add(await empty()),e=>e.response?.status===400)
  await admin(policy,{allow_backorder:true})
  const cart = await empty()
  describe(name+" backorders",()=>{
    backorders({api,product:preorder,cart,inventoryItem:delayed,stockLocation:{id:location},storeHeaders:headers,adminHeaders})
    if (market) it("cancels a partially stocked backorder without inventing stock",async()=>{
      await admin(target+"/"+location,{stocked_quantity:1})
      const order = await prepare([{variant_id:variant,quantity:3}])
      await api.post("/store/carts/"+order.cart.id+"/complete",{},order.storeHeaders)
      const level = async()=>(await api.get("/admin/"+target+"?location_id="+location,adminHeaders)).data.inventory_levels[0]
      assert.equal((await level()).available_quantity,-2)
      await admin("orders/"+order.cart.id+"/fulfillment",{status:"cancelled"})
      assert.equal((await level()).available_quantity,1)
      assert.equal((await level()).reserved_quantity,0)
      await admin(target+"/"+location,{stocked_quantity:0})
    })
    if (market) it("blocks shipping until restock and enforces policy reversal",async()=>{
      const order = await prepare([{variant_id:variant,quantity:2}])
      await api.post("/store/carts/"+order.cart.id+"/complete",{},order.storeHeaders)
      const level = async()=>(await api.get("/admin/"+target+"?location_id="+location,adminHeaders)).data.inventory_levels[0]
      assert.equal((await level()).available_quantity,-2)
      const ship = ()=>admin("orders/"+order.cart.id+"/fulfillment",{status:"shipped"})
      await assert.rejects(ship(),e=>e.response?.status===409)
      await admin(policy,{allow_backorder:false})
      await assert.rejects(add(await empty()),e=>e.response?.status===400)
      await admin(target+"/"+location,{stocked_quantity:2})
      await ship()
      assert.equal((await level()).stocked_quantity,0)
      assert.equal((await level()).reserved_quantity,0)
    })
  })
}
