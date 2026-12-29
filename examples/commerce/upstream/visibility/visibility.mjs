import {it,describe,before,after,afterEach} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {cases as tag} from "./visibility-tag.mjs"
import {cases as type} from "./visibility-type.mjs"
import {cases as category} from "./visibility-category.mjs"
import {cases as collection} from "./visibility-collection.mjs"

export function visibility(name,api,adminHeaders,storeHeaders,fixture) {
  const {retail,wholesale,tags,types,collections} = fixture
  describe(name+" publication", () => {
    const created = []
    let observer
    before(() => {
      observer = api.interceptors.response.use(response => {
        if (response.config.method === "post" && response.config.url === "/admin/products")
          created.push(response.data.product.id)
        return response
      })
    })
    after(() => api.interceptors.response.eject(observer))
    afterEach(async () => {
      for (const id of created.splice(0)) {
        if (name === "Medusa") {
          await api.delete("/admin/products/"+id,adminHeaders)
          continue
        }
        assert.match(id,/^prod_[0-9a-f]{32}$/)
        execFileSync("psql",["-Xq","-v","ON_ERROR_STOP=1"],{input:`
          BEGIN;
          DELETE FROM market.channel_products WHERE tenant='demo' AND product_id='${id}';
          DELETE FROM market.variants WHERE tenant='demo' AND product_id='${id}';
          DELETE FROM market.products WHERE tenant='demo' AND id='${id}';
          COMMIT;`})
      }
    })
    for (const [kind,register] of Object.entries({tag,type,collection,category})) {
      const rows = kind === "type" ? types : tags
      const tag1 = rows.find(row => row.value === "test1")
      const tag2 = rows.find(row => row.value === "test2")
      async function createProduct(title,status,channel=retail,id=tag1.id) {
        const {data} = await api.post("/admin/products",{
          title,status,sales_channels:[{id:channel}],
          ...(kind==="tag" ? {tags:[{id}]} : kind==="type" ? {type_id:id} : {}),
          options:[{title:"size",values:["one"]}],
          variants:[{title:"one",options:{size:"one"},sku:title+"-sku",
            prices:[{currency_code:"usd",amount:10}]}]
        },adminHeaders)
        return data.product
      }
      if (name === "Market" && kind === "category") {
        it("keeps hidden products out of direct reads, search and cart edits", async () => {
          const draft = await createProduct("hidden draft","draft")
          const other = await createProduct("hidden wholesale","published",wholesale)
          const visible = await createProduct("hidden control","published")
          const {data} = await api.post("/store/carts",undefined,storeHeaders)
          for (const product of [draft,other]) {
            await assert.rejects(api.get("/store/products/"+product.id,storeHeaders),
              error => error.response?.status === 404)
            await assert.rejects(api.post("/store/carts/"+data.cart.id+"/line-items",
              {product_id:product.id,quantity:1},storeHeaders),error => error.response?.status === 404)
          }
          const result = await api.get("/store/products?q=hidden",storeHeaders)
          assert.deepEqual(result.data.products.map(p=>p.id),[visible.id])
          await api.get("/store/products/"+visible.id,storeHeaders)
          const listing = "/admin/sales-channels/"+retail+"/products"
          const {data:{channellinks}} = await api.get(listing,adminHeaders)
          await api.post(listing,{products:channellinks.products.filter(id=>id!==visible.id)},adminHeaders)
          await assert.rejects(api.get("/store/products/"+visible.id,storeHeaders),
            error => error.response?.status === 404)
        })
      }
      const linked = (title,status,id) => createProduct(title,status,retail,id)
      async function seed(collectionId) {
        const draft = await createProduct("draft product","draft")
        const published = await createProduct("published product","published")
        const other = await createProduct("wholesale product","published",wholesale)
        if (collectionId) await api.post("/admin/collections/"+collectionId+"/products",
          {add:[draft.id,published.id,other.id]},adminHeaders)
      }
      async function createCategory(input,add) {
        const path = "/admin/product-categories"
        const {data} = await api.post(path,{...input,name:"visibility "+input.name+(input.is_internal ? " internal" : "")},adminHeaders)
        const row = data.product_category ?? data.category
        if (add.length) await api.post(path+"/"+row.id+"/products",{add,remove:[]},adminHeaders)
        return row
      }
      describe(kind,()=>register({api,storeHeaders,adminHeaders,tag1,tag2,
        wholesaleChannel:{id:wholesale},baseCollection:collections[0],seed,
        createProduct,createCategory,createTaggedProduct:linked,createTypedProduct:linked}))
    }
  })
}
