import fs from "node:fs/promises"
import path, { dirname, extname } from "node:path"
import { fileURLToPath } from "node:url"
import {csv2json, json2csv} from "./csv.mjs"

const __dirname = dirname(fileURLToPath(import.meta.url))

// The pinned spec imports both names from @medusajs/utils. The contract runner installs
// axios, expect and qs only, so these carry the two strings the spec interpolates into the
// notification event name it waits for.
const Modules = { NOTIFICATION: "notification" }
const CommonEvents = { CREATED: "created" }

// TestEventUtils.waitSubscribersExecution subscribes to the in-process event bus of the
// Jest runner. Both servers here are reached over HTTP, so the runner watches the persisted
// effect of the same event and hands back the promise each case awaits.
const TestEventUtils = {
  waitSubscribersExecution(event, eventBus) {
    return eventBus.wait(event)
  },
}

const UNALLOWED_EXPORTED_COLUMNS = [
  "Product Is Giftcard",
  "Product Created At",
  "Product Updated At",
  "Product Deleted At",
  "Variant Product Id",
  "Variant Created At",
  "Variant Updated At",
  "Variant Deleted At",
]

export function cases({api,adminHeaders,fileModule,eventBus,baseCollection,baseType,baseTag1,baseTag3,newTag,shippingProfile,baseProduct,baseRegion,baseCategory}) {
  // Upstream copies adminHeaders.headers because its helper holds plain headers. The
  // harness adminHeaders is already an axios request config (bearer identity on Admin, the
  // disposable API key on Medusa), so the whole config is the upload request's meta.
  const getUploadReq = (file) => {
    return {
      body: {
        file_key: file.key,
        originalname: file.name,
        extension: extname(file.name),
        size: file.size,
        mime_type: "text/csv",
      },
      meta: { ...adminHeaders },
    }
  }

  function prepareCSVForImport(fileContents, delimiter = ",") {
    const CSVFileAsJSON = csv2json(fileContents, {
      delimiter: { field: delimiter },
    })
    CSVFileAsJSON.forEach((row) => {
      UNALLOWED_EXPORTED_COLUMNS.forEach((col) => {
        delete row[col]
      })
    })

    return json2csv(CSVFileAsJSON)
  }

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

        const csvContents = prepareCSVForImport(fileContent, ",")
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api.post(
          "/admin/products/imports",
          body,
          meta
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()
        expect(batchJobRes.data.summary).toEqual({
          toCreate: 0,
          toUpdate: 1,
        })

        await api.post(
          `/admin/products/imports/${transactionId}/confirm`,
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
      it("should import region prices in the format written by the product export", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const csvContents = json2csv([
          {
            "Product Handle": "region-price-product",
            "Product Title": "Region price product",
            "Shipping Profile Id": shippingProfile.id,
            "Variant Title": "S",
            "Variant Option 1 Name": "Size",
            "Variant Option 1 Value": "S",
            "Variant Price EUR": 30,
            "Variant Price Test region [USD]": 45,
          },
        ])
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api.post(
          "/admin/products/imports",
          body,
          meta
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()

        await api.post(
          `/admin/products/imports/${transactionId}/confirm`,
          {},
          meta
        )

        await subscriberExecution
        const [product] = (
          await api.get(
            "/admin/products?handle=region-price-product",
            adminHeaders
          )
        ).data.products

        expect(product.variants[0].prices).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              currency_code: "eur",
              amount: 30,
              rules: {},
            }),
            expect.objectContaining({
              currency_code: "usd",
              amount: 45,
              rules: { region_id: baseRegion.id },
            }),
          ])
        )
        expect(product.variants[0].prices).toHaveLength(2)
      })
      it("should update region prices of an existing variant in the format written by the product export", async () => {
        const variantId = baseProduct.variants[0].id
        await api.post(
          `/admin/products/${baseProduct.id}/variants/${variantId}`,
          {
            prices: [
              { currency_code: "usd", amount: 100 },
              {
                currency_code: "usd",
                amount: 40,
                rules: { region_id: baseRegion.id },
              },
            ],
          },
          adminHeaders
        )

        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const csvContents = json2csv([
          {
            "Product Id": baseProduct.id,
            "Product Handle": baseProduct.handle,
            "Product Title": baseProduct.title,
            "Variant Id": variantId,
            "Variant Title": baseProduct.variants[0].title,
            "Variant Price USD": 110,
            "Variant Price Test Region [USD]": 55,
          },
        ])
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api.post(
          "/admin/products/imports",
          body,
          meta
        )

        const transactionId = batchJobRes.data.transaction_id
        expect(transactionId).toBeTruthy()
        expect(batchJobRes.data.summary).toEqual({ toCreate: 0, toUpdate: 1 })

        await api.post(
          `/admin/products/imports/${transactionId}/confirm`,
          {},
          meta
        )

        await subscriberExecution
        const product = (
          await api.get(`/admin/products/${baseProduct.id}`, adminHeaders)
        ).data.product
        const variant = product.variants.find((v) => v.id === variantId)

        expect(variant.prices).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              currency_code: "usd",
              amount: 110,
              rules: {},
            }),
            expect.objectContaining({
              currency_code: "usd",
              amount: 55,
              rules: { region_id: baseRegion.id },
            }),
          ])
        )
        expect(variant.prices).toHaveLength(2)
      })
      it("should complain about region prices for a non-existent region", async () => {
        const csvContents = json2csv([
          {
            "Product Handle": "region-price-product",
            "Product Title": "Region price product",
            "Variant Title": "S",
            "Variant Price Nonexistent [EUR]": 30,
          },
        ])
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api
          .post("/admin/products/imports", body, meta)
          .catch((e) => e)

        expect(batchJobRes.response.status).toEqual(400)
        expect(batchJobRes.response.data.message).toContain(
          'Region with name "nonexistent" not found, used by "variant price nonexistent [eur]"'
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

        const csvContents = prepareCSVForImport(fileContent, ",")
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api
          .post("/admin/products/imports", body, meta)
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

        const csvContents = prepareCSVForImport(fileContent, ",")
        const { id } = await fileModule.createFiles({
          filename: "test.csv",
          content: csvContents,
          mimeType: "text/csv",
        })

        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: id,
          size: csvContents.length,
        })

        const batchJobRes = await api
          .post("/admin/products/imports", body, meta)
          .catch((e) => e)

        expect(batchJobRes.response.data.message).toEqual(
          'Invalid column name(s) "Product field"'
        )
      })
      it("should handle error when the source file does not exists", async () => {
        const { body, meta } = getUploadReq({
          name: "test.csv",
          key: "test.csv",
          size: 0,
        })

        const batchJobRes = await api
          .post("/admin/products/imports", body, meta)
          .catch((e) => e)

        expect(batchJobRes.response.data.message).toEqual(
          "An unknown error occurred."
        )
      })
}
