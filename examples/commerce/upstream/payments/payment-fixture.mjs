import {paymentModule} from "./payment-module.mjs"
import {randomUUID} from "node:crypto"
import {readFileSync} from "node:fs"
import axios from "axios"

export async function payments(name){
  const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
  const market=name==="market"
  const api=axios.create({baseURL:market?process.env.MARKET_BASE:"http://127.0.0.1:18529",timeout:10000})
  const adminHeaders=market?{headers:{Authorization:"Bearer admin"}}:{auth:{username:fixture.admin,password:""}}
  const storeHeaders={headers:market?{Authorization:"Bearer alice"}:{"x-publishable-api-key":fixture.key}}
  const post=async(path,data)=>(await api.post("/admin/"+path,data,adminHeaders)).data
  const providerId=market?"pp_system_default":"pp_pending-auth_pending-auth"
  const regionWithProvider=(await post("regions",{name:"Session US",currency_code:"usd"})).region
  const regionWithoutProvider=(await post("regions",{name:"Session other",currency_code:"usd"})).region
  await post("regions/"+regionWithProvider.id,{payment_providers:["pp_pending-auth_pending-auth","pp_system_default"]})
  const sales_channel_id=market?"retail":fixture.retail
  const {product}=await post("products",{title:"Payment shirt",status:"published",
    sales_channels:[{id:sales_channel_id}],options:[{title:"Size",values:["S"]}],
    ...(!market?{shipping_profile_id:fixture.profile}:{}),
    variants:[{title:"S",sku:"payment-shirt",options:{Size:"S"},manage_inventory:false,
      prices:[{currency_code:"usd",amount:150}]}]})
  if(market){
    const prefs=(await api.get("/admin/price-preferences",adminHeaders)).data.price_preferences
    const usd=prefs.find(p=>p.attribute==="currency_code"&&p.value==="usd")
    if(usd) await post("price-preferences/"+usd.id,{is_tax_inclusive:true})
    else await post("price-preferences",{attribute:"currency_code",value:"usd",is_tax_inclusive:true})
  }
  const versions=new Map(),keys=new Map()
  if(market) api.interceptors.request.use(async config=>{
    if(config.url==="/store/payment-collections" && !versions.has(config.data.cart_id)){
      await quote(config.data.cart_id)
    }
    const id=config.url.match(/^\/store\/carts\/([^/]+)\/complete$/)?.[1]
    if(id){
      config.headers["If-Match"]='"'+versions.get(id)+'"'
      if(!keys.has(id)) keys.set(id,randomUUID())
      config.headers["Idempotency-Key"]=keys.get(id)
      config.headers.Prefer="return=representation"
    }
    return config
  })
  async function quote(id){
    const {data}=await api.post("/store/carts/"+id+"/quote",
      {country:"us",address:"1 Main St",email:"session@example.test",coupon:""},storeHeaders)
    versions.set(id,data.cart.version)
  }
  async function createCart(region_id,pending=false){
    if(pending&&!market) region_id=fixture.region
    const cart=(await api.post("/store/carts",{region_id,sales_channel_id,
      ...(!market&&pending?{email:"session@example.test",shipping_address:{first_name:"Alex",last_name:"Lee",address_1:"1 Main St",city:"Miami",postal_code:"33101",country_code:"us"}}:{}),
      items:[{variant_id:product.variants[0].id,quantity:1}]},storeHeaders)).data.cart
    if(market) await quote(cart.id)
    if(!market&&pending){
      const {data}=await api.get("/store/shipping-options?cart_id="+cart.id,storeHeaders)
      await api.post("/store/carts/"+cart.id+"/shipping-methods",{option_id:data.shipping_options[0].id},storeHeaders)
    }
    return cart
  }
  async function createPaymentCollection(region_id){
    const cart=await createCart(region_id)
    const paymentCollection=(await api.post("/store/payment-collections",{cart_id:cart.id},storeHeaders)).data.payment_collection
    return {cart,paymentCollection}
  }
  async function createPaymentSession(provider=providerId){
    const {cart,paymentCollection}=await createPaymentCollection(regionWithProvider.id)
    const {data}=await api.post("/store/payment-collections/"+paymentCollection.id+"/payment-sessions",{provider_id:provider},storeHeaders)
    return {cart,paymentCollection,paymentSession:data.payment_collection.payment_sessions[0]}
  }
  return {...paymentModule(market,api,adminHeaders),product,salesChannel:{id:sales_channel_id},region:regionWithProvider,pendingRegion:market?regionWithProvider.id:fixture.region,createCart,name,api,adminHeaders,storeHeaders,providerId,regionWithProvider,regionWithoutProvider,createPaymentCollection,createPaymentSession}
}
