import {it as test} from "node:test"
import {expect} from "expect"

const it=(title,body)=>test(title,body)
it.each=rows=>(title,body)=>{
  for(const row of rows) test(title.replace("$operator",()=>row.operator)
    .replace("$matchType",row.matchType),()=>body(row))
}

export function cases({api,adminHeaders,order,seeder,getListTotal,getDetailTotal}) {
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
        it("should match totals across key fields with default list and detail responses", async () => {
          const detailResponse = await api.get(
            `/admin/orders/${order.id}`,
            adminHeaders
          )
          const listResponse = await api.get(`/admin/orders`, adminHeaders)

          const listedOrder = listResponse.data.orders.find(
            (listed) => listed.id === order.id
          ) as any

          expect(listedOrder).toBeTruthy()

          const detailOrder = detailResponse.data.order as any
          const fieldsToCompare = [
            // default admin order list endpoint only has total
            "total",
            // admin order detail endpoint has more fields
            // "original_total",
            // "discount_total",
            // "discount_subtotal",
            // "shipping_total",
            // "tax_total",
          ]

          for (const field of fieldsToCompare) {
            expect(listedOrder).toHaveProperty(field)
            expect(listedOrder[field]).toBeDefined()
            expect(listedOrder[field]).toBe(detailOrder[field])
          }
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
        it.each([
          {
            operator: "$eq",
            matchType: "matching",
            getValue: (orderTotal: number) => orderTotal,
            expectedLength: 1,
            shouldMatchOrder: true,
          },
          {
            operator: "$eq",
            matchType: "non-matching",
            getValue: (orderTotal: number) => orderTotal + 1000,
            expectedLength: 0,
            shouldMatchOrder: false,
          },
          {
            operator: "$gte",
            matchType: "matching",
            getValue: (orderTotal: number) => orderTotal - 100,
            expectedLength: 1,
            shouldMatchOrder: true,
          },
          {
            operator: "$gte",
            matchType: "non-matching",
            getValue: (orderTotal: number) => orderTotal + 1000,
            expectedLength: 0,
            shouldMatchOrder: false,
          },
          {
            operator: "$lte",
            matchType: "matching",
            getValue: (orderTotal: number) => orderTotal + 100,
            expectedLength: 1,
            shouldMatchOrder: true,
          },
          {
            operator: "$lte",
            matchType: "non-matching",
            getValue: (_orderTotal: number) => 0,
            expectedLength: 0,
            shouldMatchOrder: false,
          },
        ])(
          "should filter orders by total using $operator operator - $matchType value",
          async ({ operator, getValue, expectedLength, shouldMatchOrder }) => {
            let filterValue: number

            const orderResponse = await api.get(
              `/admin/orders/${order.id}?fields=+summary`,
              adminHeaders
            )
            const orderTotal =
              orderResponse.data.order.summary.current_order_total
            filterValue = getValue(orderTotal)

            const queryParams = `total[${operator}]=${filterValue}`

            const response = await api.get(
              `/admin/orders?${queryParams}`,
              adminHeaders
            )

            expect(response.data.orders).toHaveLength(expectedLength)
            if (shouldMatchOrder) {
              expect(response.data.orders).toEqual([
                expect.objectContaining({
                  id: order.id,
                }),
              ])
            } else {
              expect(response.data.orders).toEqual([])
            }
          }
        )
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
}
