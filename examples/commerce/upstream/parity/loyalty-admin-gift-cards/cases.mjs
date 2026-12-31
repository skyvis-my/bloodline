import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,giftCardPayload}) {
      it("successfully returns all gift cards", async () => {
        const {
          data: { gift_cards: giftCards },
        } = await api.get(`/admin/gift-cards`, adminHeaders)

        expect(giftCards).toEqual([expect.objectContaining({ code: "TEST1" })])
      })
      it("should throw an error if the gift card does not exist", async () => {
        const { response } = await api
          .get(`/admin/gift-cards/does-not-exist`, adminHeaders)
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "GiftCard id not found: does-not-exist",
          type: "not_found",
        })
      })
      it("should auto-generate a code with the default GIFT prefix and 4 sections", async () => {
        const {
          data: { gift_card },
        } = await api.post(
          `/admin/gift-cards`,
          { currency_code: "USD", value: 500 },
          adminHeaders
        )

        const parts = gift_card.code.split("-")
        expect(parts[0]).toBe("GIFT")
        expect(parts.length - 1).toBe(4)
        parts.slice(1).forEach((section) => expect(section).toHaveLength(4))
      })
      it("should throw an error if the gift card does not exist", async () => {
        const { response } = await api
          .post(
            `/admin/gift-cards/does-not-exist`,
            {
              status: "redeemed",
              note: "This is a test note",
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "GiftCard id not found: does-not-exist",
          type: "not_found",
        })
      })
}
