import {it} from "node:test"
import {expect} from "expect"

export async function fixtures(api,adminHeaders,salesChannel) {
  const PromotionType = {BUYGET:"buyget"}
  const PromotionStatus = {ACTIVE:"active"}
      const createProduct = async (title) =>
        (
          await api.post(
            "/admin/products",
            {
              title,
              status: "published",
              sales_channels: [{ id: salesChannel.id }],
              options: [{ title: "size", values: ["one"] }],
              variants: [
                {
                  title: `${title} variant`,
                  manage_inventory: false,
                  options: { size: "one" },
                  prices: [{ currency_code: "usd", amount: 100 }],
                },
              ],
            },
            adminHeaders
          )
        ).data.product

      const qualifier = await createProduct("Qualifier")
      const gift = await createProduct("Gift")

        await api.post(
          "/admin/promotions",
          {
            code: "BUY_X_GET_Y",
            type: PromotionType.BUYGET,
            status: PromotionStatus.ACTIVE,
            is_automatic: true,
            application_method: {
              type: "percentage",
              target_type: "items",
              allocation: "each",
              value: 100,
              max_quantity: 1,
              apply_to_quantity: 1,
              buy_rules_min_quantity: 1,
              buy_rules: [
                {
                  attribute: "items.product.id",
                  operator: "eq",
                  values: [qualifier.id],
                },
              ],
              target_rules: [
                {
                  attribute: "items.product.id",
                  operator: "eq",
                  values: [gift.id],
                },
              ],
            },
          },
          adminHeaders
        )

  return {qualifier,gift}
}

export function cases({api,storeHeaders,region,salesChannel,qualifier,gift}) {
      const createCart = async (items = []) =>
        (
          await api.post(
            "/store/carts",
            {
              region_id: region.id,
              sales_channel_id: salesChannel.id,
              email: "shopper@test.com",
              items,
            },
            storeHeaders
          )
        ).data.cart

      it("should not delete a line item that belongs to another cart", async () => {
        const cartA = await createCart([
          { variant_id: qualifier.variants[0].id, quantity: 1 },
          { variant_id: gift.variants[0].id, quantity: 1 },
        ])
        expect(cartA.total).toEqual(100)

        const cartB = await createCart()
        const qualifierLine = cartA.items.find(
          (i) => i.product_id === qualifier.id
        )

        const response = await api
          .delete(
            `/store/carts/${cartB.id}/line-items/${qualifierLine.id}`,
            storeHeaders
          )
          .catch((e) => e.response)

        const cartAAfter = (
          await api.get(`/store/carts/${cartA.id}`, storeHeaders)
        ).data.cart

        expect(response.status).toEqual(404)
        expect(response.data.message).toEqual(
          `Line item with id: ${qualifierLine.id} was not found`
        )
        expect(cartAAfter.items).toHaveLength(2)
        expect(cartAAfter.total).toEqual(100)
      })
      it("should delete a line item through its own cart and reprice the cart", async () => {
        const cart = await createCart([
          { variant_id: qualifier.variants[0].id, quantity: 1 },
          { variant_id: gift.variants[0].id, quantity: 1 },
        ])
        const qualifierLine = cart.items.find(
          (i) => i.product_id === qualifier.id
        )

        const response = await api.delete(
          `/store/carts/${cart.id}/line-items/${qualifierLine.id}`,
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.parent.items).toHaveLength(1)
        expect(response.data.parent.total).toEqual(100)
      })
}
