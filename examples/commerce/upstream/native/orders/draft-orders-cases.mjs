import {it, beforeEach} from "node:test"
import {expect} from "expect"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"

// Slice draft-orders: the draft-order item surface that no parity suite pins.
//
// Pinned from integration-tests/http/__tests__/draft-order/admin/draft-order.spec.ts at Medusa
// v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9), in file order:
//   861-971    should not create reservations on draft order edit confirmation
//   973-1062   should update item metadata
//   2448-2463  should not allow adding an out-of-stock variant without allow_backorder
//   2465-2487  should allow adding an out-of-stock variant when allow_backorder is true on the item
//   1580-1606  should keep a promotion already linked to the draft order when it is re-added and
//              the edit is cancelled
//   1608-1619  should not return null promotions when a linked promotion is deleted
//
// parity/draft-order already files 181-194, 198-211, 213-226, 230-239, 243-254, 301-315, 461-470,
// 639-674, 676-733, 1921-1954, 2102-2139 and 2141-2185 of the same spec, so those bodies are out
// of this slice by contract and are not repeated here.
//
// Skipped, with the blocker for each; every range is that body's own lines at the pinned commit.
// - draft-order.spec.ts 256-297  should use the secret key linked user to set created_by -- Market
//   has no secret-key authentication context: admin calls are bearer-only, so the
//   `Authorization: Basic ${apiKey.token}` update in the middle of the body cannot authenticate,
//   and the api-key document has no token to put in it (access/keyadmin.blood:118-131 emits
//   id/title/type/timestamps/sales_channels and no token field). The repo ledger already records
//   this row as MISSING for the same reason (guides/parity/p12_draft/04-declaration-ledger.md:15).
// - draft-order.spec.ts 472-560  should recompute tax lines when the shipping address changes --
//   the 2% US and 5% CA rates come from setupTaxStructure(container.resolve(TAX)) in beforeAll
//   (29-48), and the body reads items[0].tax_lines and items[0].tax_total on the draft, then the
//   same pair on the converted order. Market's conversion taxes with a flat rate rather than a
//   jurisdiction lookup (native/admin/edits/20_drafts.sql:712, recorded PARTIAL at
//   guides/parity/p12_draft/04-declaration-ledger.md:17) and the draft document carries no
//   per-line tax_lines at all, so both halves of the assertion are unreachable rather than
//   different. The reads also ask ?fields=+tax_total,+items.tax_total,+items.tax_lines.rate on a
//   route registered .Empty whenever TRADE_ENGINE is off (operations.blood:1131-1132).
// - draft-order.spec.ts 319-369  should not treat the pending transfer as a draft order edit --
//   opens with getContainer() and files the transfer through
//   container.resolve(ModuleRegistrationName.CUSTOMER).createCustomers and
//   container.resolve(ModuleRegistrationName.ORDER).createOrderChange, because no route creates a
//   pending customer transfer on a draft.
// - draft-order.spec.ts 562-637 and 2489-2529 (reservations on conversion) -- these read
//   GET /admin/reservations after convert-to-order, which reports the reservation rows Market
//   writes through shop.allocate_stock at conversion. Left out so the reservation body ported here
//   (861, which asserts none after an edit) keeps one seeding path; a follow-up run should pair
//   them with the conversion legs.
// - draft-order.spec.ts 1133-1219, 1270-1357, 1385-1536 and 1721-1818 (promotion amounts) -- these
//   four measure discount_total and per-item adjustments on the draft preview, and Market's draft
//   document carries neither key: 20_drafts.sql builds the preview out of items, subtotal,
//   shipping_methods and promo_codes, so every comparison in those bodies is against undefined
//   rather than a wrong number. They also each re-seed their own product under the same local name
//   `product` (1070-1106 at amount 1000, 1222-1269 against a shipping option, 1359-1384 automatic,
//   1622-1720 with product-tag rules), which the two cancellation bodies ported below do not need,
//   since they take only the shared promotion and a code list.
// - draft-order.spec.ts 2310-2343 and 2345-2387 (price list by customer group) -- Market applies
//   base price only on the draft line (native/admin/edits/20_drafts.sql:139, recorded MISSING at
//   guides/parity/p12_draft/04-declaration-ledger.md:33-34), so the price-list amount the bodies
//   compare against is not produced, and the seeding needs a customer group plus a price list the
//   draft path ignores anyway.
// - order/admin/order.spec.ts 96-114  should search orders by custom_display_id -- rewrites the
//   order row with `dbConnection.raw('UPDATE "order" SET custom_display_id = ? WHERE id = ?')`,
//   which is direct database access; Market numbers displays itself and no route sets one.
// - order/admin/order.spec.ts 1061-1121, 1123-1152, 1154-1207 and 1209-1266 (conditional customer
//   creation) -- all four open with getContainer() and resolve the order and customer services:
//   orderService.createOrders mints an order with a title and unit_price and no cart, and
//   customerService.listCustomers supplies the before-and-after customer count that three of the
//   four bodies assert on, while retrieveCustomer supplies the id the response must match. No
//   route creates an order outside a cart and the count is a module-table read.
//
// Deviations Market needs for these six bodies, and what they therefore measure:
//   - The upstream beforeAll (29-178) wires a tax-bearing region, two shipping profiles, a
//     fulfillment set, two service zones, service-zone shipping options at 5 and 10 and a manual
//     provider. None of the six ported bodies adds a shipping method or reads a tax line, so
//     seedGraph files only the region, sales channel, stock location, the two priced products the
//     item legs resolve and the one promotion the cancellation legs link.
//   - Upstream isolates each body with a beforeEach that re-files the inventory items and the
//     product and, at 2441-2445, opens an edit before the two allow_backorder bodies. Market runs
//     one edit ladder per draft row: shop.api_draft_begin rejects with 400 while a change is
//     pending or requested (native/admin/edits/20_drafts.sql:616 and 24-30) and shop.draft_edit
//     rejects with 400 when none is open (20_drafts.sql:39-40), so a single shared draft cannot
//     serve both groups. The hook below replaces that beforeEach by handing each body a draft row
//     of its own in file order, opened, closed or left with a linked promotion as the beforeEach of
//     the describe it sits in left it. Nothing is inserted between the pinned bodies themselves.
//   - The two cancellation bodies sit under the 1541-1578 beforeEach, which files a standard
//     fixed/each promotion, links its code with POST /admin/draft-orders/{id}/edit/promotions and
//     confirms. Market's create takes one fixed allocation per currency
//     (parity/promotions/run.test.mjs:83-96), so seedPromotion sends that shape with the same
//     code and value, and linkPromotion replays the begin, link and confirm legs per body. The
//     bodies then read draftOrder.promotions from ?fields=+promotions.code, which this route answers
//     only while the projection is read (operations.blood:1131-1132 registers it .Empty when
//     admin.TRADE_ENGINE is off); the promotions list itself is derived from the stored promo_codes
//     at native/admin/edits/20_drafts.sql:405-408, so the 1580 body measures that a cancelled edit
//     keeps those codes and 1608 that a deleted promotion leaves an empty list rather than null.
//   - Market's draft line carries the variant name under `title`, never `subtitle`
//     (native/admin/edits/20_drafts.sql:151 and 199), so the 861 and 973 bodies'
//     items.find((i) => i.subtitle === ...) is the gap this slice records; rewriting the projection
//     is not an option under a byte-exact port.
//   - Draft item patches do merge metadata on Market (21_draft_actions.sql:169-171 keeps the
//     earlier keys), which is what the 973 body's retained `initial` expectation asks for.
//   - The 2448 body expects the stock refusal at item-add time with the wording "does not have the
//     required inventory". Market accepts allow_backorder on the line and defers the check to
//     conversion (guides/parity/p12_draft/04-declaration-ledger.md:35-36, PARTIAL), so the status
//     and the message are both open questions here, and 2465 is the accepting half of the same
//     question.
//   - GET /admin/reservations is the read the 861 body counts; Market files reservations at
//     conversion rather than at edit confirmation, so the zero it expects after a confirm is the
//     contract being tested.
//   - Seed failure is contained the way the sibling native slices contain it: a rejected fixture
//     leaves the holders empty so each body reports its own miss rather than breaking the import of
//     orders.test.mjs for every slice.
const [{api, adminHeaders, storeHeaders}] = directories()

