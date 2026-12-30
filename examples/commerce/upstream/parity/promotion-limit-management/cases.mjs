import {it as test} from "node:test"
import {expect} from "expect"

const PromotionType = {STANDARD: "standard"}
const PromotionStatus = {ACTIVE: "active"}

export function cases({api,adminHeaders,storeHeaders,promotion,product,region,salesChannel,shippingOption,campaign,campaignPromotion,prepare}) {
  // The original file spreads these blocks over five describes, each with its
  // own beforeEach. One prepare call replays that group's fixture, so the
  // blocks below stay byte-identical to the upstream source.
  let index = 0
  function it(title, body) {
    const ordinal = index++
    test(title, async () => {
      await prepare(ordinal)
      await body()
    })
  }
        it("should create a promotion with a usage limit", async () => {
          const response = await api.post(
            `/admin/promotions`,
            {
              code: "LIMITED_PROMO",
              type: PromotionType.STANDARD,
              status: PromotionStatus.ACTIVE,
              limit: 5,
              application_method: {
                type: "fixed",
                target_type: "items",
                allocation: "across",
                value: 100,
                currency_code: "usd",
              },
            },
            adminHeaders
          )

          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              code: "LIMITED_PROMO",
              limit: 5,
              used: 0,
            })
          )
        })
        it("should create a promotion without a limit (unlimited)", async () => {
          const response = await api.post(
            `/admin/promotions`,
            {
              code: "UNLIMITED_PROMO",
              type: PromotionType.STANDARD,
              status: PromotionStatus.ACTIVE,
              application_method: {
                type: "fixed",
                target_type: "items",
                allocation: "across",
                value: 100,
                currency_code: "usd",
              },
            },
            adminHeaders
          )

          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              code: "UNLIMITED_PROMO",
              limit: null,
              used: 0,
            })
          )
        })
        it("should prevent creating automatic promotion with limit", async () => {
          const response = await api
            .post(
              `/admin/promotions`,
              {
                code: "AUTO_PROMO",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                is_automatic: true,
                limit: 5,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "across",
                  value: 100,
                  currency_code: "usd",
                },
              },
              adminHeaders
            )
            .catch((err) => {
              return err.response
            })

          expect(response.status).toBe(400)
          expect(response.data.message).toContain(
            "Automatic promotions cannot have a usage limit"
          )
        })
        it("should not increment used count when promotion is only added to cart", async () => {
          // Create cart with promotion but don't complete
          const cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          expect(cart.promotions).toHaveLength(1)

          // Check promotion usage was NOT incremented
          const updatedPromotion = (
            await api.get(`/admin/promotions/${promotion.id}`, adminHeaders)
          ).data.promotion

          expect(updatedPromotion.used).toBe(0)
        })
        it("should allow updating limit to higher value", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              limit: 20,
            },
            adminHeaders
          )

          expect(response.data.promotion.limit).toBe(20)
        })
}
