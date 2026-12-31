// Candidate Store signup bodies for lane p15_customer, scope store.
// Copied unchanged from Medusa v2.25.6 at the commit recorded in ../../sources.json,
// at the inclusive line ranges in ./ranges.json. ../check.mjs compares everything from
// the first declaration to end of file against that pinned text, so no body may be edited
// here; behavioural notes belong in ./run.test.mjs.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, storeHeaders}) {
      it("should successfully create a customer with an identity", async () => {
        const signup = await api.post("/auth/customer/emailpass/register", {
          email: "newcustomer@medusa.js",
          password: "secret_password",
        })

        expect(signup.status).toEqual(200)
        expect(signup.data).toEqual({ token: expect.any(String) })

        const customer = await api.post(
          "/store/customers",
          {
            email: "newcustomer@medusa.js",
            first_name: "John",
            last_name: "Doe",
            metadata: {
              loyalty_level: "gold",
              preferences: {
                newsletter: true,
              },
            },
          },
          {
            headers: {
              authorization: `Bearer ${signup.data.token}`,
              ...storeHeaders.headers,
            },
          }
        )

        expect(customer.status).toEqual(200)
        expect(customer.data).toEqual({
          customer: expect.objectContaining({
            email: "newcustomer@medusa.js",
            first_name: "John",
            last_name: "Doe",
            has_account: true,
            metadata: {
              loyalty_level: "gold",
              preferences: {
                newsletter: true,
              },
            },
          }),
        })
      })
        it("should fail when no publishable key is passed in the header", async () => {
          const { response } = await api
            .post(
              "/store/customers",
              {
                email: "newcustomer@medusa.js",
                first_name: "John",
                last_name: "Doe",
              },
              {
                headers: {},
              }
            )
            .catch((e) => e)

          expect(response.data).toEqual({
            message:
              "Publishable API key required in the request header: x-publishable-api-key. You can manage your keys in settings in the dashboard.",
            type: "not_allowed",
          })
        })
        it("should fail when publishable keys are invalid", async () => {
          const { response } = await api
            .post(
              "/store/customers",
              {
                email: "newcustomer@medusa.js",
                first_name: "John",
                last_name: "Doe",
              },
              {
                headers: {
                  "x-publishable-api-key": ["test1", "test2"],
                },
              }
            )
            .catch((e) => e)

          expect(response.data).toEqual({
            message:
              "A valid publishable key is required to proceed with the request",
            type: "not_allowed",
          })
        })
}
