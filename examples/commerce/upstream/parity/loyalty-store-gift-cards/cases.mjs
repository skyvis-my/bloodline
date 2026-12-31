import {it as test} from "node:test"
import {expect} from "expect"

const giftCardPayload = {
  currency_code: "usd",
  value: 1000,
  code: "TEST1",
  line_item_id: "lin_123",
}

export function cases({api, adminHeaders, storeHeaders}) {
  function it(title, body) { test(title, async () => { await body() }) }
      it("should retrieve a gift card by code", async () => {
        const created = (
          await api.post(`/admin/gift-cards`, giftCardPayload, adminHeaders)
        ).data.gift_card

        const {
          data: { gift_card },
        } = await api.get(`/store/gift-cards/${created.code}`, storeHeaders)

        expect(gift_card).toEqual(
          expect.objectContaining({
            id: created.id,
            code: "TEST1",
            currency_code: "usd",
            value: 1000,
          })
        )
      })
      it("should not expose the gift card's purchase reference", async () => {
        const created = (
          await api.post(
            `/admin/gift-cards`,
            {
              ...giftCardPayload,
              reference: "order",
              reference_id: "order_123",
            },
            adminHeaders
          )
        ).data.gift_card

        const {
          data: { gift_card },
        } = await api.get(
          `/store/gift-cards/${created.code}?fields=+reference,+reference_id`,
          storeHeaders
        )

        expect(gift_card.id).toEqual(created.id)
        expect(gift_card).not.toHaveProperty("reference")
        expect(gift_card).not.toHaveProperty("reference_id")
      })
      it("should return not found for an invalid code", async () => {
        const { response } = await api
          .get(`/store/gift-cards/INVALID-CODE`, storeHeaders)
          .catch((e) => e)

        expect(response.status).toBe(404)
        expect(response.data.message).toBe("Gift card not found")
      })
}