// ProductStatus.PUBLISHED as @medusajs/utils spells it at the pinned commit.
const ProductStatus = {PUBLISHED: "published"}

const region = {}
const salesChannel = {}
const stockLocation = {}
const product = {}
const outOfStockProduct = {}
const promotion = {}

// How the body at that position starts, matching the upstream beforeEach of the describe it sits
// in: 861 and 973 open their own edit, 2448 and 2465 arrive to one already open, and 1580 and 1608
// arrive to a confirmed edit that already carries the promotion code.
const FIXTURES = ["closed", "closed", "open", "open", "linked", "linked"]

const testDraftOrder = {}
let cursor = -1

function fill(target, value) {
  if (value) Object.assign(target, value)
}

async function seedPromotion() {
  fill(promotion, (await api.post("/admin/promotions", {
    code: "linked-promo",
    type: "standard",
    status: "active",
    is_automatic: false,
    rules: [],
    application_method: {
      type: "fixed",
      target_type: "items",
      allocation: "each",
      currency_code: "usd",
      value: 100,
      max_quantity: 5,
      target_rules: [],
    },
  }, adminHeaders)).data.promotion)
}

async function seedGraph() {
  fill(region, (await api.post("/admin/regions", {
    name: "Draft orders " + randomUUID().slice(0, 8),
    currency_code: "usd",
    countries: ["US"],
    payment_providers: ["pp_system_default"],
  }, adminHeaders)).data.region)
  fill(salesChannel, (await api.post("/admin/sales-channels",
    {name: "draft-orders " + randomUUID().slice(0, 8)}, adminHeaders)).data.sales_channel)
  fill(stockLocation, (await api.post("/admin/stock-locations",
    {name: "draft test location"}, adminHeaders)).data.stock_location)

  // The 736-859 beforeEach files three sizes; the ported bodies only take L, M and S by title.
  const items = {}
  for (const size of ["large", "medium", "small"]) {
    items[size] = (await api.post("/admin/inventory-items",
      {sku: "shirt-" + size}, adminHeaders)).data.inventory_item
    await api.post(`/admin/inventory-items/${items[size]?.id}/location-levels`,
      {location_id: stockLocation.id, stocked_quantity: 10}, adminHeaders)
  }
  fill(product, (await api.post("/admin/products", {
    title: "Shirt",
    status: ProductStatus.PUBLISHED,
    sales_channels: [{id: salesChannel.id}],
    options: [{title: "size", values: ["large", "medium", "small"]}],
    variants: ["large", "medium", "small"].map((size) => ({
      title: size.charAt(0).toUpperCase() + size.slice(1) + " shirt",
      options: {size},
      manage_inventory: true,
      inventory_items: [{inventory_item_id: items[size]?.id, required_quantity: 1}],
      prices: [{currency_code: "usd", amount: 10}],
    })),
  }, adminHeaders)).data.product)

  // The 2394-2439 beforeEach files a variant whose only location level is stocked at zero.
  const empty = (await api.post("/admin/inventory-items",
    {sku: "out-of-stock-sku"}, adminHeaders)).data.inventory_item
  await api.post(`/admin/inventory-items/${empty?.id}/location-levels`,
    {location_id: stockLocation.id, stocked_quantity: 0}, adminHeaders)
  fill(outOfStockProduct, (await api.post("/admin/products", {
    title: "Out of stock product",
    status: ProductStatus.PUBLISHED,
    sales_channels: [{id: salesChannel.id}],
    options: [{title: "size", values: ["large"]}],
    variants: [{
      title: "L shirt",
      options: {size: "large"},
      manage_inventory: true,
      allow_backorder: false,
      inventory_items: [{inventory_item_id: empty?.id, required_quantity: 1}],
      prices: [{currency_code: "usd", amount: 10}],
    }],
  }, adminHeaders)).data.product)
}

