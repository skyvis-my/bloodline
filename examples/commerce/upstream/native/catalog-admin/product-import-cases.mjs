import {it} from "node:test"
import {expect} from "expect"

// Every body below is byte-verbatim from the pinned commit in ../../sources.json, lines 477-592
// of integration-tests/http/__tests__/product/admin/product-import.spec.ts, with the upstream
// indentation kept. ./product-import.test.mjs passes each free identifier below and builds all
// of the records through Admin HTTP.
//
// The spec pulls TestEventUtils from @medusajs/test-utils and Modules with CommonEvents from
// @medusajs/utils, and it uploads through form-data. The contract runner locks axios, expect and
// qs only, so the runner supplies local shims of the same call shape: a hand-written multipart
// body for the one file part, and a wait on the persisted Admin notification that the import
// completion subscriber writes, because no HTTP runner holds the server event bus.
//
// fs, path and __dirname are the node builtins the bodies already call, with __dirname aimed at
// the reused fixtures in ../../parity/product-import/__fixtures__ instead of a copied directory.
export function cases({api,adminHeaders,fs,path,__dirname,getUploadReq,prepareCSVForImport,TestEventUtils,eventBus,Modules,CommonEvents,baseProduct,baseCollection,baseType,baseCategory,baseTag1,baseTag3,newTag,shippingProfile}) {
      it("should import product with categories", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        let fileContent = await fs.readFile(
          path.join(__dirname, "__fixtures__", "product-with-categories.csv"),
          { encoding: "utf-8" }
        )

        fileContent = fileContent.replace(/prod_\w*\d*/g, baseProduct.id)
        fileContent = fileContent.replace(/pcol_\w*\d*/g, baseCollection.id)
        fileContent = fileContent.replace(/ptyp_\w*\d*/g, baseType.id)
        fileContent = fileContent.replace(/pcat_\w*\d*/g, baseCategory.id)
        fileContent = fileContent.replace(/tag-123/g, baseTag1.id)
        fileContent = fileContent.replace(/tag-456/g, baseTag3.id)
        fileContent = fileContent.replace(/new-tag/g, newTag.id)

        fileContent = fileContent.replace(
          /import-shipping-profile*/g,
          shippingProfile.id
        )

        const { form, meta } = getUploadReq({
          name: "test.csv",
          content: prepareCSVForImport(fileContent),
        })

        const batchJobRes = await api.post("/admin/products/import", form, meta)

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()
        expect(batchJobRes.data.summary).toEqual({
          toCreate: 0,
          toUpdate: 1,
        })

        await api.post(
          `/admin/products/import/${transactionId}/confirm`,
          {},
          meta
        )

        await subscriberExecution
        const dbProducts = (
          await api.get("/admin/products?fields=*categories", adminHeaders)
        ).data.products

        expect(dbProducts).toHaveLength(1)
        expect(dbProducts[0]).toEqual(
          expect.objectContaining({
            id: baseProduct.id,
            categories: [expect.objectContaining({ id: baseCategory.id })],
          })
        )
      })
      it("should complain about non-existent fields being present in the CSV", async () => {
        let fileContent = await fs.readFile(
          path.join(__dirname, "__fixtures__", "unrelated-column.csv"),
          { encoding: "utf-8" }
        )

        fileContent = fileContent.replace(/pcol_\w*\d*/g, baseCollection.id)
        fileContent = fileContent.replace(/ptyp_\w*\d*/g, baseType.id)
        fileContent = fileContent.replace(/tag-123/g, baseTag1.id)
        fileContent = fileContent.replace(/tag-456/g, baseTag3.id)
        fileContent = fileContent.replace(/new-tag/g, newTag.id)

        fileContent = fileContent.replace(
          /import-shipping-profile*/g,
          shippingProfile.id
        )

        const { form, meta } = getUploadReq({
          name: "test.csv",
          content: prepareCSVForImport(fileContent),
        })

        const batchJobRes = await api
          .post("/admin/products/import", form, meta)
          .catch((e) => e)

        expect(batchJobRes.response.data.message).toEqual(
          'Invalid column name(s) "Some field"'
        )
      })
      it("should successfully skip non-existent product fields being present in the CSV", async () => {
        let fileContent = await fs.readFile(
          path.join(__dirname, "__fixtures__", "invalid-column.csv"),
          { encoding: "utf-8" }
        )

        fileContent = fileContent.replace(/pcol_\w*\d*/g, baseCollection.id)
        fileContent = fileContent.replace(/ptyp_\w*\d*/g, baseType.id)

        fileContent = fileContent.replace(
          /import-shipping-profile*/g,
          shippingProfile.id
        )

        const { form, meta } = getUploadReq({
          name: "test.csv",
          content: prepareCSVForImport(fileContent),
        })

        const batchJobRes = await api
          .post("/admin/products/import", form, meta)
          .catch((e) => e)

        expect(batchJobRes.response.data.message).toEqual(
          'Invalid column name(s) "Product field"'
        )
      })
}
