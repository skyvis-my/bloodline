// Gap probe for product-import.spec.ts 762-810. That declaration is deliberately NOT pinned:
// its body drives batchProductsWorkflow(getContainer()).run(...) from @medusajs/core-flows, an
// in-process workflow no Admin route reproduces, so porting it would mean replacing the call under
// test. See the note in ../catalog-admin/product-import-options-cases.mts.
//
// What the declaration really asserts is portable and is asserted here instead: a global
// (non-exclusive) option title is unique per tenant, a second create that collides reports
// "already exists", and no second option row survives. This file carries no <slice>.ranges.json,
// so ./source-check.mjs and ../check.mjs count nothing from it and it cannot inflate coverage.
//
// The rule is already installed: shop.catalog_option_create raises 'Product option "%" already
// exists.' on a per-tenant advisory lock (native/admin/catalog/options.sql 242-247), the import path
// reaches it (native/admin/catalog/imports.sql:111), and 91_admin.sql:528 maps that SQLSTATE onto the
// 'option-invalid:' prefix for route 980. These two tests therefore assert shipped behavior, and the
// batch and import paths that mint global options from CSV rows take the same rule.
import assert from "node:assert/strict"
import {afterEach, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

describe("native Admin global option titles stay unique", () => {
  // Admin scopes every record by the tenant the bearer identity resolves to, so the collision rule
  // is checked inside this tenant only and never across tenants.
  const listed = async () => {
    const {data} = await api.get("/admin/product-options?title=dedup-color&is_exclusive=false",
      adminHeaders)
    return data.product_options ?? []
  }

  const created = []
  const drop = async () => {
    for (const id of created.splice(0)) {
      await api.delete("/admin/product-options/" + id, adminHeaders).catch(() => {})
    }
  }
  afterEach(drop)

  // 763-769: the pre-existing global "color" option the pinned case installs before it imports.
  const seed = async () => {
    const {data} = await api.post("/admin/product-options",
      {title: "dedup-color", values: ["red", "blue"], is_exclusive: false}, adminHeaders)
    assert.ok(data?.product_option?.id, "native refused the upstream option create body")
    created.push(data.product_option.id)
  }

  it("refuses a second global option with the same title", async () => {
    await seed()
    const outcome = await api.post("/admin/product-options",
      {title: "dedup-color", values: ["green"], is_exclusive: false}, adminHeaders)
      .then((response) => ({status: response.status, data: response.data}),
        (error) => ({status: error.response?.status, data: error.response?.data}))

    assert.equal(outcome.status, 400)
    assert.match(String(outcome.data?.message ?? ""), /already exists/i)
  })

  it("leaves exactly one global option under the title", async () => {
    await seed()
    await api.post("/admin/product-options",
      {title: "dedup-color", values: ["green"], is_exclusive: false}, adminHeaders)
      .catch(() => {})

    const rows = await listed()
    assert.equal(rows.length, 1)
    assert.equal(rows[0].title, "dedup-color")
    assert.equal(rows[0].is_exclusive, false)
  })
})
