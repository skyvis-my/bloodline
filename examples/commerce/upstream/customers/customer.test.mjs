import {describe,beforeEach,afterEach,it} from "node:test"
import {readFileSync} from "node:fs"
import assert from "node:assert/strict"
import {expect} from "expect"
import axios from "axios"
import {cases} from "./customers.mjs"

const fixture=JSON.parse(readFileSync(process.env.FIXTURE))
for(const [name,baseURL,adminHeaders] of [
  ["Market",process.env.MARKET_BASE,{headers:{Authorization:"Bearer admin"}}],
  ["Medusa","http://127.0.0.1:18529",{auth:{username:fixture.admin,password:""}}]
]){
  describe(name+" admin customers",()=>{
    const api=axios.create({baseURL,timeout:10000})
    const customers=[{},{},{},{}]
    const [customer1,customer2,customer3]=customers
    const created=[]
    api.interceptors.response.use(response=>{
      const {method,url}=response.config
      if(method==="post" && (url==="/admin/customers" || url==="/admin/customer-groups")){
        const row=url==="/admin/customers"?response.data.customer:response.data.customer_group
        created.push(url+"/"+row.id)
      }
      return response
    })
    beforeEach(async()=>{
      expect.setState({assertionCalls:0,expectedAssertionsNumber:null})
      for(const [i,customer] of customers.entries()){
        const email="test"+(i+1)+"@email.com"
        Object.assign(customer,(await api.post("/admin/customers",{email},adminHeaders)).data.customer)
        assert.ok(customer.id)
      }
    })
    afterEach(async()=>{
      const failures=expect.extractExpectedAssertionsErrors()
      while(created.length) await api.delete(created.pop(),adminHeaders)
      if(failures.length) throw failures[0].error
    })
    cases({api,adminHeaders,customer1,customer2,customer3})
    it("rejects a duplicate guest email on create and update",async()=>{
      const body={email:customer1.email}
      for(const path of ["/admin/customers","/admin/customers/"+customer2.id]){
        await assert.rejects(api.post(path,body,adminHeaders),e=>e.response?.status===400)
      }
      assert.equal((await api.get("/admin/customers/"+customer2.id,adminHeaders)).data.customer.email,customer2.email)
    })
    if(name==="Market") it("preserves the previous default when replacing it fails",async()=>{
      const path="/admin/customers/"+customer1.id+"/addresses"
      const data={first_name:"A",is_default_billing:true}
      await api.post(path,data,adminHeaders)
      await assert.rejects(api.post(path,{...data,country_code:"bad"},adminHeaders),e=>e.response?.status===400)
      const saved=await api.get("/admin/customers/"+customer1.id+"?fields=*addresses",adminHeaders)
      assert.deepEqual(saved.data.customer.addresses.map(a=>a.is_default_billing),[true])
      const result=await api.post(path,{...data,first_name:"B"},adminHeaders)
      assert.deepEqual(result.data.customer.addresses.filter(a=>a.is_default_billing).map(a=>a.first_name),["B"])
    })
  })
}
