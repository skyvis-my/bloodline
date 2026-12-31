import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,storeCreditAccountPayload,storeCreditAccountResponse}) {
      it("should retrieve a store credit account by id", async () => {
        const {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts`,
          storeCreditAccountPayload,
          adminHeaders
        )

        const {
          data: { store_credit_account: storeCreditAccount },
        } = await api.get(
          `/admin/store-credit-accounts/${store_credit_account.id}`,
          adminHeaders
        )

        expect(storeCreditAccount).toEqual(
          expect.objectContaining(storeCreditAccountResponse)
        )
      })
      it("successfully creates a store credit account", async () => {
        const {
          data: { store_credit_account },
        } = await api.post(
          `/admin/store-credit-accounts`,
          storeCreditAccountPayload,
          adminHeaders
        )

        expect(store_credit_account).toEqual(
          expect.objectContaining({
            ...storeCreditAccountResponse,
            id: expect.stringMatching(/^sc_acc_/),
          })
        )
      })
      it("should enforce unique customer_id + currency_code constraint", async () => {
        await api.post(
          `/admin/store-credit-accounts`,
          storeCreditAccountPayload,
          adminHeaders
        )

        const { response } = await api
          .post(`/admin/store-credit-accounts`, storeCreditAccountPayload, adminHeaders)
          .catch((e) => e)

        expect(response.status).toEqual(400)
      })
}
