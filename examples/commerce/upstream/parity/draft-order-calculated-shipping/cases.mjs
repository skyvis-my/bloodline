import {it} from "node:test"
import {expect} from "expect"

export function cases({calculatedShippingOption,flatShippingOption,PRICE_PER_ITEM,beginEdit,addItem,addShippingMethod,confirmEdit,getDraftOrder}) {
      it("adds a calculated shipping option using the provider-calculated price", async () => {
        await beginEdit()
        await addItem(2)

        const response = await addShippingMethod(calculatedShippingOption.id)
        expect(response.status).toBe(200)

        await confirmEdit()

        const order = await getDraftOrder()
        expect(order.shipping_methods).toHaveLength(1)
        expect(order.shipping_methods[0]).toEqual(
          expect.objectContaining({
            shipping_option_id: calculatedShippingOption.id,
            amount: 2 * PRICE_PER_ITEM,
            is_custom_amount: false,
          })
        )
      })
      it("uses the custom amount when one is provided for a calculated option", async () => {
        await beginEdit()
        await addItem(2)
        await addShippingMethod(calculatedShippingOption.id, 99)
        await confirmEdit()

        const order = await getDraftOrder()
        expect(order.shipping_methods[0]).toEqual(
          expect.objectContaining({
            shipping_option_id: calculatedShippingOption.id,
            amount: 99,
            is_custom_amount: true,
          })
        )
      })
      it("adds a flat-rate shipping option", async () => {
        await beginEdit()
        await addItem(2)
        await addShippingMethod(flatShippingOption.id)
        await confirmEdit()

        const order = await getDraftOrder()
        expect(order.shipping_methods[0]).toEqual(
          expect.objectContaining({
            shipping_option_id: flatShippingOption.id,
            amount: 5,
          })
        )
      })
      it("refreshes the calculated shipping price when items are added", async () => {
        await beginEdit()
        await addItem(2)
        await addShippingMethod(calculatedShippingOption.id)

        // Adding more items should re-run the provider calculation against the
        // updated item count (2 + 3 = 5 items).
        await addItem(3)
        await confirmEdit()

        const order = await getDraftOrder()
        expect(order.shipping_methods[0]).toEqual(
          expect.objectContaining({
            shipping_option_id: calculatedShippingOption.id,
            amount: 5 * PRICE_PER_ITEM,
            is_custom_amount: false,
          })
        )
      })
      it("refreshes an already-applied calculated method when a later edit changes items", async () => {
        // Edit 1: add item qty 2 + calculated shipping, confirm (amount = 3).
        await beginEdit()
        await addItem(2)
        await addShippingMethod(calculatedShippingOption.id)
        await confirmEdit()

        let order = await getDraftOrder()
        expect(order.shipping_methods[0].amount).toBe(2 * PRICE_PER_ITEM)

        // Edit 2: add more items (total qty 5), confirm WITHOUT touching shipping.
        await beginEdit()
        await addItem(3)
        await confirmEdit()

        order = await getDraftOrder()
        expect(order.shipping_methods).toHaveLength(1)
        expect(order.shipping_methods[0]).toEqual(
          expect.objectContaining({
            shipping_option_id: calculatedShippingOption.id,
            amount: 5 * PRICE_PER_ITEM,
            is_custom_amount: false,
          })
        )
      })
      it("refreshes the pending shipping method amount in the preview before confirm", async () => {
        await beginEdit()
        await addItem(2)

        const afterShipping = (
          await addShippingMethod(calculatedShippingOption.id)
        ).data.draft_order_preview
        expect(afterShipping.shipping_methods[0].amount).toBe(
          2 * PRICE_PER_ITEM
        )

        // Adding more items refreshes the pending action amount in the SAME
        // edit; the returned preview reflects it without confirming.
        const afterMoreItems = (await addItem(3)).data.draft_order_preview
        expect(afterMoreItems.shipping_methods[0].amount).toBe(
          5 * PRICE_PER_ITEM
        )
      })
}
