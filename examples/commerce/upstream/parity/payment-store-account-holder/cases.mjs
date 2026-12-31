import {it} from "node:test"
import {expect} from "expect"

// pp_account-holder_test ships no upstream source in this harness, so the account holder read
// and the collection helper are host-supplied. Only the two declarations below are upstream text.
export function cases({api,adminHeaders,storeHeadersWithCustomer,providerId,customer,createPaymentCollection,fetchAccountHolders,getContainer,Modules,ContainerRegistrationKeys}) {
      it("reuses the account holder after a failed init instead of colliding on the unique index", async () => {
        const paymentCollection = await createPaymentCollection()

        // First init fails inside the workflow, after createPaymentAccountHolderStep
        // has created the holder and createRemoteLinkStep has linked it to the
        // customer. The provider rejects the session (data.fail), so the workflow
        // rolls back.
        await expect(
          api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: providerId, data: { fail: true } },
            storeHeadersWithCustomer
          )
        ).rejects.toThrow()

        // The customer link to the holder must survive the rollback
        // (createRemoteLinkStep runs with noCompensation). Without it the holder
        // is orphaned - present in the DB but unreachable through
        // customer.account_holders - so the next init re-creates the same
        // provider customer and collides on the unique (provider_id, external_id).
        const holdersAfterFailure = await fetchAccountHolders()
        expect(holdersAfterFailure).toHaveLength(1)
        expect(holdersAfterFailure[0]).toEqual(
          expect.objectContaining({
            provider_id: providerId,
            external_id: customer.id,
          })
        )

        // Second init succeeds: the linked holder short-circuits the provider
        // create, so there is no insert to collide and no "already exists" error.
        const {
          data: { payment_collection },
        } = await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: providerId },
          storeHeadersWithCustomer
        )

        expect(payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            provider_id: providerId,
            status: "pending",
            amount: 150,
          }),
        ])

        // Still exactly one holder - the orphan was reused, not duplicated.
        const holdersAfterSuccess = await fetchAccountHolders()
        expect(holdersAfterSuccess).toHaveLength(1)
        expect(holdersAfterSuccess[0].id).toBe(holdersAfterFailure[0].id)
      })
      it("replaces an account holder the provider no longer has", async () => {
        // An account holder for another provider customer, as if the database
        // was copied from a setup that uses another provider account.
        const container = getContainer()
        const staleAccountHolder = await container
          .resolve(Modules.PAYMENT)
          .createAccountHolder({
            provider_id: providerId,
            context: { customer: { id: "cus_copied", email: customer.email } },
          })
        await container.resolve(ContainerRegistrationKeys.LINK).create({
          [Modules.CUSTOMER]: { customer_id: customer.id },
          [Modules.PAYMENT]: { account_holder_id: staleAccountHolder.id },
        })

        const paymentCollection = await createPaymentCollection()
        const {
          data: { payment_collection },
        } = await api.post(
          `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
          { provider_id: providerId },
          storeHeadersWithCustomer
        )

        expect(payment_collection.payment_sessions).toEqual([
          expect.objectContaining({
            provider_id: providerId,
            status: "pending",
          }),
        ])
        expect(await fetchAccountHolders()).toEqual([
          expect.objectContaining({
            id: staleAccountHolder.id,
            provider_id: providerId,
            external_id: customer.id,
          }),
        ])
      })
}
