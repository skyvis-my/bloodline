// Admin customer deletion and identity-erase bodies, pinned byte for byte to the commit in
// ../../sources.json: integration-tests/http/__tests__/customer/admin/customer.spec.ts, the two
// declarations at lines 515-567 and 569-633. Nothing inside these bodies is edited.
//
// The pinned suite reaches into the auth module with container.resolve(Modules.AUTH) because Jest
// runs inside the Medusa process. Here the server is a separate process, so the runner passes a
// container whose resolve(Modules.AUTH) answers with an observer that reads the same rows the
// module would: public.auth_identity and public.provider_identity, selected by identity id and by
// provider entity_id. It reports what the server stored, never a stand-in shape, and it fails
// loudly if a row it needs is absent.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,storeHeaders,jwt,Modules,container}) {
      it("should delete a customer and its auth identity when the customer is the only associated actor", async () => {
        const email = "test@email.com"
        const registeredCustomerToken = (
          await api.post("/auth/customer/emailpass/register", {
            email,
            password: "password",
          })
        ).data.token

        const customer = (
          await api.post(
            "/store/customers",
            {
              email,
            },
            {
              headers: {
                Authorization: `Bearer ${registeredCustomerToken}`,
                ...storeHeaders.headers,
              },
            }
          )
        ).data.customer

        const { auth_identity_id } = jwt.decode(registeredCustomerToken)
        const authModule: IAuthModuleService = container.resolve(Modules.AUTH)

        const response = await api.delete(
          `/admin/customers/${customer.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual(
          expect.objectContaining({
            id: customer.id,
            deleted: true,
            object: "customer",
          })
        )

        // The customer was the only actor associated with the auth identity, so
        // the whole auth identity should be deleted.
        await expect(
          authModule.retrieveAuthIdentity(auth_identity_id)
        ).rejects.toThrow()

        // And its provider identity should be cascade-deleted along with it.
        const providerIdentities = await authModule.listProviderIdentities({
          entity_id: email,
        })
        expect(providerIdentities).toHaveLength(0)
      })
      it("should keep the auth identity when another non-null actor type is still associated", async () => {
        const email = "test-multi@email.com"
        const registeredCustomerToken = (
          await api.post("/auth/customer/emailpass/register", {
            email,
            password: "password",
          })
        ).data.token

        const customer = (
          await api.post(
            "/store/customers",
            {
              email,
            },
            {
              headers: {
                Authorization: `Bearer ${registeredCustomerToken}`,
                ...storeHeaders.headers,
              },
            }
          )
        ).data.customer

        const { auth_identity_id } = jwt.decode(registeredCustomerToken)
        const authModule: IAuthModuleService = container.resolve(Modules.AUTH)

        // Associate another (non-null) actor type with the same auth identity.
        await authModule.updateAuthIdentities({
          id: auth_identity_id,
          app_metadata: {
            customer_id: customer.id,
            user_id: "user_123",
          },
        })

        const response = await api.delete(
          `/admin/customers/${customer.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)

        // The auth identity must be kept since another actor is still associated.
        const authIdentity =
          await authModule.retrieveAuthIdentity(auth_identity_id)

        expect(authIdentity).toEqual(
          expect.objectContaining({
            id: auth_identity_id,
            app_metadata: expect.objectContaining({
              // The other actor type keeps its value...
              user_id: "user_123",
              // ...while the deleted actor's entry is set to null.
              customer_id: null,
            }),
          })
        )

        // The provider identity should still exist since the auth identity was kept.
        const providerIdentities = await authModule.listProviderIdentities({
          entity_id: email,
        })
        expect(providerIdentities).toHaveLength(1)
      })
}
