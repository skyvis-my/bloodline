import {it} from "node:test"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Slice exchanges: the Admin exchange lifecycle that no parity suite pins.
//
// Pinned from integration-tests/http/__tests__/exchanges/exchanges.spec.ts at Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9), ranges recorded in exchanges.ranges.json.
// Every body below is byte-identical to that text; the work the spec's beforeAll and its two
// beforeEach hooks did runs over HTTP in the fixture below, which is awaited while the module
// loads so the bodies register synchronously. Market routes the whole surface the ported bodies
// spend (operations.blood:1127 ExchangesCreate; :811-869 .ExchangeRequest, .ExchangeCancel,
// .ExchangeInboundItemsAdd, .ExchangeInboundItemsRemove, .ExchangeInboundShippingMethodAdd,
// .ExchangeOutboundItemsAdd, .ExchangeOutboundItemsRemove, .ExchangeOutboundShippingMethodAdd;
// :583-599 ReturnReceive, .ReturnConfirm, .ReturnReceiveItemsAdd; :941 GetOrdersIdPreview;
// :1049 ReasonsCreate; :699 PostShippingOptions).
//
// Ported, in pinned order:
//   500-587    test full exchange flow
//   589-658    should fail to add inbound shipping when the option has no price in the order's currency
//   896-942    should remove outbound shipping method when outbound items are completely removed
//   944-990    should remove inbound shipping method when inbound items are completely removed
//
// Skipped, with the blocker each one carries:
// - exchanges.spec.ts:660-832 — the body closes on GET /admin/exchanges with
//   expect(result).toHaveLength(2) and indexes result[0], which only holds when the database
//   contains exactly the two exchanges the case just created. Upstream reaches that state through
//   the dbUtils.snapshot() at the end of its beforeAll, restoring the database ahead of every
//   case; no HTTP request rewinds Market's shared database, and the exchanges the bodies above
//   and this fixture leave behind are still listed, so both the count and the indexing miss. The
//   same route answers without the +metadata,*additional_items selection the list carries, which
//   the toHaveLength(1) on additional_items reads.
// - exchanges.spec.ts:1128-1301 — the beforeEach at lines 993-1126 seeds the case through
//   container.resolve(Modules.PROMOTION), container.resolve(Modules.ORDER) and
//   ContainerRegistrationKeys.LINK, mints the order with orderModule.createOrders under a
//   caller-chosen line id "item-1", then files the discount and the tax line with
//   createOrderLineItemAdjustments and createOrderLineItemTaxLines and links the promotion with
//   remoteLink.create. No Admin route writes an adjustment or a line tax line against an id the
//   caller picks, so the carry-over arithmetic this body asserts is unreachable over HTTP.
// - exchanges.spec.ts:1303-1495 — same beforeEach, and the body itself reads
//   appliedPromotion.code!, a TypeScript non-null assertion.
// - exchanges.spec.ts:1497-1668 — same beforeEach, plus getContainer().resolve(Modules.PROMOTION)
//   and promotionModule.updatePromotions inside the body over a // @ts-ignore line.
//
// The secondary target, exchanges/exchange-translation.spec.ts, ports no body either: all five of
// its cases (421-500, 502-581, 585-673, 675-763, 765-853) filter the preview with an arrow typed
// `(item: any)` or `(sm: any)` on their own lines, and the beforeAll spanning lines 38-371 seeds
// the product, variant, shipping-option and return-reason translations through
// appContainer.resolve(Modules.TRANSLATION) after setupTaxStructure, mints the publishable key
// through generatePublishableKey and reads dbUtils.snapshot() at the end, while the order each
// case spends comes from createOrderFromCart(locale) carrying an order locale. The annotations
// cannot survive a byte-exact JS copy and no Admin route files a translation against a caller
// chosen id for this fixture, so the group belongs in a follow-up suite of its own.
//
// Deviations Market needs, and where its semantics may differ from Medusa:
//   - The beforeAll mints the order with container.resolve(Modules.ORDER).createOrders: two units
//     at unit_price 25 plus one shipping method of amount 10 carrying a 10 % tax line, which is
//     where the total 61 comes from. orders-seed.mjs checks the same cart out over Store HTTP
//     instead (quote, payment collection, completion with Idempotency-Key and a quoted
//     If-Match version, then shipment and delivery), so the totals the two exchange bodies compare
//     (61 before, 112 after the outbound leg, 62 after receiving it) follow Market's own quote,
//     shipping and tax arithmetic rather than the pinned snapshot's.
//   - setupTaxStructure(container.resolve(Modules.TAX)) is left out. The parity rma-flows run
//     files the same tax regions through POST /admin/tax-regions and shows Market answering from
//     the rate compiled into the demo storefront instead, so the requests move none of the totals
//     above and only add load.
//   - The inventory seeding, remote links and the initial reservation the beforeAll builds have
//     no HTTP counterpart here; Market's checkout takes a variant with manage_inventory off, which
//     is what parity/order-cancel-completed and parity/rma-flows use for the same reason.
//   - Market registers a shipping option as a flat amount per country and currency and reads none
//     of provider_id, price_type, service_zone_id, the option type or the is_return rules, so the
//     two options the fixture needs are filed with the short body (see the rma-flows notes). Body
//     589 is the one ported case that posts the full pinned payload, and reading it is the point:
//     Market's insert keys an option on {id, name, country, currency, amount}
//     (migrations/99/99_wave60_44.sql:254), so prices: [], provider_id, service_zone_id and the
//     rules are fields that row never reads, and the wording "does not have a price for this order"
//     appears nowhere under examples/commerce, which leaves the expected 400 and the name it
//     interpolates unresolved. The second half is better supported: custom_amount is an allowed key
//     on the inbound shipping-method action and becomes the line amount
//     (migrations/80-89/83_orderactions.sql:265-281), so amount 5 on order_preview is a real claim
//     about the unit Market keeps there.
//   - The two removal bodies sit behind a beforeEach that minted a fresh exchange per case.
//     node:test has no hook between two byte-identical bodies, so the fixture creates the one
//     exchange above and both bodies share it. Each removes only its own leg, so the inbound half
//     is still present when the second body counts it; an order carrying three open changes at
//     once (this one, plus the two the earlier bodies request) is where Market's order-change
//     rules may refuse a case that Medusa would pass.
const shippingProviderId = "manual_test-provider"
// RuleOperator.EQ as @medusajs/utils names it at the pinned commit.
const RuleOperator = {EQ: "eq"}

