// Native Admin location-link contract slice. The body below is a byte-exact copy of the
// Medusa v2.25.6 link-modules spec at commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9, pinned in
// location-link.ranges.json and verified against the git objects by source-check.mjs in this folder.
// Do not edit the pinned region: location-link.test.mjs supplies the sales-location module
// adapters over native HTTP and owns all setup/teardown.
import {it} from "node:test"
import {expect} from "expect"

export function cases({Modules, scService, locationService, remoteLink, remoteQuery, remoteQueryObjectFromString}) {
      it("should query carts, sales channels, customers, regions with remote query", async () => {
        const scWebshop = await scService.createSalesChannels({
          name: "Webshop",
        })

        const scCphStore = await scService.createSalesChannels({
          name: "CPH store",
        })

        const scNycStore = await scService.createSalesChannels({
          name: "NYC store",
        })

        const euWarehouse = await locationService.createStockLocations({
          name: "EU Warehouse",
        })

        const usWarehouse = await locationService.createStockLocations({
          name: "US Warehouse",
        })

        await remoteLink.create([
          {
            [Modules.SALES_CHANNEL]: {
              sales_channel_id: scWebshop.id,
            },
            [Modules.STOCK_LOCATION]: {
              stock_location_id: euWarehouse.id,
            },
          },
          {
            [Modules.SALES_CHANNEL]: {
              sales_channel_id: scCphStore.id,
            },
            [Modules.STOCK_LOCATION]: {
              stock_location_id: euWarehouse.id,
            },
          },
          {
            [Modules.SALES_CHANNEL]: {
              sales_channel_id: scNycStore.id,
            },
            [Modules.STOCK_LOCATION]: {
              stock_location_id: usWarehouse.id,
            },
          },
        ])

        const euStockLocationChannelQuery = remoteQueryObjectFromString({
          entryPoint: "stock_locations",
          fields: ["id", "name", "sales_channels.id", "sales_channels.name"],
          variables: { id: euWarehouse.id },
        })

        const usStockLocationChannelQuery = remoteQueryObjectFromString({
          entryPoint: "stock_locations",
          fields: ["id", "name", "sales_channels.id", "sales_channels.name"],
          variables: { id: usWarehouse.id },
        })

        const euLocations = await remoteQuery(euStockLocationChannelQuery)
        const usLocations = await remoteQuery(usStockLocationChannelQuery)

        expect(euLocations.length).toBe(1)
        expect(euLocations).toEqual([
          expect.objectContaining({
            id: euWarehouse.id,
            sales_channels: [
              expect.objectContaining({ id: scWebshop.id }),
              expect.objectContaining({ id: scCphStore.id }),
            ],
            name: "EU Warehouse",
          }),
        ])

        expect(usLocations.length).toBe(1)
        expect(usLocations).toEqual([
          expect.objectContaining({
            id: usWarehouse.id,
            sales_channels: [expect.objectContaining({ id: scNycStore.id })],
            name: "US Warehouse",
          }),
        ])
      })
}
