// Pinned upstream bodies for the api-key-links slice: the publishable-key to
// sales-channel link contract, driven against the native server by api-key-links.test.mjs.
//
// Source: Medusa v2.25.6, commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9.
//   integration-tests/http/__tests__/api-key/admin/api-key.spec.ts
//     212-257  link a channel to a publishable key
//     259-293  reject a link request made against a secret key
//     295-319  reject a link request naming an unknown channel
//     321-385  unlink a channel, leaving the key with no channels
//     387-461  revoke and delete a linked key, leaving the channel with no keys
//   integration-tests/http/__tests__/api-key/admin/publishable-key.spec.ts
//     161-177  revoke a publishable key
//     211-235  add two channels to the key scope
//     237-264  remove one channel from the key scope
//     266-295  list the channels a key holds
// From the first indented it(" below to the closing brace this file is byte-identical to
// those ranges, which ./source-check.mjs re-reads from a local clone. Nothing here is
// reformatted, renamed or given an extra await; the missing blank lines between bodies are
// deliberate too, because the pinned ranges are the it() blocks alone and nothing else.
//
// Six names are parameters rather than upstream bindings. api and adminHeaders are the native
// server and its admin token. salesChannel1, salesChannel2 and pubKey1 stand in for the
// beforeEach channels (187-209) and the beforeAll key (16-37) of the publishable-key spec, and
// the runner refreshes all three before every test, because upstream gives each body a
// snapshotted database and a scope assertion is meaningless on a key that already holds links.
// ApiKeyType is the enum both specs import from @medusajs/utils, declared at
// packages/core/utils/src/api-key/api-key-type.ts lines 10 and 14, which the runner passes as
// the two plain strings the HTTP payloads carry.
//
// Deliberately not pinned, each with the reason:
//   api-key.spec.ts 20-80 and 82-124, publishable-key.spec.ts 41-56, 60-70, 72-89, 93-109,
//   113-129 and 133-157: key create, read, update, delete, list and search bodies that hold no
//   channel at all, so they belong to the rest of lane p18_identity rather than to this slice.
//   Rotation: neither spec has a rotation case at this commit, and a repo-wide search for rotate
//   across the api-key tests finds nothing, so it is reported as a gap instead of invented here.
//
// The lone brace under the signature is not a style choice: ./source-check.mjs requires the
// verbatim region to open directly inside the cases() header.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, ApiKeyType, pubKey1, salesChannel1, salesChannel2})
{
      it("should associate sales channels with a publishable API key", async () => {
        const salesChannelRes = await api.post(
          `/admin/sales-channels`,
          {
            name: "Test Sales Channel",
          },
          adminHeaders
        )

        const { sales_channel } = salesChannelRes.data

        const apiKeyRes = await api.post(
          `/admin/api-keys`,
          {
            title: "Test publishable KEY",
            type: ApiKeyType.PUBLISHABLE,
          },
          adminHeaders
        )

        const { api_key } = apiKeyRes.data

        const keyWithChannelsRes = await api.post(
          `/admin/api-keys/${api_key.id}/sales-channels`,
          {
            add: [sales_channel.id],
          },
          adminHeaders
        )

        const keyWithChannels = (
          await api.get(
            `/admin/api-keys/${api_key.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.api_key

        expect(keyWithChannelsRes.status).toEqual(200)
        expect(keyWithChannels.title).toEqual("Test publishable KEY")
        expect(keyWithChannels.sales_channels).toEqual([
          expect.objectContaining({
            id: sales_channel.id,
            name: "Test Sales Channel",
          }),
        ])
      })
      it("should throw if API key is not a publishable key", async () => {
        const salesChannelRes = await api.post(
          `/admin/sales-channels`,
          {
            name: "Test Sales Channel",
          },
          adminHeaders
        )

        const { sales_channel } = salesChannelRes.data

        const apiKeyRes = await api.post(
          `/admin/api-keys`,
          {
            title: "Test secret KEY",
            type: ApiKeyType.SECRET,
          },
          adminHeaders
        )

        const errorRes = await api
          .post(
            `/admin/api-keys/${apiKeyRes.data.api_key.id}/sales-channels`,
            {
              add: [sales_channel.id],
            },
            adminHeaders
          )
          .catch((err) => err)

        expect(errorRes.response.status).toEqual(400)
        expect(errorRes.response.data.message).toEqual(
          "Sales channels can only be associated with publishable API keys"
        )
      })
      it("should throw if sales channel does not exist", async () => {
        const apiKeyRes = await api.post(
          `/admin/api-keys`,
          {
            title: "Test publishable KEY",
            type: ApiKeyType.PUBLISHABLE,
          },
          adminHeaders
        )

        const errorRes = await api
          .post(
            `/admin/api-keys/${apiKeyRes.data.api_key.id}/sales-channels`,
            {
              add: ["phony"],
            },
            adminHeaders
          )
          .catch((err) => err)

        expect(errorRes.response.status).toEqual(400)
        expect(errorRes.response.data.message).toEqual(
          "Sales channels with IDs phony do not exist"
        )
      })
      it("should detach sales channels from a publishable API key", async () => {
        const salesChannelRes = await api.post(
          `/admin/sales-channels`,
          {
            name: "Test Sales Channel",
          },
          adminHeaders
        )

        const { sales_channel } = salesChannelRes.data

        const apiKeyRes = await api.post(
          `/admin/api-keys`,
          {
            title: "Test publishable KEY",
            type: ApiKeyType.PUBLISHABLE,
          },
          adminHeaders
        )

        const { api_key } = apiKeyRes.data

        const keyWithChannelsRes = await api.post(
          `/admin/api-keys/${api_key.id}/sales-channels`,
          {
            add: [sales_channel.id],
          },
          adminHeaders
        )

        const keyWithChannels = (
          await api.get(
            `/admin/api-keys/${api_key.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.api_key

        expect(keyWithChannelsRes.status).toEqual(200)
        expect(keyWithChannels.title).toEqual("Test publishable KEY")
        expect(keyWithChannels.sales_channels).toEqual([
          expect.objectContaining({
            id: sales_channel.id,
            name: "Test Sales Channel",
          }),
        ])

        const keyWithoutChannelsRes = await api.post(
          `/admin/api-keys/${api_key.id}/sales-channels`,
          {
            remove: [sales_channel.id],
          },
          adminHeaders
        )

        const keyWithoutChannels = (
          await api.get(
            `/admin/api-keys/${api_key.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.api_key

        expect(keyWithoutChannelsRes.status).toEqual(200)
        expect(keyWithoutChannels.title).toEqual("Test publishable KEY")
        expect(keyWithoutChannels.sales_channels).toEqual([])
      })
      it("should detach sales channels from a publishable API key on delete", async () => {
        const salesChannelRes = await api.post(
          `/admin/sales-channels`,
          { name: "Test Sales Channel" },
          adminHeaders
        )

        const { sales_channel } = salesChannelRes.data

        const apiKeyRes = await api.post(
          `/admin/api-keys`,
          {
            title: "Test publishable KEY",
            type: ApiKeyType.PUBLISHABLE,
          },
          adminHeaders
        )

        const { api_key } = apiKeyRes.data

        const keyWithChannelsRes = await api.post(
          `/admin/api-keys/${api_key.id}/sales-channels`,
          { add: [sales_channel.id] },
          adminHeaders
        )

        const keyWithChannels = (
          await api.get(
            `/admin/api-keys/${api_key.id}?fields=*sales_channels`,
            adminHeaders
          )
        ).data.api_key

        expect(keyWithChannelsRes.status).toEqual(200)
        expect(keyWithChannels.title).toEqual("Test publishable KEY")
        expect(keyWithChannels.sales_channels).toEqual([
          expect.objectContaining({
            id: sales_channel.id,
            name: "Test Sales Channel",
          }),
        ])

        const revoked = await api.post(
          `/admin/api-keys/${api_key.id}/revoke`,
          {},
          adminHeaders
        )

        expect(revoked.status).toEqual(200)
        expect(revoked.data.api_key).toEqual(
          expect.objectContaining({
            id: api_key.id,
            revoked_by: expect.stringMatching(/^user_*/),
          })
        )
        expect(revoked.data.api_key.revoked_at).toBeTruthy()

        await api.delete(`/admin/api-keys/${api_key.id}`, adminHeaders)

        const deletedApiKeys = await api.get(
          `/admin/api-keys?id=${api_key.id}`,
          adminHeaders
        )

        expect(deletedApiKeys.data.api_keys).toHaveLength(0)

        const fetchedSalesChannel = (
          await api.get(
            `/admin/sales-channels/${sales_channel.id}?fields=*publishable_api_keys`,
            adminHeaders
          )
        ).data.sales_channel

        expect(fetchedSalesChannel.publishable_api_keys).toEqual([])
      })
        it("revoke a publishable key", async () => {
          const response = await api.post(
            `/admin/api-keys/${pubKey1.id}/revoke`,
            {},
            adminHeaders
          )

          expect(response.status).toBe(200)

          expect(response.data.api_key).toMatchObject({
            id: pubKey1.id,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            revoked_by: expect.stringContaining("user_"),
            revoked_at: expect.any(String),
          })
        })
        it("add sales channels to the publishable api key scope", async () => {
          const response = await api.post(
            `/admin/api-keys/${pubKey1.id}/sales-channels`,
            {
              add: [salesChannel1.id, salesChannel2.id],
            },
            adminHeaders
          )

          expect(response.status).toBe(200)
          const keyWithChannels = (
            await api.get(`/admin/api-keys/${pubKey1.id}`, adminHeaders)
          ).data.api_key

          expect(keyWithChannels.sales_channels).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: salesChannel1.id,
              }),
              expect.objectContaining({
                id: salesChannel2.id,
              }),
            ])
          )
        })
        it("remove sales channels from the publishable api key scope", async () => {
          await api.post(
            `/admin/api-keys/${pubKey1.id}/sales-channels`,
            {
              add: [salesChannel1.id, salesChannel2.id],
            },
            adminHeaders
          )

          const response = await api.post(
            `/admin/api-keys/${pubKey1.id}/sales-channels`,
            {
              remove: [salesChannel1.id],
            },
            adminHeaders
          )

          expect(response.status).toBe(200)
          const keyWithChannels = (
            await api.get(`/admin/api-keys/${pubKey1.id}`, adminHeaders)
          ).data.api_key

          expect(keyWithChannels.sales_channels).toEqual([
            expect.objectContaining({
              id: salesChannel2.id,
            }),
          ])
        })
        it("list sales channels from the publishable api key", async () => {
          await api.post(
            `/admin/api-keys/${pubKey1.id}/sales-channels`,
            {
              add: [salesChannel1.id, salesChannel2.id],
            },
            adminHeaders
          )

          const response = await api.get(
            `/admin/api-keys/${pubKey1.id}`,
            adminHeaders
          )

          const salesChannels = response.data.api_key.sales_channels
          expect(response.status).toBe(200)
          expect(salesChannels.length).toEqual(2)
          expect(salesChannels).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: salesChannel1.id,
                name: "test name",
              }),
              expect.objectContaining({
                id: salesChannel2.id,
                name: "test name 2",
              }),
            ])
          )
        })
}
