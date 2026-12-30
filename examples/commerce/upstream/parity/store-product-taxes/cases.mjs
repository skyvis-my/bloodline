import {it} from "node:test"
import {expect} from "expect"

const PriceListStatus = {ACTIVE:"active"}
const PriceListType = {SALE:"sale"}

export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,customer,usRegion,euRegion,dkRegion,euCart,product1}) {
      it("should not return tax pricing if the context is not sufficient when listing products", async () => {
        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&region_id=${usRegion.id}`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_with_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_without_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "original_amount_with_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "original_amount_without_tax"
        )
      })
      it("should not return tax pricing if automatic taxes are off when listing products", async () => {
        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&region_id=${usRegion.id}&country_code=us`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_with_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_without_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "original_amount_with_tax"
        )
        expect(products[0].variants[0].calculated_price).not.toHaveProperty(
          "original_amount_without_tax"
        )
      })
      it("should return prices with and without tax for a tax inclusive region when listing products", async () => {
        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&region_id=${euRegion.id}&country_code=it`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 45,
                calculated_amount_with_tax: 45,
              }),
            }),
          ])
        )

        // TODO: Return an integer instead of a float for the pricing
        expect(
          products[0].variants[0].calculated_price.calculated_amount_without_tax.toFixed(
            1
          )
        ).toEqual("40.9")

        expect(products[1].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 45,
                calculated_amount_without_tax: 45,
                calculated_amount_with_tax: 49.5,
              }),
            }),
          ])
        )
      })
      it("should return prices with and without tax for a tax inclusive region when listing products with a price list sale", async () => {
        const customerGroup = (
          await api.post(
            "/admin/customer-groups",
            { name: "VIP" },
            adminHeaders
          )
        ).data.customer_group

        await api.post(
          `/admin/customer-groups/${customerGroup.id}/customers`,
          { add: [customer.id] },
          adminHeaders
        )

        await api.post(
          `/admin/price-lists`,
          {
            title: "test price list",
            description: "test",
            status: PriceListStatus.ACTIVE,
            type: PriceListType.SALE,
            prices: [
              {
                amount: 35,
                currency_code: euRegion.currency_code,
                variant_id: product1.variants[0].id,
              },
            ],
            rules: { "customer.groups.id": [customerGroup.id] },
          },
          adminHeaders
        )

        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&region_id=${euRegion.id}&country_code=it`,
            storeHeadersWithCustomer
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 35,
                original_amount: 45,
                is_calculated_price_price_list: true,
                calculated_amount_with_tax: 38.5,
                calculated_amount_without_tax: 35,
                original_amount_with_tax: 45,
                original_amount_without_tax: 40.90909090909091,
              }),
            }),
          ])
        )
      })
      it("should return prices with and without tax for a tax exclusive region when listing products", async () => {
        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&region_id=${dkRegion.id}&country_code=dk`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "dkk",
                calculated_amount: 30,
                calculated_amount_with_tax: 36,
                calculated_amount_without_tax: 30,
              }),
            }),
          ])
        )
        expect(products[1].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "dkk",
                calculated_amount: 30,
                calculated_amount_with_tax: 30,
                calculated_amount_without_tax: 25,
              }),
            }),
          ])
        )
      })
      it("should return prices with and without tax when the cart is available and a country is passed when listing products", async () => {
        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&cart_id=${euCart.id}&country_code=it`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 45,
                calculated_amount_with_tax: 45,
              }),
            }),
          ])
        )

        // TODO: Return an integer instead of a float for the pricing
        expect(
          products[0].variants[0].calculated_price.calculated_amount_without_tax.toFixed(
            1
          )
        ).toEqual("40.9")
      })
      it("should return prices with and without tax when the cart context is available when listing products", async () => {
        await api.post(
          `/store/carts/${euCart.id}`,
          {
            shipping_address: {
              country_code: "it",
            },
          },
          storeHeaders
        )

        const products = (
          await api.get(
            `/store/products?fields=id,*variants.calculated_price&cart_id=${euCart.id}`,
            storeHeaders
          )
        ).data.products

        expect(products.length).toBe(2)
        expect(products[0].variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 45,
                calculated_amount_with_tax: 45,
              }),
            }),
          ])
        )

        // TODO: Return an integer instead of a float for the pricing
        expect(
          products[0].variants[0].calculated_price.calculated_amount_without_tax.toFixed(
            1
          )
        ).toEqual("40.9")
      })
      it("should not return tax pricing if the context is not sufficient when fetching a single product", async () => {
        const product = (
          await api.get(
            `/store/products/${product1.id}?fields=id,*variants.calculated_price&region_id=${usRegion.id}`,
            storeHeaders
          )
        ).data.product

        expect(product.variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_with_tax"
        )
        expect(product.variants[0].calculated_price).not.toHaveProperty(
          "calculated_amount_without_tax"
        )

        expect(product.variants[0].calculated_price).not.toHaveProperty(
          "original_amount_with_tax"
        )
        expect(product.variants[0].calculated_price).not.toHaveProperty(
          "original_amount_without_tax"
        )
      })
      it("should return prices with and without tax for a tax inclusive region when fetching a single product", async () => {
        const product = (
          await api.get(
            `/store/products/${product1.id}?fields=id,*variants.calculated_price&region_id=${euRegion.id}&country_code=it`,
            storeHeaders
          )
        ).data.product

        expect(product.variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              calculated_price: expect.objectContaining({
                currency_code: "eur",
                calculated_amount: 45,
                calculated_amount_with_tax: 45,
              }),
            }),
          ])
        )

        // TODO: Return an integer instead of a float for the pricing
        expect(
          product.variants[0].calculated_price.calculated_amount_without_tax.toFixed(
            1
          )
        ).toEqual("40.9")
      })
}
