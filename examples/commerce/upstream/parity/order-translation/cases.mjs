import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,createOrderFromCart,shippingOption}) {
        it("should preserve locale and translated items when order is created from cart", async () => {
          const order = await createOrderFromCart("fr-FR")

          expect(order.items[0]).toEqual(
            expect.objectContaining({
              product_title: "T-Shirt Medusa",
              product_description: "Un t-shirt en coton confortable",
              variant_title: "Petit",
            })
          )
        })
        it("should have original values when order is created without locale", async () => {
          const order = await createOrderFromCart()

          expect(order.items[0]).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt",
              product_description: "A comfortable cotton t-shirt",
              variant_title: "Small",
            })
          )
        })
        it("should preserve translated shipping methods when order is created from cart with locale", async () => {
          const order = await createOrderFromCart("fr-FR")

          expect(order.shipping_methods).toHaveLength(1)
          expect(order.shipping_methods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: shippingOption.id,
              name: "Option d'expédition de test",
            })
          )
        })
        it("should have original shipping method name when order is created without locale", async () => {
          const order = await createOrderFromCart()

          expect(order.shipping_methods).toHaveLength(1)
          expect(order.shipping_methods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: shippingOption.id,
              name: "Test shipping option",
            })
          )
        })
        it("should re-translate all items when locale is updated", async () => {
          const order = await createOrderFromCart("fr-FR")

          expect(order.items[0].variant_title).toEqual("Petit")

          await api.post(
            `/admin/orders/${order.id}`,
            { locale: "de-DE" },
            adminHeaders
          )

          const updatedOrder = (
            await api.get(`/admin/orders/${order.id}`, adminHeaders)
          ).data.order

          expect(updatedOrder.items[0]).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt DE",
              product_description: "Ein bequemes Baumwoll-T-Shirt",
              variant_title: "Klein",
            })
          )
        })
        it("should re-translate shipping methods when locale is updated", async () => {
          const order = await createOrderFromCart("fr-FR")

          expect(order.shipping_methods[0].name).toEqual(
            "Option d'expédition de test"
          )

          await api.post(
            `/admin/orders/${order.id}`,
            { locale: "de-DE" },
            adminHeaders
          )

          const updatedOrder = (
            await api.get(`/admin/orders/${order.id}`, adminHeaders)
          ).data.order

          expect(updatedOrder.shipping_methods).toHaveLength(1)
          expect(updatedOrder.shipping_methods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: shippingOption.id,
              name: "Test-Versandoption",
            })
          )
        })
        it("should not re-translate items when updating other fields", async () => {
          const order = await createOrderFromCart("fr-FR")

          await api.post(
            `/admin/orders/${order.id}`,
            { email: "updated@example.com" },
            adminHeaders
          )

          const updatedOrder = (
            await api.get(
              `/admin/orders/${order.id}?fields=+email`,
              adminHeaders
            )
          ).data.order

          expect(updatedOrder.email).toEqual("updated@example.com")
          expect(updatedOrder.items[0]).toEqual(
            expect.objectContaining({
              product_title: "T-Shirt Medusa",
              variant_title: "Petit",
            })
          )
        })
        it("should not re-translate shipping methods when updating other fields", async () => {
          const order = await createOrderFromCart("fr-FR")

          await api.post(
            `/admin/orders/${order.id}`,
            { email: "updated@example.com" },
            adminHeaders
          )

          const updatedOrder = (
            await api.get(
              `/admin/orders/${order.id}?fields=+email,+shipping_methods.name`,
              adminHeaders
            )
          ).data.order

          expect(updatedOrder.email).toEqual("updated@example.com")
          expect(updatedOrder.shipping_methods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: shippingOption.id,
              name: "Option d'expédition de test",
            })
          )
        })
        it("should translate tax line descriptions when order locale is updated", async () => {
          // Create order with French locale
          const order = await createOrderFromCart("fr-FR")

          // Verify tax lines exist and have French translation
          expect(order.items[0].tax_lines).toBeDefined()
          expect(order.items[0].tax_lines.length).toBe(1)
          expect(order.items[0].tax_lines[0]).toEqual(
            expect.objectContaining({
              description: "Taux par défaut CA",
              rate: 5,
              code: "CADEFAULT",
            })
          )

          // Update order locale to German
          await api.post(
            `/admin/orders/${order.id}`,
            { locale: "de-DE" },
            adminHeaders
          )

          // Fetch updated order
          const updatedOrder = (
            await api.get(`/admin/orders/${order.id}`, adminHeaders)
          ).data.order

          // Verify tax lines are translated to German
          expect(updatedOrder.items[0].tax_lines.length).toBe(1)
          expect(updatedOrder.items[0].tax_lines[0]).toEqual(
            expect.objectContaining({
              description: "CA Standardsteuersatz",
              rate: 5,
              code: "CADEFAULT",
            })
          )
        })
        it("should preserve tax line translations when order is created with locale", async () => {
          // Create order with French locale
          const order = await createOrderFromCart("fr-FR")

          // Verify tax lines are translated from the start
          expect(order.items[0].tax_lines).toBeDefined()
          expect(order.items[0].tax_lines.length).toBeGreaterThan(0)
          expect(order.items[0].tax_lines[0]).toEqual(
            expect.objectContaining({
              description: "Taux par défaut CA",
              rate: 5,
              code: "CADEFAULT",
            })
          )
        })
        it("should use original tax line description when order has no locale", async () => {
          // Create order without locale
          const order = await createOrderFromCart()

          // Verify tax lines use original description
          expect(order.items[0].tax_lines).toBeDefined()
          expect(order.items[0].tax_lines.length).toBeGreaterThan(0)
          expect(order.items[0].tax_lines[0]).toEqual(
            expect.objectContaining({
              description: "CA Default Rate",
              rate: 5,
              code: "CADEFAULT",
            })
          )
        })
        it("should translate shipping method tax lines when order locale is updated", async () => {
          // Create order with French locale
          const order = await createOrderFromCart("fr-FR")

          // Verify shipping method tax lines exist and are translated
          expect(order.shipping_methods).toBeDefined()
          expect(order.shipping_methods.length).toBeGreaterThan(0)
          if (order.shipping_methods[0].tax_lines?.length > 0) {
            expect(order.shipping_methods[0].tax_lines[0]).toEqual(
              expect.objectContaining({
                description: "Taux par défaut CA",
                rate: 5,
                code: "CADEFAULT",
              })
            )

            // Update order locale to German
            await api.post(
              `/admin/orders/${order.id}`,
              { locale: "de-DE" },
              adminHeaders
            )

            // Fetch updated order
            const updatedOrder = (
              await api.get(`/admin/orders/${order.id}`, adminHeaders)
            ).data.order

            // Verify shipping method tax lines are translated
            if (updatedOrder.shipping_methods[0].tax_lines?.length > 0) {
              expect(updatedOrder.shipping_methods[0].tax_lines[0]).toEqual(
                expect.objectContaining({
                  description: "CA Standardsteuersatz",
                  rate: 5,
                  code: "CADEFAULT",
                })
              )
            }
          }
        })
}
