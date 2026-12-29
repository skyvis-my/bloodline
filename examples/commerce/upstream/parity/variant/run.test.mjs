import {describe,before,beforeEach,afterEach} from "node:test"
import assert from "node:assert/strict"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Upstream takes a database snapshot in beforeAll and restores it before every case, so each
// case sees an untouched base product. Both servers here keep their rows, so the runner recreates
// that state per case from the pinned request bodies instead of restoring it.
const order=[
  ["read","should return the variants related to the requested product"],
  ["read","should allow searching of variants"],
  ["prices","successfully updates a variant's default prices by changing an existing price (currency_code)"],
  ["prices","successfully updates a variant's prices by adding a new price"],
  ["prices","successfully updates a variant's prices by deleting a price and adding another price"],
  ["create","create a product variant with prices (regional and currency)"],
  ["manage","should update variant to manage_inventory false and unlink inventory items"],
  ["manage","should create an inventory item and link it when manage_inventory is enabled on an existing variant"],
  ["manage","should not create a second inventory item when manage_inventory is enabled again"],
  ["add","should throw an error when required attributes are not passed"],
  ["add","successfully adds inventory item to a variant"],
  ["add","successfully adds inventory item to a variant with a fractional required quantity"],
  ["update","should throw an error when required attributes are not passed"],
  ["update","successfully updates an inventory item link to a variant"],
  ["delete","successfully deletes an inventory item link from a variant"],
  ["batch","successfully creates, updates and deletes an inventory item link from a variant"]
]

// integration-tests/helpers/fixtures.ts getProductFixture, pinned to the upstream commit. The
// ported bodies call it directly, so the whole default body is sent, not a substitute shape.
const getProductFixture=(overrides)=>({
  title:"Test fixture",
  description:"test-product-description",
  status:"draft",
  images:[{url:"test-image.png"},{url:"test-image-2.png"}],
  options:[{title:"size",values:["large","small"]},{title:"color",values:["green"]}],
  variants:[{
    title:"Test variant",
    prices:[
      {currency_code:"usd",amount:100},
      {currency_code:"eur",amount:45},
      {currency_code:"dkk",amount:30},
    ],
    options:{size:"large",color:"green"},
  }],
  ...overrides,
})

for (const {api,name,adminHeaders} of directories()) {
  describe(name+" Admin product variants", () => {
    const baseProduct={},shippingProfile={},inventoryItem={},inventoryProduct={}
    const inventoryVariant1={},inventoryVariant2={},inventoryVariant3={}
    const inventoryItemToCreate={},inventoryItemToUpdate={},inventoryItemToDelete={}
    const products=[],items=[]
    const queue=new Map()
    for (const [group,title] of order) queue.set(title,[...(queue.get(title)??[]),group])
    const empty=row=>{
      for (const key of Object.keys(row)) delete row[key]
    }
    // Each setup sends the pinned upstream body, so a server that refuses it fails the case
    // instead of being fed a substitute shape.
    const create=async (path,body,target)=>{
      const {data}=await api.post(path,body,adminHeaders)
      const row=data.product ?? data.shipping_profile ?? data.inventory_item
      assert.ok(row?.id,name+" refused "+JSON.stringify(body))
      if (target) { empty(target);Object.assign(target,row) }
      return row
    }
    const link=(variant,item,quantity)=>api.post(
      `/admin/products/${baseProduct.id}/variants/${variant}/inventory-items`,
      {inventory_item_id:item.id,required_quantity:quantity},adminHeaders)
    // Upstream beforeAll: getProductFixture with the row's title and shipping profile overrides.
    const base=()=>create("/admin/products",
      getProductFixture({title:"Base product",shipping_profile_id:shippingProfile.id}),baseProduct)
    // Upstream links an item onto the base variant in these two groups' beforeEach bodies, and
    // the pinned cases keep reading that same product.
    const linkItem=async()=>{
      await base()
      const variant=baseProduct.variants?.[0]?.id
      assert.ok(variant,name+" refused the upstream base product variants")
      await create("/admin/inventory-items",{sku:"12345"},inventoryItem)
      await link(variant,inventoryItem,5)
    }
    // The manage_inventory group builds its own product, so it does not need the base one.
    const setups={
      read:base,prices:base,create:base,add:base,async manage(){},
      update:linkItem,delete:linkItem,
      async batch(){
        await base()
        const product=await create("/admin/products",{
          title:"product 1",
          shipping_profile_id:shippingProfile.id,
          options:[{title:"size",values:["large","medium","small"]}],
          variants:[
            {title:"variant 1",prices:[{currency_code:"usd",amount:100}],options:{size:"large"}},
            {title:"variant 2",prices:[{currency_code:"usd",amount:100}],options:{size:"small"}},
            {title:"variant 3",prices:[{currency_code:"usd",amount:100}],options:{size:"medium"}}
          ]
        },inventoryProduct)
        for (const [index,variant] of [[0,inventoryVariant1],[1,inventoryVariant2],[2,inventoryVariant3]]) {
          assert.ok(product.variants?.[index]?.id,name+" refused the upstream batch product variants")
          empty(variant)
          Object.assign(variant,product.variants[index])
        }
        await create("/admin/inventory-items",{sku:"to-create"},inventoryItemToCreate)
        await create("/admin/inventory-items",{sku:"to-update"},inventoryItemToUpdate)
        await create("/admin/inventory-items",{sku:"to-delete"},inventoryItemToDelete)
        await link(inventoryVariant1.id,inventoryItemToUpdate,5)
        await link(inventoryVariant2.id,inventoryItemToDelete,10)
      }
    }
    api.interceptors.response.use(response=>{
      if (response.config.method!=="post") return response
      if (response.config.url==="/admin/products") {
        const id=response.data.product?.id
        if (id) products.push("/admin/products/"+id)
      }
      if (response.config.url==="/admin/inventory-items") {
        const id=response.data.inventory_item?.id
        if (id) items.push("/admin/inventory-items/"+id)
      }
      return response
    })
    // Upstream's beforeAll also creates a region; no ported case reads it (the region price and
    // calculated-price bodies stay upstream-skipped), so only the profile is recreated here.
    before(async()=>{
      await create("/admin/shipping-profiles",{name:"default",type:"default"},shippingProfile)
    })
    beforeEach(async t=>{
      const group=queue.get(t.name)?.shift()
      assert.ok(group,"no pinned beforeEach for "+t.name)
      await cleanup()
      await setups[group]()
    })
    afterEach(()=>cleanup())
    async function cleanup(){
      while (products.length) await api.delete(products.pop(),adminHeaders).catch(()=>{})
      while (items.length) await api.delete(items.pop(),adminHeaders).catch(()=>{})
    }
    cases({api,adminHeaders,baseProduct,shippingProfile,inventoryItem,inventoryProduct,
      inventoryVariant1,inventoryVariant2,inventoryVariant3,inventoryItemToCreate,
      inventoryItemToUpdate,inventoryItemToDelete,getProductFixture})
  })
}
