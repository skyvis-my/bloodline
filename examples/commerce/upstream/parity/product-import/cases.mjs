import {it} from "node:test"
import {expect} from "expect"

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
