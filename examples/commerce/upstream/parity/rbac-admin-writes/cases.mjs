import {beforeEach, it} from "node:test"
import assert from "node:assert/strict"
import {expect} from "expect"

// Pinned upstream bodies, sliced by ranges.json from integration-tests/http/__tests__/price-list
// /admin/rbac.spec.ts (115-153, 155-166, 168-193, 195-225) and fulfillment/admin/fulfillment-
// sets-rbac.spec.ts (87-97, 99-110) at Medusa v2.25.6, commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. They are byte-identical to those line ranges: no
// re-indent, no renamed titles, no added or dropped assertions. Everything above the first
// pinned line is locally authored setup, which upstream keeps in the surrounding describe.
//
// The names below are the free variables of those bodies, so the bodies stay untouched. Upstream
// mints one JWT per role through createAdminUser; the native server has no user-creation
// endpoint, so run.test.mjs binds each upstream role to the fixture subject whose seat in
// ../../../native/admin/lane-rbac-admin/00_policy_map.sql carries the same policy set:
// priceListEditorHeaders and creatorHeaders are the role that lacks the price write policies and
// `fulfillment_set:update`, priceEditorHeaders and editorHeaders are the role that holds them
// without `*:*`, and adminHeaders is the account that seeds the graph and reads it back.

// integration-tests/helpers/fixtures.ts, ported without the TypeScript annotations.
const getProductFixture = (overrides) => ({
  title: "Test fixture",
  description: "test-product-description",
  status: "draft",
  images: [{ url: "test-image.png" }, { url: "test-image-2.png" }],
  options: [
    { title: "size", values: ["large", "small"] },
    { title: "color", values: ["green"] },
  ],
  variants: [
    {
      title: "Test variant",
      prices: [
        { currency_code: "usd", amount: 100 },
        { currency_code: "eur", amount: 45 },
        { currency_code: "dkk", amount: 30 },
      ],
      options: { size: "large", color: "green" },
    },
  ],
  ...(overrides ?? {}),
})

const getPricelistFixture = (overrides) => ({
  title: "Winter sales",
  description: "Winter sale. 25% off selected items.",
  type: "sale",
  status: "active",
  starts_at: "2022-07-01T00:00:00.000Z",
  ends_at: "2022-07-31T00:00:00.000Z",
  prices: [],
  ...overrides,
})

