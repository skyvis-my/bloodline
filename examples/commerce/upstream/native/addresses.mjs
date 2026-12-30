import {it} from "node:test"
import {expect} from "expect"

export function cases({api, storeHeaders, createAuthenticatedCustomer, customerModuleService}) {
      it("should delete a customer address", async () => {
        const { customer, jwt } = await createAuthenticatedCustomer(
          api,
          storeHeaders
        )

        const address = await customerModuleService.createCustomerAddresses({
          customer_id: customer.id,
          first_name: "John",
          last_name: "Doe",
          address_1: "Test street 1",
        })

        const response = await api.delete(
          `/store/customers/me/addresses/${address.id}`,
          {
            headers: {
              authorization: `Bearer ${jwt}`,
              ...storeHeaders.headers,
            },
          }
        )

        expect(response.status).toEqual(200)

        const updatedCustomer = await customerModuleService.retrieveCustomer(
          customer.id,
          {
            relations: ["addresses"],
          }
        )

        expect(updatedCustomer.addresses?.length).toEqual(0)
      })
      it("should fail to delete another customer's address", async () => {
        const { jwt } = await createAuthenticatedCustomer(api, storeHeaders)

        const otherCustomer = await customerModuleService.createCustomers({
          first_name: "Jane",
          last_name: "Doe",
        })
        const address = await customerModuleService.createCustomerAddresses({
          customer_id: otherCustomer.id,
          first_name: "John",
          last_name: "Doe",
          address_1: "Test street 1",
        })

        const response = await api
          .delete(`/store/customers/me/addresses/${address.id}`, {
            headers: {
              authorization: `Bearer ${jwt}`,
              ...storeHeaders.headers,
            },
          })
          .catch((e) => e.response)

        expect(response.status).toEqual(404)
      })
      it("should update a customer address", async () => {
        const { customer, jwt } = await createAuthenticatedCustomer(
          api,
          storeHeaders
        )

        const address = await customerModuleService.createCustomerAddresses({
          customer_id: customer.id,
          first_name: "John",
          last_name: "Doe",
          address_1: "Test street 1",
        })

        const response = await api.post(
          `/store/customers/me/addresses/${address.id}`,
          {
            first_name: "Jane",
          },
          {
            headers: {
              authorization: `Bearer ${jwt}`,
              ...storeHeaders.headers,
            },
          }
        )

        expect(response.status).toEqual(200)
        expect(response.data.customer.addresses[0]).toEqual(
          expect.objectContaining({
            id: address.id,
            first_name: "Jane",
            last_name: "Doe",
          })
        )
      })
      it("should fail to update another customer's address", async () => {
        const { jwt } = await createAuthenticatedCustomer(api, storeHeaders)

        const otherCustomer = await customerModuleService.createCustomers({
          first_name: "Jane",
          last_name: "Doe",
        })

        const address = await customerModuleService.createCustomerAddresses({
          customer_id: otherCustomer.id,
          first_name: "John",
          last_name: "Doe",
          address_1: "Test street 1",
        })

        const response = await api
          .post(
            `/store/customers/me/addresses/${address.id}`,
            { first_name: "Jane" },
            {
              headers: {
                authorization: `Bearer ${jwt}`,
                ...storeHeaders.headers,
              },
            }
          )
          .catch((e) => e.response)

        expect(response.status).toEqual(404)
      })
}