// newDraft mints the draft a body runs against and puts it in the state the beforeEach of its
// describe left it, so the body's own requests land on that state.
async function newDraft(kind) {
  const created = (await api.post("/admin/draft-orders", {
    email: "test@test.com",
    region_id: region.id,
    sales_channel_id: salesChannel.id,
    shipping_address: {
      address_1: "123 Main St",
      city: "Anytown",
      country_code: "US",
      postal_code: "12345",
      first_name: "John",
    },
  }, adminHeaders)).data.draft_order
  if (kind === "linked" && created?.id) {
    await api.post(`/admin/draft-orders/${created.id}/edit`, {}, adminHeaders)
    await api.post(`/admin/draft-orders/${created.id}/edit/promotions`,
      {promo_codes: [promotion.code]}, adminHeaders)
    await api.post(`/admin/draft-orders/${created.id}/edit/confirm`, {}, adminHeaders)
  }
  if (kind === "open" && created?.id) {
    await api.post(`/admin/draft-orders/${created.id}/edit`, {}, adminHeaders)
  }
  return created
}

await seedGraph().catch(() => {})
await seedPromotion().catch(() => {})

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
  beforeEach(async () => {
    cursor += 1
    fill(testDraftOrder, await newDraft(FIXTURES[cursor]).catch(() => {}))
  })
      it("should not create reservations on draft order edit confirmation", async () => {
        let reservations = (await api.get(`/admin/reservations`, adminHeaders))
          .data.reservations

        expect(reservations.length).toBe(0)

        // 1. Create first edit and add items to it
        let edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "L shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "M shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        reservations = (await api.get(`/admin/reservations`, adminHeaders)).data
          .reservations

        expect(reservations.length).toBe(0)

        // Create second edit
        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        // Add item
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              {
                variant_id: product.variants.find((v) => v.title === "S shirt")
                  .id,
                quantity: 1,
              },
            ],
          },
          adminHeaders
        )

        // Remove item
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items/item/${
            edit.items.find((i) => i.subtitle === "M shirt").id
          }`,
          { quantity: 0 },
          adminHeaders
        )

        // Update item
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items/item/${
            edit.items.find((i) => i.subtitle === "L shirt").id
          }`,
          { quantity: 2 },
          adminHeaders
        )

        edit = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )
        ).data.draft_order_preview

        reservations = (await api.get(`/admin/reservations`, adminHeaders)).data
          .reservations

        expect(reservations.length).toBe(0)
      })
      it("should update item metadata", async () => {
        // Create edit
        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        // Add item with initial metadata
        let orderPreview = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            {
              items: [
                {
                  variant_id: product.variants.find(
                    (v) => v.title === "L shirt"
                  ).id,
                  quantity: 1,
                  metadata: { initial: "value", custom_field: "original" },
                },
              ],
            },
            adminHeaders
          )
        ).data.draft_order_preview

        const itemToUpdate = orderPreview.items.find(
          (i) => i.subtitle === "L shirt"
        )
        expect(itemToUpdate.metadata).toEqual({
          initial: "value",
          custom_field: "original",
        })

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit`,
          {},
          adminHeaders
        )

        // Update item with new metadata
        orderPreview = (
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items/item/${itemToUpdate.id}`,
            {
              quantity: 2,
              metadata: { updated: "metadata", custom_field: "modified" },
            },
            adminHeaders
          )
        ).data.draft_order_preview

        const updatedItem = orderPreview.items.find(
          (i) => i.subtitle === "L shirt"
        )
        expect(updatedItem.quantity).toBe(2)
        expect(updatedItem.metadata).toEqual({
          updated: "metadata",
          initial: "value",
          custom_field: "modified",
        })

        await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/confirm`,
          {},
          adminHeaders
        )

        const order = (
          await api.get(
            `/admin/draft-orders/${testDraftOrder.id}`,
            adminHeaders
          )
        ).data.draft_order

        expect(
          order.items.find((i) => i.subtitle === "L shirt").metadata
        ).toEqual({
          updated: "metadata",
          initial: "value",
          custom_field: "modified",
        })
      })
      it("should not allow adding an out-of-stock variant without allow_backorder", async () => {
        const variantId = outOfStockProduct.variants[0].id

        const error = await api
          .post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
            { items: [{ variant_id: variantId, quantity: 1 }] },
            adminHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toBe(400)
        expect(error.response.data.message).toContain(
          "does not have the required inventory"
        )
      })
      it("should allow adding an out-of-stock variant when allow_backorder is true on the item", async () => {
        const variantId = outOfStockProduct.variants[0].id

        const response = await api.post(
          `/admin/draft-orders/${testDraftOrder.id}/edit/items`,
          {
            items: [
              { variant_id: variantId, quantity: 1, allow_backorder: true },
            ],
          },
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.draft_order_preview.items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              variant_id: variantId,
              quantity: 1,
            }),
          ])
        )
      })
        it("should keep a promotion already linked to the draft order when it is re-added and the edit is cancelled", async () => {
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            {},
            adminHeaders
          )
          await api.post(
            `/admin/draft-orders/${testDraftOrder.id}/edit/promotions`,
            { promo_codes: [promotion.code] },
            adminHeaders
          )
          await api.delete(
            `/admin/draft-orders/${testDraftOrder.id}/edit`,
            adminHeaders
          )

          const draftOrder = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=+promotions.code`,
              adminHeaders
            )
          ).data.draft_order

          expect(draftOrder.promotions).toEqual([
            expect.objectContaining({ code: promotion.code }),
          ])
        })
        it("should not return null promotions when a linked promotion is deleted", async () => {
          await api.delete(`/admin/promotions/${promotion.id}`, adminHeaders)

          const draftOrder = (
            await api.get(
              `/admin/draft-orders/${testDraftOrder.id}?fields=+promotions.code`,
              adminHeaders
            )
          ).data.draft_order

          expect(draftOrder.promotions).toEqual([])
        })
}
