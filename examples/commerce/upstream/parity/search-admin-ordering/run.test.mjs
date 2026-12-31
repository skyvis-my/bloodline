import {describe,before,after,it} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mts"
import {directories} from "../../currency/currency-fixture.mjs"

// p06_search admin: the ordering half of the product-category list contract. The pinned bodies only
// claim that the returned names are sorted by the comparator of the returned names, which any empty
// or single-element answer satisfies, so this runner builds the upstream list fixture and then checks
// the claims the pins were written to protect: that direction reverses a total order, that ordering
// happens before paging, that count reports the matches rather than the page, and that an operator
// read still sees the categories the store read hides.
const path="/admin/product-categories"
const rows=data=>data.product_categories ?? data.categories ?? []
const names=data=>rows(data).map(row=>row.name)
const fold=value=>value.toLowerCase()

for(const {api,name,adminHeaders} of directories()){
  describe(name+" Admin product category ordering",()=>{
    const built=[]
    const list=async query=>(await api.get(path+(query?"?"+query:""),adminHeaders)).data
    // Deepest first: a category with children is refused deletion, so a leftover is a real
    // regression rather than an ordering artifact.
    async function purge(){
      for(let pass=0;pass<8;pass++){
        const found=rows((await api.get(path,adminHeaders).catch(()=>({data:{}}))).data)
        if(!found.length) return
        const depth=row=>{
          const seen=new Set()
          let up=row.parent_category_id ?? row.parent_id ?? null,count=0
          while(up&&!seen.has(up)){
            seen.add(up)
            up=(found.find(entry=>entry.id===up)??{}).parent_category_id ?? null
            count++
          }
          return count
        }
        for(const row of [...found].sort((a,b)=>depth(b)-depth(a))){
          await api.delete(path+"/"+row.id,adminHeaders).catch(()=>{})
        }
      }
      assert.fail(name+" kept product categories that refuse deletion")
    }
    const put=async body=>{
      const {data}=await api.post(path,body,adminHeaders)
      const row=data.product_category ?? data.category
      assert.ok(row?.id,name+" refused "+JSON.stringify(body))
      built.push(row)
      return row
    }
    before(async()=>{
      await purge()
      const parent=await put({name:"Mens"})
      // is_internal is the row a store read cannot see, so the operator ordering has to include it.
      const internal=await put({name:"sweater",external_id:"ext-id-sweater",
        parent_category_id:parent.id,is_internal:true})
      const child=await put({name:"cashmere",parent_category_id:internal.id})
      for(const suffix of ["0","1","2","3"]){
        await put({name:"child"+suffix,parent_category_id:child.id})
      }
    })
    after(async()=>{
      while(built.length) await api.delete(path+"/"+built.pop().id,adminHeaders).catch(()=>{})
      await purge().catch(()=>{})
    })
    cases({api,adminHeaders})

    it("reverses the ascending name order rather than reshuffling it",async()=>{
      const up=await list("order=name")
      const down=await list("order=-name")
      const ascending=names(up),descending=names(down)
      assert.equal(new Set(ascending).size,ascending.length,"fixture carries duplicate names")
      assert.deepEqual([...ascending].reverse(),descending)
      assert.deepEqual([...ascending].sort((a,b)=>fold(a).localeCompare(fold(b))),ascending,
        "name ordering folds case the way the pinned comparator does")
    })

    it("orders before paging and keeps count on the matches instead of the page",async()=>{
      const up=names(await list("order=name"))
      assert.deepEqual(names(await list("order=name&limit=2")),up.slice(0,2))
      assert.deepEqual(names(await list("order=name&limit=2&offset=2")),up.slice(2,4))
      assert.deepEqual(names(await list("order=-name&limit=2")),[...up].reverse().slice(0,2))
      const paged=await list("order=name&limit=2")
      assert.equal(paged.count,up.length,"count followed the page instead of the filters")
      assert.equal(paged.limit,2)
      assert.equal(paged.offset,0)
    })

    it("filters before sorting and hides nothing from the operator",async()=>{
      const everything=rows(await list(""))
      // Both servers match a free-text token against the name or the handle, so the expectation is
      // taken from the same rows the caller can already see instead of from a literal term.
      const term=(names({product_categories:everything})[0]??"").split(" ")[0].slice(0,3)
      assert.ok(term,name+" listed no category to derive a term from")
      const wanted=everything.filter(row=>fold(row.name+" "+(row.handle??"")).includes(fold(term)))
        .map(row=>row.name)
      const found=await list("q="+encodeURIComponent(term)+"&order=name")
      assert.deepEqual(found.count,wanted.length,"count ignored the q filter")
      assert.deepEqual(names(found),[...wanted].sort((a,b)=>a.localeCompare(b)))
      assert.equal(everything.length,built.length,
        "the operator read dropped a category the fixture created, internal or inactive included")
    })

    it("answers the same ordering twice",async()=>{
      assert.deepEqual(names(await list("order=name")),names(await list("order=name")))
      assert.deepEqual(names(await list("order=-name")),names(await list("order=-name")))
    })
  })
}