export function cases({api, adminHeaders, priceListEditorHeaders, priceEditorHeaders,
  creatorHeaders, editorHeaders}) {
  let product
  let priceList
  let price
  let fulfillmentSetId

  // Upstream rebuilds this graph in `beforeEach` on a snapshot it can restore. Neither lane can
  // roll a request back, so each case gets its own shipping profile, product, price list, price
  // and fulfillment set, and the pinned counts stay exact.
  beforeEach(async () => {
    const shippingProfile = (
      await api.post(
        "/admin/shipping-profiles",
        { name: "Test", type: "default" },
        adminHeaders
      )
    ).data.shipping_profile
    assert.ok(shippingProfile?.id, "seed shipping profile needs an id")

    product = (
      await api.post(
        "/admin/products",
        getProductFixture({
          title: "Test product",
          shipping_profile_id: shippingProfile.id,
        }),
        adminHeaders
      )
    ).data.product
    assert.ok(product?.variants?.length, "seed product needs a variant")

    priceList = (
      await api.post(
        "/admin/price-lists",
        getPricelistFixture({
          title: "Sale",
          prices: [
            {
              amount: 100,
              currency_code: "usd",
              variant_id: product.variants[0].id,
            },
          ],
        }),
        adminHeaders
      )
    ).data.price_list
    assert.ok(priceList?.id, "seed price list needs an id")

    price = (
      await api.get(`/admin/price-lists/${priceList.id}/prices`, adminHeaders)
    ).data.prices[0]
    assert.ok(price?.id, "seed price list needs a price")

    const stockLocation = (
      await api.post(
        "/admin/stock-locations",
        { name: "test location" },
        adminHeaders
      )
    ).data.stock_location
    assert.ok(stockLocation?.id, "seed stock location needs an id")

    fulfillmentSetId = (
      await api.post(
        `/admin/stock-locations/${stockLocation.id}/fulfillment-sets?fields=id,*fulfillment_sets`,
        { name: "Fulfillment Set", type: "shipping" },
        adminHeaders
      )
    ).data.stock_location.fulfillment_sets[0].id
    assert.ok(fulfillmentSetId, "seed fulfillment set needs an id")
  })

  const listPriceListPrices = async () =>
    (
      await api.get(`/admin/price-lists/${priceList.id}/prices`, adminHeaders)
    ).data.prices

  const serviceZone = {
    name: "EU",
    geo_zones: [{ type: "country", country_code: "fr" }],
  }
      it("forbids creating, updating, and deleting prices in batch without the price policies", async () => {
        const batches = [
          {
            create: [
              {
                amount: 1,
                currency_code: "eur",
                variant_id: product.variants[0].id,
              },
            ],
          },
          {
            update: [
              {
                id: price.id,
                amount: 1,
                variant_id: product.variants[0].id,
              },
            ],
          },
          { delete: [price.id] },
        ]

        for (const batch of batches) {
          const error = await api
            .post(
              `/admin/price-lists/${priceList.id}/prices/batch`,
              batch,
              priceListEditorHeaders
            )
            .catch((e) => e)

          expect(error.response?.status).toEqual(403)
        }

        expect(await listPriceListPrices()).toEqual([
          expect.objectContaining({ id: price.id, amount: 100 }),
        ])
      })
      it("forbids removing a product's prices without price:delete", async () => {
        const error = await api
          .post(
            `/admin/price-lists/${priceList.id}/products`,
            { remove: [product.id] },
            priceListEditorHeaders
          )
          .catch((e) => e)

        expect(error.response?.status).toEqual(403)
        expect(await listPriceListPrices()).toHaveLength(1)
      })
      it("forbids creating a price list with prices without price:create", async () => {
        const payload = getPricelistFixture({
          title: "Another sale",
          prices: [
            {
              amount: 1,
              currency_code: "usd",
              variant_id: product.variants[0].id,
            },
          ],
        })

        const error = await api
          .post("/admin/price-lists", payload, priceListEditorHeaders)
          .catch((e) => e)

        expect(error.response?.status).toEqual(403)

        const response = await api.post(
          "/admin/price-lists",
          { ...payload, title: "Sale without prices", prices: [] },
          priceListEditorHeaders
        )

        expect(response.status).toEqual(200)
      })
      it("allows price list price writes with the price policies", async () => {
        const batch = await api.post(
          `/admin/price-lists/${priceList.id}/prices/batch`,
          {
            create: [
              {
                amount: 1,
                currency_code: "eur",
                variant_id: product.variants[0].id,
              },
            ],
            update: [
              {
                id: price.id,
                amount: 50,
                variant_id: product.variants[0].id,
              },
            ],
          },
          priceEditorHeaders
        )
        expect(batch.status).toEqual(200)

        const removed = await api.post(
          `/admin/price-lists/${priceList.id}/products`,
          { remove: [product.id] },
          priceEditorHeaders
        )
        expect(removed.status).toEqual(200)
        expect(await listPriceListPrices()).toHaveLength(0)
      })
      it("forbids adding a service zone without fulfillment_set:update", async () => {
        const error = await api
          .post(
            `/admin/fulfillment-sets/${fulfillmentSetId}/service-zones`,
            serviceZone,
            creatorHeaders
          )
          .catch((e) => e)

        expect(error.response.status).toEqual(403)
      })
      it("allows adding a service zone with fulfillment_set:update", async () => {
        const response = await api.post(
          `/admin/fulfillment-sets/${fulfillmentSetId}/service-zones`,
          serviceZone,
          editorHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.fulfillment_set.service_zones).toEqual([
          expect.objectContaining({ name: "EU" }),
        ])
      })
}
