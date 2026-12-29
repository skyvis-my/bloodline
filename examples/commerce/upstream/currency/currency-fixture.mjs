import axios from "axios"
import {readFileSync} from "node:fs"

export function directories(){
  const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
  return [
    {name:"market",api:axios.create({baseURL:process.env.MARKET_BASE,timeout:10000}),
      adminHeaders:{headers:{Authorization:"Bearer admin"}}},
    {name:"medusa",api:axios.create({baseURL:`http://127.0.0.1:${process.env.MARKET_REFERENCE_PORT||18529}`,timeout:10000}),
      adminHeaders:{auth:{username:fixture.admin,password:""}}}
  ]
}