// directories()[0] is the same Market client the runner passes to the cases below; the fixture is
// built while the module loads so every body registers synchronously inside the describe.
const [{api, adminHeaders, storeHeaders}] = directories()

async function seedExchangeFixture() {
  const admin = async (path, body) => (await api.post("/admin/" + path, body, adminHeaders)).data

  // The pinned order: two units of a 25-dollar variant, checked out and fulfilled.
  const {salesChannel, order} = await checkoutOrder({api, adminHeaders, storeHeaders,
    quantity: 2, price: 25})

  const {shipping_profile: shippingProfile} = await admin("shipping-profiles",
    {name: "Test", type: "default"})

  let location = (await admin("stock-locations", {name: "Test location"})).stock_location
  // Market files a set under its own shipping type and answers with the location it hangs off.
  location = (await api.post("/admin/stock-locations/" + location.id +
    "/fulfillment-sets?fields=*fulfillment_sets", {name: "Test", type: "shipping"},
    adminHeaders)).data.stock_location
  const {fulfillment_set: fulfillmentSet} = await admin(
    "fulfillment-sets/" + location.fulfillment_sets[0].id + "/service-zones",
    {name: "Test", geo_zones: [{type: "country", country_code: "us"}]})

  // Market takes value as an identifier and mints the id itself: the checks in
  // native/admin/orders/reasons.blood answer 400 for a dashed value and a blank label and 409 for
  // a repeat, so the pinned "return-reason-test" becomes an underscore value here and a replayed
  // run reads the row the first run filed instead of failing the fixture.
  async function seedReturnReason() {
    const asked = {value: "return_reason_test", label: "Test return reason", description: ""}
    const created = await admin("return-reasons", asked).catch(() => null)
    if (created?.return_reason?.id) return created.return_reason
    const listed = await api.get("/admin/return-reasons", adminHeaders).then((r) => r.data)
    return (listed.return_reasons ?? []).find((reason) => reason.value === asked.value) ?? asked
  }
  const returnReason = await seedReturnReason()

  // The two extra products the outbound legs of an exchange need, priced as upstream prices them
  // apart: 123456.12 is the long decimal the pinned variant carries, shortened to the two
  // fractional digits a money column keeps.
  const {product: productExtra} = await admin("products", {
    title: "Extra product", status: "published",
    sales_channels: [{id: salesChannel.id}],
    options: [{title: "size", values: ["large", "small"]}],
    variants: [{title: "my variant", sku: "exchanges-variant-sku", options: {size: "large"},
      manage_inventory: false, prices: [{currency_code: "usd", amount: 123456.12}]}],
  })
  const {product: productExtra2} = await admin("products", {
    title: "Extra product 2, same price", status: "published",
    sales_channels: [{id: salesChannel.id}],
    options: [{title: "size", values: ["large", "small"]}],
    variants: [{title: "my variant 2", sku: "exchanges-variant-sku-2", options: {size: "large"},
      manage_inventory: false, prices: [{currency_code: "usd", amount: 25}]}],
  })

  // A fixed id keeps the two legs addressable across runs, so a 409 on a row an earlier run filed
  // reads that row back rather than stopping the fixture.
  async function shippingOption(payload) {
    const created = await admin("shipping-options", payload).catch(() => null)
    if (created?.shipping_option?.id) return created.shipping_option
    const read = await api.get("/admin/shipping-options/" + payload.id, adminHeaders)
      .then((response) => response.data).catch(() => ({}))
    return read.shipping_option ?? read.shipping_options?.[0] ?? payload
  }
  const returnShippingOption = await shippingOption(
    {id: "exchanges-return", name: "Return shipping", country: "us", currency: "usd",
      amount: 1000})
  const outboundShippingOption = await shippingOption(
    {id: "exchanges-outbound", name: "Oubound shipping", country: "us", currency: "usd",
      amount: 20})

  // The beforeEach at lines 838-894, once: an exchange on the checked-out order holding two
  // inbound units with return shipping and two outbound units with outbound shipping.
  const exchange = (await admin("exchanges", {order_id: order.id, description: "Test"})).exchange
  const item = order.items[0]
  await admin("exchanges/" + exchange.id + "/inbound/items",
    {items: [{id: item.id, reason_id: returnReason.id, quantity: 2}]})
  await admin("exchanges/" + exchange.id + "/inbound/shipping-method",
    {shipping_option_id: returnShippingOption.id})
  await admin("exchanges/" + exchange.id + "/outbound/items",
    {items: [{variant_id: productExtra.variants[0].id, quantity: 2}]})
  await admin("exchanges/" + exchange.id + "/outbound/shipping-method",
    {shipping_option_id: outboundShippingOption.id})

  return {order, exchange, returnReason, productExtra, productExtra2, returnShippingOption,
    outboundShippingOption, fulfillmentSet, shippingProfile}
}

