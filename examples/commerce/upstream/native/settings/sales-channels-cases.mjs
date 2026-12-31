import {it} from "node:test"
import {expect} from "expect"

// Slice sales-channels: the Admin sales-channel settings contract, pinned for the native server.
//
// Byte-identical to Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9),
// integration-tests/http/__tests__/sales-channel/admin/sales-channel.spec.ts, the inclusive
// ranges listed in sales-channels.ranges.json. Verify with:
//
//   node examples/commerce/upstream/native/settings/source-check.mjs /tmp/medusa-ref sales-channels
//
// These are the thirteen bodies parity/sales-channel/ranges.json pins that only read or write
// rows the fixture creates. Left out rather than rewritten, with the blocker named:
// - spec 67-87 ("should list the sales channel"): asserts an unfiltered listing of exactly three
//   rows, "the default sales channel" plus the fixture pair. Market never mints a channel with a
//   store (examples/commerce/admin/channels/stores.blood only stores the id it is handed, and no
//   install SQL seeds public.sales_channel), while the contract database is seeded with the demo
//   tenant's retail and wholesale rows and other native suites leak rows between files. The count
//   is restated against a captured baseline in sales-channels.test.mjs instead.
// - spec 252-278 ("should fail to delete ... default sales channel"): not pinned by any slice.
//   The second store is minted with container.resolve(Modules.STORE), and there is no Market guard
//   to contract-test: examples/commerce/admin/channels/channeledit.blood clears the store_channels
//   link when a channel is retired instead of refusing, and nothing in the Admin routes answers
//   with "Cannot delete default sales channels". A Market-only copy would assert the missing guard
//   as if it were the Medusa behaviour, so it stays unpinned and is reported as a gap.
export function cases({api,adminHeaders,salesChannel1,salesChannel2,product,pubKey1}) {
      it("should retrieve the requested sales channel", async () => {
        const response = await api.get(
          `/admin/sales-channels/${salesChannel1.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toBeTruthy()
        expect(response.data.sales_channel).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            name: salesChannel1.name,
            description: salesChannel1.description,
            created_at: expect.any(String),
            updated_at: expect.any(String),
          })
        )
      })
      it("should list the sales channel using filters", async () => {
        const response = await api.get(
          `/admin/sales-channels?q=2`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channels).toBeTruthy()
        expect(response.data.sales_channels.length).toBe(1)
        expect(response.data).toEqual({
          count: 1,
          limit: 20,
          offset: 0,
          sales_channels: expect.arrayContaining([
            expect.objectContaining({
              id: expect.any(String),
              name: salesChannel2.name,
              description: salesChannel2.description,
              is_disabled: false,
              deleted_at: null,
              created_at: expect.any(String),
              updated_at: expect.any(String),
            }),
          ]),
        })
      })
      it("should list the sales channel using properties filters", async () => {
        const response = await api.get(
          `/admin/sales-channels?name=test+name`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channels).toBeTruthy()
        expect(response.data.sales_channels.length).toBe(1)
        expect(response.data).toEqual({
          count: 1,
          limit: 20,
          offset: 0,
          sales_channels: expect.arrayContaining([
            expect.objectContaining({
              id: expect.any(String),
              name: salesChannel1.name,
              description: salesChannel1.description,
              is_disabled: false,
              deleted_at: null,
              created_at: expect.any(String),
              updated_at: expect.any(String),
            }),
          ]),
        })
      })
      it("should support searching of sales channels", async () => {
        await api.post(
          "/admin/sales-channels",
          { name: "first channel", description: "to fetch" },
          adminHeaders
        )

        await api.post(
          "/admin/sales-channels",
          { name: "second channel", description: "not in response" },
          adminHeaders
        )

        const response = await api.get(
          `/admin/sales-channels?q=fetch`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channels).toEqual([
          expect.objectContaining({
            name: "first channel",
          }),
        ])
      })
      it("updates sales channel properties", async () => {
        const payload = {
          name: "updated name",
          description: "updated description",
          is_disabled: true,
        }

        const response = await api.post(
          `/admin/sales-channels/${salesChannel1.id}`,
          payload,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            name: payload.name,
            description: payload.description,
            is_disabled: payload.is_disabled,
            created_at: expect.any(String),
            updated_at: expect.any(String),
          })
        )
      })
      it("successfully creates a disabled sales channel", async () => {
        const newSalesChannel = {
          name: "sales channel name",
          is_disabled: true,
        }

        const response = await api.post(
          "/admin/sales-channels",
          newSalesChannel,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toBeTruthy()

        expect(response.data).toEqual(
          expect.objectContaining({
            sales_channel: expect.objectContaining({
              name: newSalesChannel.name,
              is_disabled: true,
            }),
          })
        )
      })
      it("successfully creates a sales channel", async () => {
        const newSalesChannel = {
          name: "sales channel name",
          description: "sales channel description",
        }

        const response = await api.post(
          "/admin/sales-channels",
          newSalesChannel,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toBeTruthy()

        expect(response.data).toEqual(
          expect.objectContaining({
            sales_channel: expect.objectContaining({
              name: newSalesChannel.name,
              description: newSalesChannel.description,
              is_disabled: false,
            }),
          })
        )
      })
      it("should delete the requested sales channel", async () => {
        const toDelete = (
          await api.get(
            `/admin/sales-channels/${salesChannel1.id}`,
            adminHeaders
          )
        ).data.sales_channel

        expect(toDelete.id).toEqual(salesChannel1.id)
        expect(toDelete.deleted_at).toEqual(null)

        const response = await api.delete(
          `/admin/sales-channels/${salesChannel1.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          deleted: true,
          id: expect.any(String),
          object: "sales-channel",
        })

        const err = await api
          .get(
            `/admin/sales-channels/${salesChannel1.id}?fields=id,deleted_at`,
            adminHeaders
          )
          .catch((err) => {
            return err
          })

        expect(err.response.data.type).toEqual("not_found")
        expect(err.response.data.message).toEqual(
          `Sales channel with id: ${salesChannel1.id} not found`
        )
      })
      it("should successfully delete channel associations", async () => {
        let location = (
          await api.post(
            `/admin/stock-locations`,
            {
              name: "test location",
            },
            adminHeaders
          )
        ).data.stock_location

        await api.post(
          `/admin/stock-locations/${location.id}/sales-channels`,
          {
            add: [salesChannel1.id, salesChannel2.id],
          },
          adminHeaders
        )

        await api.delete(
          `/admin/sales-channels/${salesChannel1.id}`,
          adminHeaders
        )

        location = (
          await api.get(
            `/admin/stock-locations/${location.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.stock_location

        expect(location.sales_channels).toHaveLength(1)
      })
      it("should add products to a sales channel", async () => {
        const response = await api.post(
          `/admin/sales-channels/${salesChannel1.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            name: "test name",
            description: "test description",
            is_disabled: false,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            deleted_at: null,
          })
        )

        product = (
          await api.get(
            `/admin/products/${product.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.product

        expect(product.sales_channels.length).toBe(1)
        expect(product.sales_channels).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: expect.any(String),
              name: "test name",
              description: "test description",
              is_disabled: false,
            }),
          ])
        )
      })
      it("should remove products from a sales channel", async () => {
        await api.post(
          `/admin/sales-channels/${salesChannel1.id}/products`,
          { add: [product.id] },
          adminHeaders
        )

        product = (
          await api.get(
            `/admin/products/${product.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.product

        expect(product.sales_channels.length).toBe(1)
        expect(product.sales_channels).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: expect.any(String),
              name: "test name",
              description: "test description",
              is_disabled: false,
            }),
          ])
        )

        const response = await api.post(
          `/admin/sales-channels/${salesChannel1.id}/products`,
          { remove: [product.id] },
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.sales_channel).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            name: "test name",
            description: "test description",
            is_disabled: false,
          })
        )

        product = (
          await api.get(
            `/admin/products/${product.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.product

        expect(product.sales_channels.length).toBe(0)
      })
      it("list sales channels from the publishable api key with free text search filter", async () => {
        const response = await api.get(
          `/admin/sales-channels?q=2&publishable_key_id=${pubKey1.id}`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.sales_channels.length).toEqual(1)
        expect(response.data.sales_channels).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: salesChannel2.id,
              deleted_at: null,
              name: "test name 2",
              description: "test description 2",
              is_disabled: false,
            }),
          ])
        )
      })
      it("list sales channels filtered by location_id", async () => {
        const location = (
          await api.post(
            "/admin/stock-locations",
            { name: "Test location" },
            adminHeaders
          )
        ).data.stock_location

        await api.post(
          `/admin/stock-locations/${location.id}/sales-channels`,
          { add: [salesChannel2.id] },
          adminHeaders
        )

        const response = await api.get(
          `/admin/sales-channels?location_id=${location.id}`,
          adminHeaders
        )

        expect(response.status).toBe(200)
        expect(response.data.count).toEqual(1)
        expect(response.data.sales_channels).toEqual([
          expect.objectContaining({ id: salesChannel2.id }),
        ])
      })
}
