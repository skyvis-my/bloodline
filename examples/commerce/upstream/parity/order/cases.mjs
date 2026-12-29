import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,seeder,so1,so2,so3,getListTotal,getDetailTotal}) {
      it("should search orders by display_id", async () => {
        let response = await api.get(`/admin/orders`, adminHeaders)

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(
          `/admin/orders?q=${order.display_id}`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(`/admin/orders?q=2345`, adminHeaders)

        expect(response.data.orders).toHaveLength(0)
        expect(response.data.orders).toEqual([])
      })
      it("should search orders by shipping address", async () => {
        let response = await api.get(
          `/admin/orders?fields=+shipping_address.address_1,+shipping_address.address_2`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(
          `/admin/orders?fields=+shipping_address.address_1,+shipping_address.address_2&q=${order.shipping_address.address_1}`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(
          `/admin/orders?q=${order.shipping_address.address_2}`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(`/admin/orders?q=does-not-exist`, adminHeaders)

        expect(response.data.orders).toHaveLength(0)
        expect(response.data.orders).toEqual([])
      })
        it("should return the same total using default list fields", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            // fields we use on the admin list page
            `fields=${encodeURIComponent(
              "id,status,created_at,email,display_id,custom_display_id,payment_status,fulfillment_status,total,currency_code,*customer,*sales_channel,*payment_collections"
            )}`
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total using minimal list fields", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal("fields=id,total")

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when requesting item fields", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent("id,total,*items,+items.detail")}`
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when requesting shipping fields", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,total,*shipping_methods,+shipping_methods.tax_lines"
            )}`
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when using mixed list fields", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,status,total,currency_code,*items,+items.detail,*shipping_methods,+shipping_methods.tax_lines"
            )}`
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when using + / - field modifiers", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent("+total,-email")}`
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when ordering results", async () => {
          const expectedTotal = await getDetailTotal()
          const listTotal = await getListTotal(
            "fields=id,total&order=-created_at"
          )

          expect(listTotal).toBe(expectedTotal)
        })
        it("should return the same total when requesting minimal detail fields", async () => {
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,status,created_at,email,display_id,custom_display_id,payment_status,fulfillment_status,total,currency_code,*customer,*sales_channel,*payment_collections"
            )}`
          )
          const detailTotal = await getDetailTotal("fields=id,total")

          expect(detailTotal).toBe(listTotal)
        })
        it("should return the same total when requesting item detail fields", async () => {
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,status,created_at,email,display_id,custom_display_id,payment_status,fulfillment_status,total,currency_code,*customer,*sales_channel,*payment_collections"
            )}`
          )
          const detailTotal = await getDetailTotal(
            `fields=${encodeURIComponent("id,total,*items,+items.detail")}`
          )

          expect(detailTotal).toBe(listTotal)
        })
        it("should return the same total when requesting shipping detail fields", async () => {
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,status,created_at,email,display_id,custom_display_id,payment_status,fulfillment_status,total,currency_code,*customer,*sales_channel,*payment_collections"
            )}`
          )
          const detailTotal = await getDetailTotal(
            `fields=${encodeURIComponent(
              "id,total,*shipping_methods,+shipping_methods.tax_lines"
            )}`
          )

          expect(detailTotal).toBe(listTotal)
        })
        it("should return the same total when using + / - field modifiers on detail", async () => {
          const listTotal = await getListTotal(
            `fields=${encodeURIComponent(
              "id,status,created_at,email,display_id,custom_display_id,payment_status,fulfillment_status,total,currency_code,*customer,*sales_channel,*payment_collections"
            )}`
          )
          const detailTotal = await getDetailTotal(
            `fields=${encodeURIComponent("+total,-email")}`
          )

          expect(detailTotal).toBe(listTotal)
        })
      it("should search orders by billing address", async () => {
        let response = await api.get(
          `/admin/orders?fields=+billing_address.address_1,+billing_address.address_2`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(
          `/admin/orders?fields=+billing_address.address_1,+billing_address.address_2&q=${order.billing_address.address_1}`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])

        response = await api.get(
          `/admin/orders?q=${order.billing_address.address_2}`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders).toEqual([
          expect.objectContaining({
            id: order.id,
          }),
        ])
      })
      it("should return shipping_address when pagination included", async () => {
        const response = await api.get(
          `/admin/orders?fields=*shipping_address&offset=0`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders[0].id).toEqual(order.id)
        expect(response.data.orders[0].shipping_address).toBeDefined()
        expect(response.data.orders[0].shipping_address.address_1).toEqual(
          order.shipping_address.address_1
        )
        expect(response.data.orders[0].shipping_address.city).toEqual(
          order.shipping_address.city
        )
      })
      it("should return billing_address when pagination included", async () => {
        const response = await api.get(
          `/admin/orders?fields=*billing_address&offset=0`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        expect(response.data.orders[0].id).toEqual(order.id)
        expect(response.data.orders[0].billing_address).toBeDefined()
        expect(response.data.orders[0].billing_address.address_1).toEqual(
          order.billing_address.address_1
        )
        expect(response.data.orders[0].billing_address.city).toEqual(
          order.billing_address.city
        )
      })
      it("should return specific address fields when pagination included", async () => {
        const response = await api.get(
          `/admin/orders?fields=+shipping_address.address_1,+shipping_address.city,+billing_address.address_1,+billing_address.city&offset=0`,
          adminHeaders
        )

        expect(response.data.orders).toHaveLength(1)
        const responseOrder = response.data.orders[0]
        expect(responseOrder.id).toEqual(order.id)
        expect(responseOrder.shipping_address).toBeDefined()
        expect(responseOrder.shipping_address.address_1).toEqual(
          order.shipping_address.address_1
        )
        expect(responseOrder.shipping_address.city).toEqual(
          order.shipping_address.city
        )
        expect(responseOrder.billing_address).toBeDefined()
        expect(responseOrder.billing_address.address_1).toEqual(
          order.billing_address.address_1
        )
        expect(responseOrder.billing_address.city).toEqual(
          order.billing_address.city
        )
      })
      it("should expand the shipping option of a shipping method through the read-only link", async () => {
        const fields = encodeURIComponent(
          "id,*shipping_methods,*shipping_methods.shipping_option"
        )

        const detailShippingMethods = (
          await api.get(
            `/admin/orders/${order.id}?fields=${fields}`,
            adminHeaders
          )
        ).data.order.shipping_methods

        const listShippingMethods = (
          await api.get(`/admin/orders?fields=${fields}`, adminHeaders)
        ).data.orders.find((o) => o.id === order.id).shipping_methods

        for (const shippingMethods of [
          detailShippingMethods,
          listShippingMethods,
        ]) {
          expect(shippingMethods).toHaveLength(1)
          expect(shippingMethods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: seeder.shippingOption.id,
              shipping_option: expect.objectContaining({
                id: seeder.shippingOption.id,
                name: seeder.shippingOption.name,
                shipping_profile_id: seeder.shippingOption.shipping_profile_id,
              }),
            })
          )
        }
      })
      it("should update shipping address on an order (by creating a new Address record)", async () => {
        const addressBefore = order.shipping_address

        const response = await api.post(
          `/admin/orders/${order.id}`,
          {
            shipping_address: {
              city: "New New York",
              address_1: "New Main street 123",
            },
          },
          adminHeaders
        )

        expect(response.data.order.shipping_address.id).not.toEqual(
          addressBefore.id
        ) // new addres created
        expect(response.data.order.shipping_address).toEqual(
          expect.objectContaining({
            customer_id: addressBefore.customer_id,
            company: addressBefore.company,
            first_name: addressBefore.first_name,
            last_name: addressBefore.last_name,
            address_1: "New Main street 123",
            address_2: addressBefore.address_2,
            city: "New New York",
            country_code: addressBefore.country_code,
            province: addressBefore.province,
            postal_code: addressBefore.postal_code,
            phone: addressBefore.phone,
          })
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(1)
        expect(orderChangesResult[0]).toEqual(
          expect.objectContaining({
            version: 1,
            change_type: "update_order",
            status: "confirmed",
            created_by: expect.any(String),
            confirmed_by: expect.any(String),
            confirmed_at: expect.any(String),
            actions: expect.arrayContaining([
              expect.objectContaining({
                version: 1,
                applied: true,
                action: "UPDATE_ORDER_PROPERTIES",
                details: expect.objectContaining({
                  type: "shipping_address",
                  old: expect.objectContaining({
                    address_1: addressBefore.address_1,
                    city: addressBefore.city,
                    country_code: addressBefore.country_code,
                    province: addressBefore.province,
                    postal_code: addressBefore.postal_code,
                    phone: addressBefore.phone,
                    company: addressBefore.company,
                    first_name: addressBefore.first_name,
                    last_name: addressBefore.last_name,
                    address_2: addressBefore.address_2,
                  }),
                  new: expect.objectContaining({
                    address_1: "New Main street 123",
                    city: "New New York",
                    country_code: addressBefore.country_code,
                    province: addressBefore.province,
                    postal_code: addressBefore.postal_code,
                    phone: addressBefore.phone,
                    company: addressBefore.company,
                    first_name: addressBefore.first_name,
                    last_name: addressBefore.last_name,
                    address_2: addressBefore.address_2,
                  }),
                }),
              }),
            ]),
          })
        )
      })
      it("should fail to update shipping address if country code has been changed", async () => {
        const response = await api
          .post(
            `/admin/orders/${order.id}`,
            {
              shipping_address: {
                country_code: "HR",
              },
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.response.status).toBe(400)
        expect(response.response.data.message).toBe(
          "Country code cannot be changed"
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(0)
      })
      it("should update billing address on an order (by creating a new Address record)", async () => {
        const addressBefore = order.billing_address

        const response = await api.post(
          `/admin/orders/${order.id}`,
          {
            billing_address: {
              city: "New New York",
              address_1: "New Main street 123",
            },
          },
          adminHeaders
        )

        expect(response.data.order.billing_address.id).not.toEqual(
          addressBefore.id
        ) // new addres created
        expect(response.data.order.billing_address).toEqual(
          expect.objectContaining({
            customer_id: addressBefore.customer_id,
            company: addressBefore.company,
            first_name: addressBefore.first_name,
            last_name: addressBefore.last_name,
            address_1: "New Main street 123",
            address_2: addressBefore.address_2,
            city: "New New York",
            country_code: addressBefore.country_code,
            province: addressBefore.province,
            postal_code: addressBefore.postal_code,
            phone: addressBefore.phone,
          })
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(1)
        expect(orderChangesResult[0]).toEqual(
          expect.objectContaining({
            version: 1,
            change_type: "update_order",
            status: "confirmed",
            created_by: expect.any(String),
            confirmed_by: expect.any(String),
            confirmed_at: expect.any(String),
            actions: expect.arrayContaining([
              expect.objectContaining({
                version: 1,
                applied: true,
                action: "UPDATE_ORDER_PROPERTIES",
                details: expect.objectContaining({
                  type: "billing_address",
                  old: expect.objectContaining({
                    address_1: addressBefore.address_1,
                    city: addressBefore.city,
                    country_code: addressBefore.country_code,
                    province: addressBefore.province,
                    postal_code: addressBefore.postal_code,
                    phone: addressBefore.phone,
                  }),
                  new: expect.objectContaining({
                    address_1: "New Main street 123",
                    city: "New New York",
                    country_code: addressBefore.country_code,
                    province: addressBefore.province,
                    postal_code: addressBefore.postal_code,
                    phone: addressBefore.phone,
                  }),
                }),
              }),
            ]),
          })
        )
      })
      it("should fail to update billing address if country code has been changed", async () => {
        const response = await api
          .post(
            `/admin/orders/${order.id}`,
            {
              billing_address: {
                country_code: "HR",
              },
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.response.status).toBe(400)
        expect(response.response.data.message).toBe(
          "Country code cannot be changed"
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(0)
      })
      it("should update orders email and shipping address and create 2 change records", async () => {
        const response = await api.post(
          `/admin/orders/${order.id}?fields=+email,*shipping_address`,
          {
            email: "new-email@example.com",
            shipping_address: {
              address_1: "New Main street 123",
            },
          },
          adminHeaders
        )

        expect(response.data.order.email).toBe("new-email@example.com")
        expect(response.data.order.shipping_address.id).not.toEqual(
          order.shipping_address.id
        )
        expect(response.data.order.shipping_address).toEqual(
          expect.objectContaining({
            address_1: "New Main street 123",
          })
        )

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(2)
        expect(orderChangesResult).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              version: 1,
              change_type: "update_order",
              status: "confirmed",
              confirmed_at: expect.any(String),
              created_by: expect.any(String),
              confirmed_by: expect.any(String),
              actions: expect.arrayContaining([
                expect.objectContaining({
                  version: 1,
                  applied: true,
                  action: "UPDATE_ORDER_PROPERTIES",
                  details: expect.objectContaining({
                    type: "shipping_address",
                    old: expect.objectContaining({
                      address_1: order.shipping_address.address_1,
                      city: order.shipping_address.city,
                    }),
                    new: expect.objectContaining({
                      address_1: "New Main street 123",
                    }),
                  }),
                }),
              ]),
            }),
            expect.objectContaining({
              version: 1,
              change_type: "update_order",
              status: "confirmed",
              confirmed_at: expect.any(String),
              created_by: expect.any(String),
              confirmed_by: expect.any(String),
              actions: expect.arrayContaining([
                expect.objectContaining({
                  version: 1,
                  applied: true,
                  action: "UPDATE_ORDER_PROPERTIES",
                  details: expect.objectContaining({
                    type: "email",
                    old: order.email,
                    new: "new-email@example.com",
                  }),
                }),
              ]),
            }),
          ])
        )
      })
      it("should fail to update email if it is invalid", async () => {
        const response = await api
          .post(
            `/admin/orders/${order.id}`,
            {
              email: "invalid-email",
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(response.response.status).toBe(400)
        expect(response.response.data.message).toBe("The email is not valid")

        const orderChangesResult = (
          await api.get(`/admin/orders/${order.id}/changes`, adminHeaders)
        ).data.order_changes

        expect(orderChangesResult.length).toEqual(0)
      })
      it("should successfully cancel an order and its authorized but not captured payments", async () => {
        const response = await api.post(
          `/admin/orders/${order.id}/cancel`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
            status: "canceled",

            summary: expect.objectContaining({
              current_order_total: 106,
              accounting_total: 106,
            }),

            payment_collections: [
              expect.objectContaining({
                status: "canceled",
                captured_amount: 0,
                refunded_amount: 0,
                amount: 106,
                payments: [
                  expect.objectContaining({
                    canceled_at: expect.any(String),
                    refunds: [],
                    captures: [],
                  }),
                ],
              }),
            ],
          })
        )
      })
      it("should successfully cancel an order with a captured payment", async () => {
        const payment = order.payment_collections[0].payments[0]

        const paymentResponse = await api.post(
          `/admin/payments/${payment.id}/capture`,
          undefined,
          adminHeaders
        )

        expect(paymentResponse.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: expect.any(String),
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 106,
              }),
            ],
            refunds: [],
            amount: 106,
          })
        )

        const response = await api.post(
          `/admin/orders/${order.id}/cancel`,
          {},
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
            status: "canceled",

            summary: expect.objectContaining({
              current_order_total: 0,
              accounting_total: 0,
            }),

            payment_collections: [
              expect.objectContaining({
                status: "canceled",
                captured_amount: 106,
                refunded_amount: 106,
                amount: 106,
                payments: [
                  expect.objectContaining({
                    canceled_at: null,
                    refunds: [
                      expect.objectContaining({
                        id: expect.any(String),
                        amount: 106,
                        created_by: expect.any(String),
                      }),
                    ],
                    captures: [
                      expect.objectContaining({
                        id: expect.any(String),
                        amount: 106,
                      }),
                    ],
                  }),
                ],
              }),
            ],
          })
        )
      })
      it("should successfully cancel an order with a partially captured payment", async () => {
        const payment = order.payment_collections[0].payments[0]

        const paymentResponse = await api.post(
          `/admin/payments/${payment.id}/capture`,
          { amount: 50 },
          adminHeaders
        )

        expect(paymentResponse.data.payment).toEqual(
          expect.objectContaining({
            id: payment.id,
            captured_at: null,
            captures: [
              expect.objectContaining({
                id: expect.any(String),
                amount: 50,
              }),
            ],
            refunds: [],
            amount: 106,
          })
        )

        const response = await api
          .post(`/admin/orders/${order.id}/cancel`, {}, adminHeaders)
          .catch((e) => e)

        expect(response.status).toBe(200)
        expect(response.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
            status: "canceled",

            summary: expect.objectContaining({
              current_order_total: 56,
              accounting_total: 56,
            }),

            payment_collections: [
              expect.objectContaining({
                status: "canceled",
                captured_amount: 50,
                refunded_amount: 50,
                amount: 106,
                payments: [
                  expect.objectContaining({
                    refunds: [
                      expect.objectContaining({
                        id: expect.any(String),
                        amount: 50,
                        created_by: expect.any(String),
                      }),
                    ],
                    captures: [
                      expect.objectContaining({
                        id: expect.any(String),
                        amount: 50,
                      }),
                    ],
                  }),
                ],
              }),
            ],
          })
        )
      })
      it("should return the shipping options applicable for the order", async () => {
        const { data } = await api.get(
          `/admin/orders/${order.id}/shipping-options`,
          adminHeaders
        )

        const originalShippingOptionId =
          order.shipping_methods[0].shipping_option_id

        expect(order.shipping_address.country_code).toEqual("us")

        expect(data.shipping_options.length).toEqual(3)
        expect(data.shipping_options).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: so1.id,
              insufficient_inventory: true,
            }),
            expect.objectContaining({
              id: so2.id,
              insufficient_inventory: true, // new SO without location levels for the order item, should have insufficient inventory
            }),
            expect.objectContaining({
              id: originalShippingOptionId,
              insufficient_inventory: false, // order is created with this SO, location has to have enough inventory
            }),
          ])
        )
      })
}