// A fixture that cannot be built leaves the holders empty and says so, rather than throwing at
// import time and taking the other slices of orders.test.mjs down with it.
const fixture = await seedExchangeFixture().catch((error) => {
  console.error("exchanges fixture seeding failed: " + (error?.response?.status ?? "") + " " +
    (error?.response?.data?.message ?? error?.message ?? error))
  return {}
})

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
  // Only the names the four ported bodies read; the two shipping options and the first extra
  // product stay in the fixture, where the exchange legs above spend them.
  const {order, exchange, returnReason, productExtra2, fulfillmentSet, shippingProfile} = fixture
      it("test full exchange flow", async () => {
        const orderBefore = (
          await api.get(`/admin/orders/${order.id}`, adminHeaders)
        ).data.order

        let result = await api.post(
          "/admin/exchanges",
          {
            order_id: order.id,
            description: "Test",
          },
          adminHeaders
        )

        expect(result.data.exchange.created_by).toEqual(expect.any(String))

        const exchangeId = result.data.exchange.id

        const item = order.items[0]

        result = await api.post(
          `/admin/exchanges/${exchangeId}/inbound/items`,
          {
            items: [
              {
                id: item.id,
                reason_id: returnReason.id,
                quantity: 2,
              },
            ],
          },
          adminHeaders
        )

        // New Item
        result = await api.post(
          `/admin/exchanges/${exchangeId}/outbound/items`,
          {
            items: [
              {
                variant_id: productExtra2.variants[0].id,
                quantity: 2,
              },
            ],
          },
          adminHeaders
        )

        result = await api.post(
          `/admin/exchanges/${exchangeId}/request`,
          {},
          adminHeaders
        )
        const returnId = result.data.exchange.return_id

        result = (await api.get(`/admin/orders/${order.id}`, adminHeaders)).data
          .order

        expect(orderBefore.total).toBe(61)
        expect(result.total).toBe(112)

        // receive return
        await api.post(`/admin/returns/${returnId}/receive`, {}, adminHeaders)
        await api.post(
          `/admin/returns/${returnId}/receive-items`,
          {
            items: [
              {
                id: item.id,
                quantity: 2,
              },
            ],
          },
          adminHeaders
        )

        await api.post(
          `/admin/returns/${returnId}/receive/confirm`,
          {},
          adminHeaders
        )

        result = (await api.get(`/admin/orders/${order.id}`, adminHeaders)).data
          .order

        expect(orderBefore.total).toBe(61)
        expect(result.total).toBe(62) // +1 is from taxes of the new item
      })
      it("should fail to add inbound shipping when the option has no price in the order's currency", async () => {
        const unpricedOption = (
          await api.post(
            "/admin/shipping-options",
            {
              name: "Unpriced return shipping",
              service_zone_id: fulfillmentSet.service_zones[0].id,
              shipping_profile_id: shippingProfile.id,
              provider_id: shippingProviderId,
              price_type: "flat",
              type: {
                label: "Test type",
                description: "Test description",
                code: "test-code",
              },
              prices: [],
              rules: [
                {
                  operator: RuleOperator.EQ,
                  attribute: "is_return",
                  value: "true",
                },
              ],
            },
            adminHeaders
          )
        ).data.shipping_option

        const exchangeId = (
          await api.post(
            "/admin/exchanges",
            { order_id: order.id },
            adminHeaders
          )
        ).data.exchange.id

        await api.post(
          `/admin/exchanges/${exchangeId}/inbound/items`,
          { items: [{ id: order.items[0].id, quantity: 1 }] },
          adminHeaders
        )

        const { response } = await api
          .post(
            `/admin/exchanges/${exchangeId}/inbound/shipping-method`,
            { shipping_option_id: unpricedOption.id },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.status).toBe(400)
        expect(response.data.message).toBe(
          `Shipping option ${unpricedOption.name} does not have a price for this order`
        )

        const { data } = await api.post(
          `/admin/exchanges/${exchangeId}/inbound/shipping-method`,
          { shipping_option_id: unpricedOption.id, custom_amount: 5 },
          adminHeaders
        )

        expect(data.order_preview.shipping_methods).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              shipping_option_id: unpricedOption.id,
              amount: 5,
            }),
          ])
        )
      })
        it("should remove outbound shipping method when outbound items are completely removed", async () => {
          orderPreview = (
            await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
          ).data.order

          const exchangeItems = orderPreview.items.filter(
            (item) =>
              !!item.actions?.find((action) => action.action === "ITEM_ADD")
          )

          const exchangeShippingMethods = orderPreview.shipping_methods.filter(
            (item) =>
              !!item.actions?.find(
                (action) =>
                  action.action === "SHIPPING_ADD" && !action.return_id
              )
          )

          expect(exchangeItems).toHaveLength(1)
          expect(exchangeShippingMethods).toHaveLength(1)

          await api.delete(
            `/admin/exchanges/${exchange.id}/outbound/items/${exchangeItems[0].actions[0].id}`,
            adminHeaders
          )

          orderPreview = (
            await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
          ).data.order

          const updatedExchangeItems = orderPreview.items.filter(
            (item) =>
              !!item.actions?.find((action) => action.action === "ITEM_ADD")
          )

          const updatedClaimShippingMethods =
            orderPreview.shipping_methods.filter(
              (item) =>
                !!item.actions?.find(
                  (action) =>
                    action.action === "SHIPPING_ADD" && !action.return_id
                )
            )

          expect(updatedExchangeItems).toHaveLength(0)
          expect(updatedClaimShippingMethods).toHaveLength(0)
        })
        it("should remove inbound shipping method when inbound items are completely removed", async () => {
          orderPreview = (
            await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
          ).data.order

          const exchangeItems = orderPreview.items.filter(
            (item) =>
              !!item.actions?.find((action) => action.action === "RETURN_ITEM")
          )

          const exchangeShippingMethods = orderPreview.shipping_methods.filter(
            (item) =>
              !!item.actions?.find(
                (action) =>
                  action.action === "SHIPPING_ADD" && !!action.return_id
              )
          )

          expect(exchangeItems).toHaveLength(1)
          expect(exchangeShippingMethods).toHaveLength(1)

          await api.delete(
            `/admin/exchanges/${exchange.id}/inbound/items/${exchangeItems[0].actions[0].id}`,
            adminHeaders
          )

          orderPreview = (
            await api.get(`/admin/orders/${order.id}/preview`, adminHeaders)
          ).data.order

          const updatedExchangeItems = orderPreview.items.filter(
            (item) =>
              !!item.actions?.find((action) => action.action === "RETURN_ITEM")
          )

          const updatedClaimShippingMethods =
            orderPreview.shipping_methods.filter(
              (item) =>
                !!item.actions?.find(
                  (action) =>
                    action.action === "SHIPPING_ADD" && !!action.return_id
                )
            )

          expect(updatedExchangeItems).toHaveLength(0)
          expect(updatedClaimShippingMethods).toHaveLength(0)
        })
}
