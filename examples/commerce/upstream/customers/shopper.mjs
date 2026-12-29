import axios from "axios"
import {readFileSync} from "node:fs"

export async function shopper(name,email){
  const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
  const market=name==="market"
  const api=axios.create({baseURL:market?process.env.MARKET_BASE:"http://127.0.0.1:18529",timeout:10000})
  const storeHeaders={headers:market?{}:{"x-publishable-api-key":fixture.key}}
  const auth="/auth/customer/emailpass"
  const credentials={email,password:"secret_password"}
  const registration=market?"bob":(await api.post(auth+"/register",credentials)).data.token
  const headers=token=>({headers:{...storeHeaders.headers,authorization:"Bearer "+token}})
  const {data:{customer}}=await api.post("/store/customers",
    {email,first_name:"John",last_name:"Doe",metadata:{}},headers(registration))
  const jwt=market?registration:(await api.post(auth,credentials)).data.token
  return {name,api,storeHeaders,customer,jwt,options:headers(jwt)}
}
