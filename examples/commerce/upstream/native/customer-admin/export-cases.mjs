// Admin customer export bodies, pinned byte for byte to the commit in ../../sources.json:
// integration-tests/http/__tests__/customer/admin/customer-export.spec.ts, the three declarations at
// lines 81-137, 139-174 and 176-217. Nothing inside these bodies is edited, so every name they read
// arrives from the runner in ./export.test.mjs.
//
// The pinned suite blocks on the in-process event bus and then reads the exported file off the Jest
// host's temporary directory with fs/promises, decoding csv with json-2-csv. Both servers here are
// separate processes reached over Admin HTTP, so the runner hands in an eventBus that watches the
// Admin notification feed, a readExportFile that fetches the stored artifact, and a csv2json with
// the same RFC 4180 splitting and JSON.parse-with-string-fallback typing as the pinned package.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,customer,otherCustomer,Modules,CommonEvents,TestEventUtils,eventBus,readExportFile,csv2json}) {
      it("should export a JSON file with the customer's PII and addresses", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const res = await api.post(
          `/admin/customers/export?id=${customer.id}&fields=*addresses`,
          { format: "json" },
          adminHeaders
        )

        expect(res.data.transaction_id).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications.length).toBe(1)
        expect(notifications[0]).toEqual(
          expect.objectContaining({
            data: expect.objectContaining({
              title: "Customer export",
              description: "Customer export completed successfully!",
              file: expect.objectContaining({
                url: expect.stringContaining("-customer-exports.json"),
                filename: expect.any(String),
                mimeType: "application/json",
              }),
            }),
          })
        )

        const contents = JSON.parse(
          await readExportFile(notifications[0].data.file.url)
        )

        expect(contents).toHaveLength(1)
        expect(contents[0]).toEqual(
          expect.objectContaining({
            id: customer.id,
            email: "jane@example.com",
            first_name: "Jane",
            last_name: "Doe",
            company_name: "Acme",
            addresses: expect.arrayContaining([
              expect.objectContaining({
                address_1: "123 Main St",
                city: "Berlin",
                country_code: "de",
                postal_code: "10115",
              }),
            ]),
          })
        )
      })
      it("should export a CSV file when the format is csv", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const res = await api.post(
          `/admin/customers/export?id=${customer.id}`,
          { format: "csv" },
          adminHeaders
        )

        expect(res.data.transaction_id).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications[0].data.file.mimeType).toBe("text/csv")
        expect(notifications[0].data.file.url).toContain(
          "-customer-exports.csv"
        )

        const rows = csv2json(
          await readExportFile(notifications[0].data.file.url)
        )

        expect(rows).toHaveLength(1)
        expect(rows[0]).toEqual(
          expect.objectContaining({
            id: customer.id,
            email: "jane@example.com",
          })
        )
      })
      it("should export a file containing all customers when no id is provided", async () => {
        const subscriberExecution = TestEventUtils.waitSubscribersExecution(
          `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`,
          eventBus
        )

        const res = await api.post(
          `/admin/customers/export`,
          { format: "csv" },
          adminHeaders
        )

        expect(res.data.transaction_id).toBeTruthy()

        await subscriberExecution
        const notifications = (
          await api.get("/admin/notifications", adminHeaders)
        ).data.notifications

        expect(notifications[0].data.file.mimeType).toBe("text/csv")
        expect(notifications[0].data.file.url).toContain(
          "-customer-exports.csv"
        )

        const rows = csv2json(
          await readExportFile(notifications[0].data.file.url)
        )

        expect(rows).toHaveLength(2)
        expect(rows).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: customer.id,
              email: "jane@example.com",
            }),
            expect.objectContaining({
              id: otherCustomer.id,
              email: "john@example.com",
            }),
          ])
        )
      })
}
