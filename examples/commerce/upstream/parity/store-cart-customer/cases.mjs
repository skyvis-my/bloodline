import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,customer,storeHeaders,storeHeadersWithCustomer}) {
        it("should throw 401 when user is not logged in as a customer", async () => {
          const { response } = await api
            .post(`/store/carts/${cart.id}/customer`, {}, storeHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(401)
        })
        it("should throw error when cart does not exist", async () => {
          const { response } = await api
            .post(
              `/store/carts/does-not-exist/customer`,
              {},
              storeHeadersWithCustomer
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            "Cart id not found: does-not-exist"
          )
        })
        it("should successfully update cart customer when cart is without customer", async () => {
          const updated = await api.post(
            `/store/carts/${cart.id}/customer`,
            {},
            storeHeadersWithCustomer
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              email: customer.email,
              customer: expect.objectContaining({
                id: customer.id,
                email: customer.email,
              }),
            })
          )
        })
        it("should successfully update cart customer when cart has a guest customer", async () => {
          const guestEmail = "tony@guest.com"
          const updatedCart = await api.post(
            `/store/carts/${cart.id}`,
            { email: guestEmail },
            storeHeadersWithCustomer
          )

          expect(updatedCart.status).toEqual(200)
          expect(updatedCart.data.cart).toEqual(
            expect.objectContaining({
              email: guestEmail,
              customer: expect.objectContaining({
                email: guestEmail,
              }),
            })
          )

          const updated = await api.post(
            `/store/carts/${cart.id}/customer`,
            {},
            storeHeadersWithCustomer
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              email: customer.email,
              customer: expect.objectContaining({
                id: customer.id,
                email: customer.email,
              }),
            })
          )
        })
        it("should successfully update cart customer when customer already owns the cart", async () => {
          const guestEmail = "tony@guest.com"

          await api.post(
            `/store/carts/${cart.id}/customer`,
            {},
            storeHeadersWithCustomer
          )

          const updatedCart = await api.post(
            `/store/carts/${cart.id}`,
            { email: guestEmail },
            storeHeadersWithCustomer
          )

          expect(updatedCart.status).toEqual(200)
          expect(updatedCart.data.cart).toEqual(
            expect.objectContaining({
              email: guestEmail,
              customer: expect.objectContaining({
                email: customer.email,
              }),
            })
          )

          const updated = await api.post(
            `/store/carts/${cart.id}/customer`,
            {},
            storeHeadersWithCustomer
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              email: guestEmail,
              customer: expect.objectContaining({
                id: customer.id,
                email: customer.email,
              }),
            })
          )
        })
}
