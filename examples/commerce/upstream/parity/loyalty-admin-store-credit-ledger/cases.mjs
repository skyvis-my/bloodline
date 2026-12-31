import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,adminUser,account}) {
      it("successfully credits a store credit account", async () => {
        let {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts?fields=*transactions`,
          { currency_code: "usd" },
          adminHeaders
        )

        expect(store_credit_account).toEqual(
          expect.objectContaining({
            customer_id: null,
            currency_code: "usd",
            metadata: null,
            balance: 0,
            credits: 0,
            debits: 0,
            transactions: [],
          })
        )

        store_credit_account = (
          await api.post(
            `/admin/store-credit-accounts/${store_credit_account.id}/credit?fields=*transactions`,
            { amount: 100, note: "Crediting an account 1" },
            adminHeaders
          )
        ).data.store_credit_account

        expect(store_credit_account).toEqual(
          expect.objectContaining({
            customer_id: null,
            currency_code: "usd",
            metadata: null,
            balance: 100,
            credits: 100,
            debits: 0,
            transactions: [
              expect.objectContaining({
                id: expect.stringMatching(/^sc_trx_/),
                amount: 100,
                type: "credit",
                note: "Crediting an account 1",
                reference: "user",
                reference_id: adminUser.id,
              }),
            ],
          })
        )

        store_credit_account = (
          await api.post(
            `/admin/store-credit-accounts/${store_credit_account.id}/credit?fields=*transactions`,
            { amount: 150, note: "Crediting an account 2" },
            adminHeaders
          )
        ).data.store_credit_account

        expect(store_credit_account).toEqual(
          expect.objectContaining({
            customer_id: null,
            currency_code: "usd",
            metadata: null,
            balance: 250,
            credits: 250,
            debits: 0,
            transactions: expect.arrayContaining([
              expect.objectContaining({
                amount: 100,
                note: "Crediting an account 1",
                type: "credit",
                reference: "user",
                reference_id: adminUser.id,
              }),
              expect.objectContaining({
                amount: 150,
                type: "credit",
                note: "Crediting an account 2",
                reference: "user",
                reference_id: adminUser.id,
              }),
            ]),
          })
        )
      })
      it("should list transactions for a store credit account", async () => {
        const {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts`,
          { currency_code: "usd" },
          adminHeaders
        )

        await api.post(
          `/admin/store-credit-accounts/${store_credit_account.id}/credit`,
          { amount: 50, note: "First credit" },
          adminHeaders
        )

        await api.post(
          `/admin/store-credit-accounts/${store_credit_account.id}/credit`,
          { amount: 75, note: "Second credit" },
          adminHeaders
        )

        const { data } = await api.get(
          `/admin/store-credit-accounts/${store_credit_account.id}/transactions`,
          adminHeaders
        )

        expect(data.transactions).toHaveLength(2)
        expect(data).toEqual(
          expect.objectContaining({
            count: 2,
            offset: expect.any(Number),
            limit: expect.any(Number),
          })
        )
        expect(data.transactions).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: expect.stringMatching(/^sc_trx_/),
              amount: 50,
              type: "credit",
              note: "First credit",
            }),
            expect.objectContaining({
              id: expect.stringMatching(/^sc_trx_/),
              amount: 75,
              type: "credit",
              note: "Second credit",
            }),
          ])
        )
      })
      it("should throw an error if the amount is negative", async () => {
        let {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts?fields=*transactions`,
          { currency_code: "usd" },
          adminHeaders
        )

        const { response } = await api
          .post(
            `/admin/store-credit-accounts/${store_credit_account.id}/credit`,
            { amount: -20 },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "Amount must be greater than 0",
          type: "invalid_data",
        })
      })
      it("successfully debits a store credit account", async () => {
        const {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts/${account.id}/debit?fields=*transactions`,
          { amount: 40, note: "Credit issued by mistake" },
          adminHeaders
        )

        expect(store_credit_account).toEqual(
          expect.objectContaining({
            currency_code: "usd",
            balance: 60,
            credits: 100,
            debits: 40,
            transactions: expect.arrayContaining([
              expect.objectContaining({
                id: expect.stringMatching(/^sc_trx_/),
                amount: 40,
                type: "debit",
                note: "Credit issued by mistake",
                reference: "user",
                reference_id: adminUser.id,
              }),
            ]),
          })
        )
      })
      it("should throw an error if the amount is greater than the balance", async () => {
        const { response } = await api
          .post(
            `/admin/store-credit-accounts/${account.id}/debit`,
            { amount: 120 },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "Insufficient balance",
          type: "invalid_data",
        })
      })
      it("should throw an error if the amount is negative", async () => {
        const { response } = await api
          .post(
            `/admin/store-credit-accounts/${account.id}/debit`,
            { amount: -20 },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.data).toEqual({
          message: "Amount must be greater than 0",
          type: "invalid_data",
        })
      })
      it("should throw an error if the store credit account does not exist", async () => {
        const { response } = await api
          .post(
            `/admin/store-credit-accounts/sca_does_not_exist/debit`,
            { amount: 10 },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.status).toEqual(404)
      })
}
