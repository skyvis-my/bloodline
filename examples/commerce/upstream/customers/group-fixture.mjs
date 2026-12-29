import {describe,before,beforeEach,afterEach,it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"
import {cases} from "./customer-groups.mjs"

export function groups(name,api,adminHeaders){
  describe(name+" customer groups",()=>{
    const group={},customer1={}
    const path="/admin/customer-groups"
    before(async()=>{
      Object.assign(customer1,(await api.post("/admin/customers",{email:"group-member@email.com"},adminHeaders)).data.customer)
    })
    beforeEach(async()=>{
      Object.assign(group,(await api.post(path,{name:"vip-customers",metadata:{data1:"value1"}},adminHeaders)).data.customer_group)
      expect.setState({assertionCalls:0,expectedAssertionsNumber:null})
    })
    afterEach(async()=>{
      const failures=expect.extractExpectedAssertionsErrors()
      const {customer_groups}= (await api.get(path,adminHeaders)).data
      for(const row of customer_groups){
        if(row.id===group.id||row.name==="test group") await api.delete(path+"/"+row.id,adminHeaders)
      }
      if(failures.length) throw failures[0].error
    })
    cases({api,adminHeaders,group,customer1})
    if(name==="Market") it("refuses mixed unknown customers atomically and denies shoppers",async()=>{
      const url=path+"/"+group.id+"/customers"
      await assert.rejects(api.post(url,{add:[customer1.id]},{headers:{Authorization:"Bearer bob"}}),e=>e.response?.status===403)
      await assert.rejects(api.post(url,{add:[customer1.id,"missing"]},adminHeaders),e=>e.response?.status===404)
      assert.deepEqual((await api.get(url,adminHeaders)).data.members,[])
    })
  })
}
