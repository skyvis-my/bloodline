import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,giftCardPayload,giftCardResponse}) {
      it("should retrieve a gift card by id", async () => {
        const {
          data: { gift_card: createdGiftCard },
        } = await api.post(`/admin/gift-cards`, giftCardPayload, adminHeaders)

        const {
          data: { gift_card },
        } = await api.get(
          `/admin/gift-cards/${createdGiftCard.id}`,
          adminHeaders
        )

        expect(gift_card).toEqual(expect.objectContaining(giftCardResponse))
      })
      it("successfully creates a gift card", async () => {
        const {
          data: { gift_card },
        } = await api.post(`/admin/gift-cards`, giftCardPayload, adminHeaders)

        expect(gift_card).toEqual(expect.objectContaining(giftCardResponse))
      })
      it("should create a gift card and an anonymous store credit account for the card", async () => {
        const giftCard = (
          await api.post(
            `/admin/gift-cards?fields=*store_credit_account,*store_credit_account.transactions`,
            { ...giftCardPayload },
            adminHeaders
          )
        ).data.gift_card

        expect(giftCard).toEqual(
          expect.objectContaining({
            status: "redeemed",
            value: 1000,
            currency_code: "USD",
            code: "TEST1",
            store_credit_account: expect.objectContaining({
              currency_code: "USD",
              balance: 1000,
              credits: 1000,
              debits: 0,
              transactions: expect.arrayContaining([
                expect.objectContaining({
                  amount: 1000,
                  type: "credit",
                  reference: "gift_card",
                  reference_id: giftCard.id,
                }),
              ]),
            }),
          })
        )
      })
      it("should not allow duplicate codes", async () => {
        await api.post(`/admin/gift-cards`, giftCardPayload, adminHeaders)

        const { response } = await api
          .post(`/admin/gift-cards`, giftCardPayload, adminHeaders)
          .catch((err) => err)

        expect(response.status).toEqual(400)
      })
      it("should update a gift card by id", async () => {
        const {
          data: { gift_card: createdGiftCard },
        } = await api.post(`/admin/gift-cards`, giftCardPayload, adminHeaders)

        const {
          data: { gift_card },
        } = await api.post(
          `/admin/gift-cards/${createdGiftCard.id}`,
          {
            status: "redeemed",
            note: "This is a test note",
          },
          adminHeaders
        )

        expect(gift_card).toEqual(
          expect.objectContaining({
            status: "redeemed",
            note: "This is a test note",
          })
        )
      })
}
