import {directories} from "../currency/currency-fixture.mjs"
export async function setup(){
  const stores=directories()
  for(const store of stores){
    const {api,adminHeaders}=store
    const post=async(name,currency_code)=>(await api.post("/admin/regions",{name,currency_code},adminHeaders)).data.region
    store.region1=await post("United Kingdom","gbp")
    store.region2=await post("United States","usd")
  }
  return stores
}
