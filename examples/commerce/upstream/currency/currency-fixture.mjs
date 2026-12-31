import axios from "axios"
import {readFileSync} from "node:fs"

export function directories(){
  const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
  const servers=[
    {name:"market",api:axios.create({baseURL:process.env.MARKET_BASE,timeout:10000}),
      adminHeaders:{headers:{Authorization:"Bearer admin"}},storeHeaders:{headers:{Authorization:"Bearer alice"}}},
    {name:"medusa",api:axios.create({baseURL:`http://127.0.0.1:${process.env.MARKET_REFERENCE_PORT||18529}`,timeout:10000}),
      adminHeaders:{auth:{username:fixture.admin,password:""}}}
  ]
  // The native lane serves only Blood, so a market-only selection keeps the
  // same runners valid without a reference Medusa boot. Paired runs keep both.
  return process.env.COMMERCE_SUBJECT==="native" ? servers.slice(0,1) : servers
}
