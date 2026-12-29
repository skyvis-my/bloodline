import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,adminUser,createCollection,getCollectionPayments}) {
      it("records the captured payment under the system provider by default", async () => {
        const collection = await createCollection()

        const { data } = await api.post(
          `/admin/payment-collections/${collection.id}/mark-as-paid`,
          { order_id: order.id },
          adminHeaders
        )

        expect(data.payment_collection).toEqual(
          expect.objectContaining({ status: "completed" })
        )

        const payments = await getCollectionPayments(collection.id)
        expect(payments).toEqual([
          expect.objectContaining({
            provider_id: "pp_system_default",
            amount: 100,
          }),
        ])
        expect(payments[0].captured_at).toBeTruthy()
      })
      it("records the captured payment under the provider passed in provider_id", async () => {
        const collection = await createCollection()

        const { data } = await api.post(
          `/admin/payment-collections/${collection.id}/mark-as-paid`,
          { order_id: order.id, provider_id: "pp_system_default_2" },
          adminHeaders
        )

        expect(data.payment_collection).toEqual(
          expect.objectContaining({ status: "completed" })
        )

        const payments = await getCollectionPayments(collection.id)
        expect(payments).toEqual([
          expect.objectContaining({
            provider_id: "pp_system_default_2",
            amount: 100,
          }),
        ])
        expect(payments[0].captured_at).toBeTruthy()
      })
      it("records the acting admin user on the capture", async () => {
        const collection = await createCollection()

        await api.post(
          `/admin/payment-collections/${collection.id}/mark-as-paid`,
          { order_id: order.id },
          adminHeaders
        )

        const payments = await getCollectionPayments(collection.id)
        const { data } = await api.get(
          `/admin/payments/${payments[0].id}?fields=id,*captures`,
          adminHeaders
        )

        expect(data.payment.captures).toEqual([
          expect.objectContaining({ created_by: adminUser.id }),
        ])
      })
}
