import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,customer1,customer2,storeCreditAccountPayload,storeCreditAccountResponse}) {
      it("successfully returns all store credit accounts", async () => {
        const {
          data: { store_credit_accounts },
        } = await api.get(`/admin/store-credit-accounts`, adminHeaders)

        expect(store_credit_accounts).toHaveLength(2)
        expect(store_credit_accounts).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              currency_code: "usd",
              customer_id: customer1.id,
              customer: expect.objectContaining({
                id: customer1.id,
              }),
            }),
            expect.objectContaining({
              currency_code: "usd",
              customer_id: customer2.id,
              customer: expect.objectContaining({
                id: customer2.id,
              }),
            }),
          ])
        )

        const {
          data: { store_credit_accounts: storeCreditAccounts2 },
        } = await api.get(
          `/admin/store-credit-accounts?customer_id=${customer1.id}&currency_code=usd`,
          adminHeaders
        )

        expect(storeCreditAccounts2).toEqual([
          expect.objectContaining({
            currency_code: "usd",
            customer_id: customer1.id,
            customer: expect.objectContaining({
              id: customer1.id,
            }),
          }),
        ])
      })
      it("should throw an error if the store credit account does not exist", async () => {
        const { response } = await api
          .get(`/admin/store-credit-accounts/does-not-exist`, adminHeaders)
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "StoreCreditAccount id not found: does-not-exist",
          type: "not_found",
        })
      })
      it("should throw an error if required params are missing", async () => {
        const { response } = await api
          .post(`/admin/store-credit-accounts`, {}, adminHeaders)
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "Invalid request: Field 'currency_code' is required",
          type: "invalid_data",
        })
      })
}
