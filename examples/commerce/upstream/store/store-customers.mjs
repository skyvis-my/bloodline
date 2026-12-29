import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,createAuthenticatedCustomer}) {
      it("should fails to create a customer without an identity", async () => {
        const customer = await api
          .post(
            "/store/customers",
            {
              email: "newcustomer@medusa.js",
              first_name: "John",
              last_name: "Doe",
            },
            storeHeaders
          )
          .catch((e) => e)

        expect(customer.response.status).toEqual(401)
      })
      it("should successfully update a customer", async () => {
        const { customer, jwt } = await createAuthenticatedCustomer(
          api,
          storeHeaders
        )

        const response = await api.post(
          `/store/customers/me`,
          {
            first_name: "John2",
            last_name: "Doe2",
          },
          {
            headers: {
              authorization: `Bearer ${jwt}`,
              ...storeHeaders.headers,
            },
          }
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          customer: expect.objectContaining({
            id: customer.id,
            first_name: "John2",
            last_name: "Doe2",
            email: "tony@start.com",
          }),
        })
      })
}
