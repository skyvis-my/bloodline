import {describe,beforeEach,afterEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/product-categories"
const ids=["productCategory","productCategory1","productCategory2","productCategoryChild",
  "productCategoryParent","productCategoryChild0","productCategoryChild1","productCategoryChild2",
  "productCategoryChild3"]
// Upstream keeps one beforeEach per describe and reuses a test name across the update and
// products groups, so each run consumes its group by declaration order.
const order=[
  ["read","gets product category with children tree and parent"],
  ["read","gets a category with children sorted by rank"],
  ["read","gets the metadata of a category"],
  ["list","should correctly query categories by q"],
  ["list","should query all categories if q is empty"],
  ["list","gets list of product category with immediate children and parents"],
  ["list","gets list of product category with immediate children and parents"],
  ["list","filters based on whitelisted attributes of the data model"],
  ["list","filters based on handle attribute of the data model"],
  ["list","should filter by handle and retrieve descendants tree"],
  ["list","filters based on free text on name and handle columns"],
  ["list","filters based on external id"],
  ["list","filters based on parent category"],
  ["list","adds all descendants to categories in a nested way"],
  ["list","adds all ancestors to categories in a nested way"],
  ["create","throws an error if required fields are missing"],
  ["create","successfully creates a product category"],
  ["create","successfully creates a product category with an external id"],
  ["create","successfully creates a product category with a rank"],
  ["create","root parent returns children correctly on creating new category"],
  ["remove","returns successfully with an invalid ID"],
  ["remove","throws a not allowed error for a category with children"],
  ["remove","deletes a product category with no children successfully"],
  ["remove","deleting a product category reorders siblings accurately"],
  ["update","throws an error if rank is negative"],
  ["update","successfully updates a product category"],
  ["update","root parent returns children correctly on updating new category"],
  ["update","when parent is updated, rank is updated to elements count + 1"],
  ["update","when parent is updated with rank, rank accurately updated"],
  ["update","when only rank is updated, rank should be updated"],
  ["update","when rank is greater than list count, rank is updated to elements count + 1"],
  ["update","when rank is updated, it accurately updates sibling ranks"],
  ["products","successfully updates a product category"]
]

for(const {api,name,adminHeaders} of directories()){
  describe(name+" Admin product categories",()=>{
    const fixture=Object.fromEntries(ids.map(id=>[id,{}]))
    const shippingProfile={}
    const products=[]
    const queue=new Map()
    for(const [group,title] of order) queue.set(title,[...(queue.get(title)??[]),group])
    const rows=data=>data.product_categories ?? data.categories ?? []
    const parent=row=>row.parent_category_id ?? row.parent_id ?? null
    const empty=row=>{
      for(const key of Object.keys(row)) delete row[key]
    }
    // Each setup sends the pinned request body, so a server that refuses it fails the case
    // instead of being fed a substitute shape.
    const put=async(id,body)=>{
      const {data}=await api.post(path,body,adminHeaders)
      const row=data.product_category ?? data.category
      assert.ok(row?.id,name+" refused "+JSON.stringify(body))
      empty(fixture[id])
      Object.assign(fixture[id],row)
    }
    // Medusa restores its database snapshot between cases. Both servers instead start every
    // case from an empty category registry so the pinned counts and trees hold.
    const purge=async strict=>{
      for(let pass=0;pass<8;pass++){
        const listed=rows((await api.get(path,adminHeaders).catch(()=>({data:{}}))).data)
        if(!listed.length) return
        const depth=row=>{
          let count=0,seen=new Set(),up=parent(row)
          while(up&&!seen.has(up)){
            seen.add(up)
            up=parent(listed.find(entry=>entry.id===up)??{})
            count++
          }
          return count
        }
        for(const row of [...listed].sort((a,b)=>depth(b)-depth(a))){
          await api.delete(path+"/"+row.id,adminHeaders).catch(()=>{})
        }
      }
      // A leftover record is only reported on the way in, so it cannot mask the case that
      // left it behind.
      if(strict) assert.fail(name+" kept product categories that refuse deletion")
    }
    async function cleanup(strict){
      while(products.length) await api.delete(products.pop(),adminHeaders).catch(()=>{})
      await purge(strict)
    }
    const setups={
      async read(){
        await put("productCategoryParent",{name:"category parent",description:"category parent"})
        await put("productCategory",{name:"category-0",parent_category_id:fixture.productCategoryParent.id,
          rank:0,external_id:"ext-id-0",description:"category-0"})
        await put("productCategoryChild",{name:"category child",
          parent_category_id:fixture.productCategory.id,rank:0,description:"category child"})
        await put("productCategoryChild1",{name:"category child 1",
          parent_category_id:fixture.productCategoryChild.id,rank:1,description:"category child 1"})
        await put("productCategoryChild2",{name:"category child 2",
          parent_category_id:fixture.productCategoryChild.id,rank:2,description:"category child 2"})
      },
      async list(){
        await put("productCategoryParent",{name:"Mens"})
        await put("productCategory",{name:"sweater",external_id:"ext-id-sweater",
          parent_category_id:fixture.productCategoryParent.id,is_internal:true})
        await put("productCategoryChild",{name:"cashmere",parent_category_id:fixture.productCategory.id})
        for(const index of [0,1,2,3]){
          await put("productCategoryChild"+index,{name:"child"+index,
            parent_category_id:fixture.productCategoryChild.id})
        }
      },
      async create(){
        await put("productCategoryParent",{name:"category parent",handle:"category-parent"})
        await put("productCategory",{name:"category",handle:"category",
          parent_category_id:fixture.productCategoryParent.id})
      },
      async remove(){
        await put("productCategoryParent",{name:"category parent",description:"category parent"})
        await put("productCategory",{name:"category-0",parent_category_id:fixture.productCategoryParent.id,
          rank:0,description:"category-0"})
        await put("productCategoryChild",{name:"category child",
          parent_category_id:fixture.productCategory.id,rank:0,description:"category child"})
        await put("productCategoryChild2",{name:"category child 2",
          parent_category_id:fixture.productCategoryChild.id,description:"category child 2"})
        await put("productCategoryChild3",{name:"category child 3",
          parent_category_id:fixture.productCategoryChild.id,description:"category child 3"})
      },
      async update(){
        await put("productCategoryParent",{name:"category parent",description:"category parent"})
        for(const [index,id] of [[0,"productCategory"],[1,"productCategory1"],[2,"productCategory2"]]){
          const name="category-"+index
          await put(id,{name,description:name,rank:index,
            parent_category_id:fixture.productCategoryParent.id})
        }
        await put("productCategoryChild",{name:"category child",
          parent_category_id:fixture.productCategory.id,rank:0,description:"category child"})
        for(const index of [0,1,2,3]){
          const name="category child "+index
          await put("productCategoryChild"+index,{name,description:name,rank:index,
            parent_category_id:fixture.productCategoryChild.id})
        }
      },
      async products(){
        await put("productCategory",{name:"category parent",description:"category parent"})
        const {data}=await api.post("/admin/shipping-profiles",{name:"default",type:"default"},adminHeaders)
        assert.ok(data.shipping_profile?.id,name+" refused the upstream shipping profile body")
        Object.assign(shippingProfile,data.shipping_profile)
      }
    }
    api.interceptors.response.use(response=>{
      if(response.config.method==="post"&&response.config.url==="/admin/products"){
        const id=response.data.product?.id
        if(id) products.push("/admin/products/"+id)
      }
      return response
    })
    beforeEach(async t=>{
      const group=queue.get(t.name)?.shift()
      assert.ok(group,"no pinned beforeEach for "+t.name)
      await cleanup(true)
      await setups[group]()
    })
    afterEach(()=>cleanup(false))
    cases({api,adminHeaders,shippingProfile,...fixture})
  })
}
