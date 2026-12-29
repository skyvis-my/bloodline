import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,region,salesChannel,product,shippingOption}) {
        it("should translate items when creating a draft order with items and locale", async () => {
          const created = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          const draftOrder = (
            await api.get(`/admin/draft-orders/${created.id}`, adminHeaders)
          ).data.draft_order

          expect(draftOrder.items[0]).toEqual(
            expect.objectContaining({
              product_title: "T-Shirt Medusa",
              product_description: "Un t-shirt en coton confortable",
              variant_title: "Petit",
            })
          )
        })
        it("should translate items when adding to draft order with locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.items[0]).toEqual(
            expect.objectContaining({
              product_title: "T-Shirt Medusa",
              product_description: "Un t-shirt en coton confortable",
              variant_title: "Petit",
            })
          )

          expect(updatedDraftOrder.items[0].tax_lines.length).toBeGreaterThan(0)
          const taxLine = updatedDraftOrder.items[0].tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(taxLine.description).toEqual("Taux par défaut CA")
        })
        it("should have original values when draft order has no locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.items[0]).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt",
              product_description: "A comfortable cotton t-shirt",
              variant_title: "Small",
            })
          )

          expect(updatedDraftOrder.items[0].tax_lines.length).toBeGreaterThan(0)
          const taxLine = updatedDraftOrder.items[0].tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(taxLine.description).toEqual("CA Default Rate")
        })
        it("should translate multiple items added to draft order", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "de-DE",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [
                { variant_id: product.variants[0].id, quantity: 1 },
                { variant_id: product.variants[1].id, quantity: 2 },
              ],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.items).toHaveLength(2)

          const smallItem = updatedDraftOrder.items.find(
            (item) => item.variant_id === product.variants[0].id
          )
          const mediumItem = updatedDraftOrder.items.find(
            (item) => item.variant_id === product.variants[1].id
          )

          expect(smallItem).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt DE",
              variant_title: "Klein",
            })
          )
          expect(mediumItem).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt DE",
              variant_title: "Mittel",
            })
          )

          expect(smallItem.tax_lines.length).toBeGreaterThan(0)
          const smallTaxLine = smallItem.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(smallTaxLine.description).toEqual("CA Standardsteuersatz")

          expect(mediumItem.tax_lines.length).toBeGreaterThan(0)
          const mediumTaxLine = mediumItem.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(mediumTaxLine.description).toEqual("CA Standardsteuersatz")
        })
        it("should translate shipping method tax lines when adding to draft order with locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            {
              shipping_option_id: shippingOption.id,
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods.length).toBeGreaterThan(0)

          const shippingMethod = updatedDraftOrder.shipping_methods[0]
          const taxLine = shippingMethod.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(taxLine.description).toEqual("Taux par défaut CA")
        })
        it("should use original tax line description when draft order has no locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [{ variant_id: product.variants[0].id, quantity: 1 }],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            {
              shipping_option_id: shippingOption.id,
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods.length).toBeGreaterThan(0)

          const shippingMethod = updatedDraftOrder.shipping_methods[0]
          const taxLine = shippingMethod.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(taxLine).toBeDefined()
          expect(taxLine.description).toEqual("CA Default Rate")
        })
        it("should re-translate all items when locale is updated", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  province: "ca",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/items`,
            {
              items: [
                { variant_id: product.variants[0].id, quantity: 1 },
                { variant_id: product.variants[1].id, quantity: 1 },
              ],
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            {
              shipping_option_id: shippingOption.id,
            },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          let updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          const frenchSmallItem = updatedDraftOrder.items.find(
            (item) => item.variant_id === product.variants[0].id
          )
          expect(frenchSmallItem.variant_title).toEqual("Petit")

          expect(frenchSmallItem.tax_lines.length).toBeGreaterThan(0)
          const frenchTaxLine = frenchSmallItem.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(frenchTaxLine.description).toEqual("Taux par défaut CA")

          await api.post(
            `/admin/draft-orders/${draftOrder.id}`,
            { locale: "de-DE" },
            adminHeaders
          )

          updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          const germanSmallItem = updatedDraftOrder.items.find(
            (item) => item.variant_id === product.variants[0].id
          )
          const germanMediumItem = updatedDraftOrder.items.find(
            (item) => item.variant_id === product.variants[1].id
          )

          expect(germanSmallItem).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt DE",
              product_description: "Ein bequemes Baumwoll-T-Shirt",
              variant_title: "Klein",
            })
          )
          expect(germanMediumItem).toEqual(
            expect.objectContaining({
              product_title: "Medusa T-Shirt DE",
              variant_title: "Mittel",
            })
          )

          expect(germanSmallItem.tax_lines.length).toBeGreaterThan(0)
          const germanSmallTaxLine = germanSmallItem.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(germanSmallTaxLine.description).toEqual(
            "CA Standardsteuersatz"
          )

          expect(germanMediumItem.tax_lines.length).toBeGreaterThan(0)
          const germanMediumTaxLine = germanMediumItem.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(germanMediumTaxLine.description).toEqual(
            "CA Standardsteuersatz"
          )

          expect(updatedDraftOrder.shipping_methods.length).toBeGreaterThan(0)

          const shippingMethod = updatedDraftOrder.shipping_methods[0]
          const shippingTaxLine = shippingMethod.tax_lines.find(
            (tl) => tl.code === "CADEFAULT"
          )
          expect(shippingTaxLine).toBeDefined()
          expect(shippingTaxLine.description).toEqual("CA Standardsteuersatz")
        })
        it("should translate shipping method added to draft order using draft order locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          const previewResponse = await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            { shipping_option_id: shippingOption.id },
            adminHeaders
          )

          expect(
            previewResponse.data.draft_order_preview.shipping_methods
          ).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                name: "Option d'expédition de test",
              }),
            ])
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                name: "Option d'expédition de test",
              }),
            ])
          )
        })
        it("should have original shipping method name when draft order has no locale", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          const previewResponse = await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            { shipping_option_id: shippingOption.id },
            adminHeaders
          )

          expect(
            previewResponse.data.draft_order_preview.shipping_methods
          ).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                name: "Test shipping option",
              }),
            ])
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          const updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                shipping_option_id: shippingOption.id,
                name: "Test shipping option",
              }),
            ])
          )
        })
        it("should re-translate shipping methods when locale is updated", async () => {
          const draftOrder = (
            await api.post(
              "/admin/draft-orders",
              {
                email: "test@test.com",
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                locale: "fr-FR",
                shipping_address: {
                  address_1: "123 Main St",
                  city: "Anytown",
                  country_code: "us",
                  postal_code: "12345",
                  first_name: "John",
                },
              },
              adminHeaders
            )
          ).data.draft_order

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit`,
            {},
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/shipping-methods`,
            { shipping_option_id: shippingOption.id },
            adminHeaders
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}/edit/confirm`,
            {},
            adminHeaders
          )

          let updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods[0].name).toEqual(
            "Option d'expédition de test"
          )

          await api.post(
            `/admin/draft-orders/${draftOrder.id}`,
            { locale: "de-DE" },
            adminHeaders
          )

          updatedDraftOrder = (
            await api.get(`/admin/draft-orders/${draftOrder.id}`, adminHeaders)
          ).data.draft_order

          expect(updatedDraftOrder.shipping_methods[0]).toEqual(
            expect.objectContaining({
              shipping_option_id: shippingOption.id,
              name: "Test-Versandoption",
            })
          )
        })
}
