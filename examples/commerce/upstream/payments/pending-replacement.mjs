import {it} from "node:test"
import {expect} from "expect"

export function cases(fixture) {
  const {api,storeHeaders,regionWithProvider}=fixture
  const createPaymentCollection=async()=>(await fixture.createPaymentCollection(regionWithProvider.id)).paymentCollection
  async function initPaymentSession(id,provider_id="pp_system_default"){
    const {data}=await api.post("/store/payment-collections/"+id+"/payment-sessions",{provider_id},storeHeaders)
    return data.payment_collection
  }
      it("replaces a pending session", async () => {
        const paymentCollection = await createPaymentCollection()

        const {
          payment_sessions: [paymentSession],
        } = await initPaymentSession(paymentCollection.id)

        const { payment_sessions } = await initPaymentSession(
          paymentCollection.id
        )

        expect(payment_sessions).toEqual([
          expect.objectContaining({
            id: expect.not.stringMatching(paymentSession.id),
          }),
        ])
      })
}
