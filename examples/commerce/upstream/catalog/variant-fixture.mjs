import {describe,beforeEach,it} from "node:test"
import assert from "node:assert/strict"
import {scopeChecks} from "../store/scope-fixture.mjs"
import {cases} from "./variant-discovery.mjs"

export async function discovery(name,client,adminHeaders,fixture) {
  const market = name==="Market"
  const api = client.create({headers:market?{Authorization:"Bearer alice"}:{}})
  const post = async(path,data)=>(await client.post("/admin/"+path,data,adminHeaders)).data
  const channel = async (name,id)=>{
    const res = await post("sales-channels",market?{name,id,kind:"online",currency:"usd"}:{name})
    return res.sales_channel ?? res.channel
  }
  const key = async title=>{
    const {api_key} = await post("api-keys",{title,type:"publishable"})
    return {...api_key,token:market?api_key.id:api_key.token}
  }
  const salesChannel1 = await channel("Variant East","variant-east")
  const salesChannel2 = await channel("Variant West","variant-west")
  const region = market?(await post("regions",{name:"Variant US",currency_code:"usd"})).region:{id:fixture.region}
  const publish = async ({title,options,status,variants},channels)=>(await post("products",{
    title,options,status,sales_channels:channels.map(({id})=>({id})),
    ...(!market?{shipping_profile_id:fixture.profile}:{}),
    variants:variants.map(v=>({...v,prices:[{currency_code:"usd",amount:25.75}]}))
  })).product
  const product = side=>publish({title:side.name,status:"published",options:[{title:"size",values:["one"]}],
    variants:[{title:"one",options:{size:"one"},manage_inventory:false}]},[side])
  const product1 = await product(salesChannel1)
  const product2 = await product(salesChannel2)
  const publishableKey = {}
  const storeHeaders = {headers:{}}
  function getContainer() {
    let created
    const services = {
      sales_channel:{createSalesChannels:async ([data])=>[await channel(data.name,"variant-pk")]},
      stock_location:{createStockLocations:async ([data])=>{
        const res=await post("stock-locations",market?{...data,id:"variant-depot",country:"us"}:data)
        return [res.stock_location??res.location]
      }},
      inventory:{
        createInventoryItems:async ([data])=>[(await post("inventory-items",data)).inventory_item],
        createInventoryLevels:async ([{inventory_item_id,...level}])=>
          post("inventory-items/"+inventory_item_id+"/location-levels",level)
      },
      product:{createProducts:async data=>{
        created=await publish(data,[])
        return created
      }},
      api_key:{createApiKeys:async ([data])=>[await key(data.title)]},
      remoteLink:{create:async links=>{
        for(const {product,sales_channel,stock_location,inventory,api_key} of links) {
          const id=sales_channel?.sales_channel_id
          if (api_key) await post("api-keys/"+api_key.publishable_key_id+"/sales-channels",{add:[id]})
          else if (stock_location) await post("stock-locations/"+stock_location.stock_location_id+"/sales-channels",{add:[id],remove:[]})
          else if (inventory) {
            const path="products/"+created.id+"/variants/"+product.variant_id+"/inventory-items"
            await post(path,{...inventory,required_quantity:1})
            if (!market) {
              const {data} = await client.get("/admin/products/"+created.id+"?fields=*variants.inventory_items",adminHeaders)
              for (const ref of data.product.variants[0].inventory_items)
                if (ref.inventory_item_id!==inventory.inventory_item_id)
                  await client.delete("/admin/"+path+"/"+ref.inventory_item_id,adminHeaders)
            }
          } else await post("sales-channels/"+id+"/products",market?{products:[product.product_id]}:{add:[product.product_id]})
        }
      }}
    }
    return {resolve:name=>services[name]}
  }
  scopeChecks({name,api,adminHeaders,salesChannel1,salesChannel2,product1,product2,region,key,post})
  describe(name+" product variant discovery",()=>{
    let index=0
    beforeEach(async()=>{
      Object.assign(publishableKey,await key("Discovery "+(++index)))
      storeHeaders.headers["x-publishable-api-key"]=publishableKey.token
      if(index>=4) await post("api-keys/"+publishableKey.id+"/sales-channels",{add:[salesChannel1.id]})
    })
    cases({api,adminHeaders,storeHeaders,publishableKey,salesChannel1,salesChannel2,
      product1,product2,variant1:product1.variants[0],variant2:product2.variants[0],region,getContainer})
    it("returns the published USD price including cents",async()=>{
      const path="/store/product-variants/"+product1.variants[0].id
      const {data}=await api.get(path+"?region_id="+region.id+"&fields=calculated_price",storeHeaders)
      assert.equal(data.variant.calculated_price.calculated_amount,25.75)
    })
    if (market) it("excludes another channel's warehouse and restricts explicit fields",async()=>{
      const item = (await post("inventory-items",{sku:"scoped-stock"})).inventory_item
      for(const [side,qty] of [[salesChannel1,7],[salesChannel2,100]]) {
        const loc = side.id+"-depot"
        await post("stock-locations",{id:loc,name:loc,country:"us"})
        await post("stock-locations/"+loc+"/sales-channels",{add:[side.id],remove:[]})
        await post("inventory-items/"+item.id+"/location-levels",{location_id:loc,stocked_quantity:qty})
      }
      const kit = await publish({title:"Scoped kit",status:"published",options:[{title:"size",values:["pair"]}],
        variants:[{title:"pair",options:{size:"pair"},inventory_items:[{inventory_item_id:item.id,required_quantity:2}]}]},
        [salesChannel1,salesChannel2])
      const id=kit.variants[0].id
      const path="/store/product-variants/"+id
      const read=async fields=>(await api.get(path+"?fields="+fields,storeHeaders)).data.variant
      assert.deepEqual(await read("inventory_quantity"),{id,inventory_quantity:3})
      await assert.rejects(read("calculated_price_private"),e=>e.response?.status===400)
      await post("api-keys/"+publishableKey.id+"/sales-channels",{add:[salesChannel2.id]})
      assert.equal((await read("+inventory_quantity")).inventory_quantity,53)
      const restricted=await api.get(path+"?sales_channel_id[]=variant-west",storeHeaders)
      assert.equal(restricted.data.variant.inventory_quantity,50)
    })
    if (market) it("rejects a revoked scope instead of falling back to the tenant catalog",async()=>{
      await post("api-keys/"+publishableKey.id+"/revoke",{})
      await assert.rejects(api.get("/store/product-variants",storeHeaders),e=>e.response?.status===403)
    })
  })
}
