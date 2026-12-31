import {it} from "node:test"
import {expect} from "expect"

// Every body below is byte-verbatim from the pinned commit in ../../sources.json, lines 671-717,
// 719-760 and 812-835 of integration-tests/http/__tests__/product/admin/product-import.spec.ts,
// with the upstream indentation kept. ./product-import-options.test.mjs passes each free identifier
// below and carries the two pinned helpers these bodies call, buildCsvWithOptionMeta (609-656) and
// importAndConfirm (658-669), from the same file.
//
// The fourth body of that group, 762-810, is not here: it calls
// batchProductsWorkflow(getContainer()).run(...) from @medusajs/core-flows, an in-process workflow
// that no Admin route reproduces. Porting it would mean replacing the call under test.
//
// This file is .mts because the pinned bodies annotate callbacks such as (p: any) and (o: any).
export function cases({api,adminHeaders,TestEventUtils,eventBus,Modules,CommonEvents,buildCsvWithOptionMeta,importAndConfirm}) {
        it("links to an existing global option when Variant Option N Id is provided", async () => {
          const subscriberExecution = TestEventUtils.waitSubscribersExecution(
            `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
            eventBus
          )

          const globalSize = (
            await api.post(
              "/admin/product-options",
              {
                title: "size",
                values: ["large", "small"],
                is_exclusive: false,
              },
              adminHeaders
            )
          ).data.product_option

          const csv = await buildCsvWithOptionMeta({
            option1Id: globalSize.id,
          })

          await importAndConfirm(csv)
          await subscriberExecution

          const products = (
            await api.get(
              "/admin/products?fields=*options,*options.values",
              adminHeaders
            )
          ).data.products

          // Both products from the fixture should reference the SAME global
          // size option, not a freshly-created exclusive duplicate.
          products.forEach((p: any) => {
            const sizeOption = p.options.find((o: any) => o.title === "size")
            expect(sizeOption.id).toEqual(globalSize.id)
            expect(sizeOption.is_exclusive).toBe(false)
          })

          // No new "size" options were created.
          const sizeOptions = (
            await api.get("/admin/product-options?title=size", adminHeaders)
          ).data.product_options
          expect(sizeOptions).toHaveLength(1)
          expect(sizeOptions[0].id).toEqual(globalSize.id)
        })
        it("creates a global (non-exclusive) option when Is Exclusive is false and no Id is provided", async () => {
          const subscriberExecution = TestEventUtils.waitSubscribersExecution(
            `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
            eventBus
          )

          // Import a single new product whose "color" option has Is Exclusive =
          // false and no Id. With no Id the option is created.
          const csv = await buildCsvWithOptionMeta({
            option2IsExclusive: "false",
            onlyHandle: "proposed-product",
          })

          await importAndConfirm(csv)
          await subscriberExecution

          const products = (
            await api.get(
              "/admin/products?fields=handle,*options",
              adminHeaders
            )
          ).data.products
          const product = products.find(
            (p: any) => p.handle === "proposed-product"
          )

          const colorOption = product.options.find(
            (o: any) => o.title === "color"
          )
          expect(colorOption).toBeTruthy()
          expect(colorOption.is_exclusive).toBe(false)

          // Exactly one global "color" option exists — the one just created.
          const colorOptions = (
            await api.get(
              "/admin/product-options?title=color&is_exclusive=false",
              adminHeaders
            )
          ).data.product_options
          expect(colorOptions).toHaveLength(1)
          expect(colorOptions[0].id).toEqual(colorOption.id)
        })
        it("creates an exclusive option per product when no Id and no Is Exclusive are provided (default)", async () => {
          const subscriberExecution = TestEventUtils.waitSubscribersExecution(
            `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
            eventBus
          )

          const csv = await buildCsvWithOptionMeta({})

          await importAndConfirm(csv)
          await subscriberExecution

          // Without an id, each imported product gets its own exclusive
          // "color" option. The fixture imports two products.
          const colorOptions = (
            await api.get(
              "/admin/product-options?title=color&is_exclusive=true",
              adminHeaders
            )
          ).data.product_options
          expect(colorOptions.length).toBeGreaterThanOrEqual(2)
          colorOptions.forEach((opt: any) => {
            expect(opt.is_exclusive).toBe(true)
          })
        })
}
