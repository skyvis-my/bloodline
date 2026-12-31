import {it} from "node:test"
import {expect} from "expect"

// Pinned upstream fulfillment module-service bodies, verbatim from the commit in ../../sources.json.
// The runner supplies service (Admin HTTP) and GeoZoneType; nothing below the header is edited.
export function cases({service, GeoZoneType})
{
        it("should list service zones with a filter", async function () {
          const fulfillmentSet = await service.createFulfillmentSets({
            name: "test",
            type: "test-type",
          })

          const createdZone1 = await service.createServiceZones({
            name: "test",
            fulfillment_set_id: fulfillmentSet.id,
          })
          const createdZone2 = await service.createServiceZones({
            name: "test2",
            fulfillment_set_id: fulfillmentSet.id,
            geo_zones: [
              {
                type: GeoZoneType.COUNTRY,
                country_code: "fr",
              },
            ],
          })

          let listedZones = await service.listServiceZones({
            name: createdZone2.name,
          })

          expect(listedZones).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone2.id }),
            ])
          )
          expect(listedZones).not.toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone1.id }),
            ])
          )

          listedZones = await service.listServiceZones({
            geo_zones: { country_code: "fr" },
          })

          expect(listedZones).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone2.id }),
            ])
          )
          expect(listedZones).not.toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone1.id }),
            ])
          )
        })
        it("should list geo zones with a filter", async function () {
          const fulfillmentSet = await service.createFulfillmentSets({
            name: "test",
            type: "test-type",
          })
          const serviceZone = await service.createServiceZones({
            name: "test",
            fulfillment_set_id: fulfillmentSet.id,
          })

          const createdZone1 = await service.createGeoZones({
            service_zone_id: serviceZone.id,
            type: GeoZoneType.COUNTRY,
            country_code: "fr",
          })
          const createdZone2 = await service.createGeoZones({
            service_zone_id: serviceZone.id,
            type: GeoZoneType.COUNTRY,
            country_code: "us",
          })

          let listedZones = await service.listGeoZones({
            type: createdZone1.type,
          })

          expect(listedZones).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone1.id }),
              expect.objectContaining({ id: createdZone2.id }),
            ])
          )

          listedZones = await service.listGeoZones({
            country_code: createdZone2.country_code,
          })

          expect(listedZones).toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone2.id }),
            ])
          )
          expect(listedZones).not.toEqual(
            expect.arrayContaining([
              expect.objectContaining({ id: createdZone1.id }),
            ])
          )
        })
}
