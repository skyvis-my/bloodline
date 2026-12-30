import {describe} from "node:test"
import {readFileSync} from "node:fs"
import {directories} from "../currency/currency-fixture.mjs"
import {cases} from "../cases.mjs"
import {collectionWrites} from "../catalog/collection-writes.mjs"
import {cases as currencies} from "../currency/admin-currencies.mjs"

const [{api, adminHeaders}] = directories()
describe("native Admin currencies", () => currencies({api,adminHeaders}))
const storeHeaders = {headers: {Authorization: "Bearer alice"}}
const inputs = JSON.parse(readFileSync(new URL("../fixtures.json",import.meta.url)))
const create = async (resource, body) => (await api.post("/admin/"+resource,body,adminHeaders)).data

// The upstream list assertions start with an empty collection registry.
await api.post("/admin/collections/pcol_pantry/products",{remove:["tea"]},adminHeaders)
await api.delete("/admin/collections/pcol_pantry",adminHeaders)
const types = []
for (const input of inputs.values) {
  await create("product-tags",input)
  types.push((await create("product-types",input)).product_type)
}
const collections = []
for (const input of inputs.collections) collections.push((await create("collections",input)).collection)
const [baseCollection,baseCollection1,baseCollection2] = collections
const tree = {}
for (const [key,{parent,...input}] of Object.entries(inputs.categories)) {
  if (parent) input.parent_category_id = tree[parent].id
  tree[key] = (await create("product-categories",input)).product_category
}
describe("native Store and Admin taxonomy", () => cases({
  api,adminHeaders,storeHeaders,storeHeadersWithCustomer:storeHeaders,type1:types[0],
  baseCollection,baseCollection1,baseCollection2,...tree
}))

const products = []
for (const [id,title] of [["coll-a","test-product"],["coll-b","test-product1"]]) {
  await create("products",{id,title,unit_price:100,stock:1})
  products.push({id,title})
}
let serial = 0
describe("native Admin collection writes", () => collectionWrites({api,adminHeaders,async prepare() {
  const {collection} = await create("collections",{title:"fixture-"+(++serial),external_id:"ext-collection-01"})
  return {collection,products}
}}))
