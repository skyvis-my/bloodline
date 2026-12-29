import {it} from "node:test"
import {expect} from "expect"

export function cases(service){
      it("should create countries on application start", async () => {
        const countries = await service.listCountries({}, {})
        expect(countries.length).toEqual(250)
      })
      it("should create and list a region", async () => {
        const createdRegion = await service.createRegions({
          name: "Europe",
          currency_code: "EUR",
          automatic_taxes: false,
        })

        expect(createdRegion).toEqual(
          expect.objectContaining({
            id: createdRegion.id,
            name: "Europe",
            currency_code: "eur",
            countries: [],
            automatic_taxes: false,
          })
        )

        const region = await service.retrieveRegion(createdRegion.id, {
          relations: ["countries"],
        })

        expect(region).toEqual(
          expect.objectContaining({
            id: region.id,
            name: "Europe",
            currency_code: "eur",
            countries: [],
          })
        )
      })
      it("should create a region with countries", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        const region = await service.retrieveRegion(createdRegion.id, {
          relations: ["countries"],
        })

        expect(region).toEqual(
          expect.objectContaining({
            id: region.id,
            name: "North America",
            currency_code: "usd",
            automatic_taxes: true,
            countries: [
              expect.objectContaining({
                display_name: "Canada",
                iso_2: "ca",
              }),
              expect.objectContaining({
                display_name: "United States",
                iso_2: "us",
              }),
            ],
          })
        )
      })
      it("should throw when country doesn't exist", async () => {
        await expect(
          service.createRegions({
            name: "North America",
            currency_code: "USD",
            countries: ["neverland"],
          })
        ).rejects.toThrow('Countries with codes: "neverland" do not exist')
      })
      it("should throw when country is already assigned to a region", async () => {
        await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us"],
        })

        await expect(
          service.createRegions({
            name: "United States",
            currency_code: "USD",
            countries: ["us"],
          })
        ).rejects.toThrow(
          'Countries with codes: "us" are already assigned to a region'
        )
      })
      it("should update the region successfully", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        const shouldNotBeChangedRegion = await service.createRegions({
          name: "Europe",
          currency_code: "EUR",
          countries: ["hr"],
        })

        await service.updateRegions(createdRegion.id, {
          name: "Americas",
          currency_code: "MXN",
          countries: ["us", "mx"],
        })

        const latestRegion = await service.retrieveRegion(createdRegion.id, {
          relations: ["countries"],
        })

        const shouldNotBeChangedRegionAfter = await service.retrieveRegion(
          shouldNotBeChangedRegion.id,
          {
            relations: ["countries"],
          }
        )

        expect(latestRegion).toMatchObject({
          id: createdRegion.id,
          name: "Americas",
          currency_code: "mxn",
        })

        expect(
          shouldNotBeChangedRegionAfter.countries.map((c) => c.iso_2)
        ).toEqual(["hr"])

        expect(latestRegion.countries.map((c) => c.iso_2)).toEqual(
          expect.arrayContaining(["mx", "us"])
        )
      })
      it("should update the region without affecting countries if countries are undefined", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        await service.updateRegions(createdRegion.id, {
          name: "Americas",
          currency_code: "MXN",
        })

        const updatedRegion = await service.retrieveRegion(createdRegion.id, {
          relations: ["countries"],
        })

        expect(updatedRegion).toMatchObject({
          id: createdRegion.id,
          name: "Americas",
          currency_code: "mxn",
        })

        expect(updatedRegion.countries.map((c) => c.iso_2)).toEqual([
          "ca",
          "us",
        ])
      })
      it("should remove the countries in a region successfully", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        await service.updateRegions(createdRegion.id, {
          name: "Americas",
          currency_code: "MXN",
          countries: [],
        })

        const updatedRegion = await service.retrieveRegion(createdRegion.id, {
          relations: ["countries"],
        })

        expect(updatedRegion).toMatchObject({
          id: createdRegion.id,
          name: "Americas",
          currency_code: "mxn",
        })

        expect(updatedRegion.countries).toHaveLength(0)
      })
      it("should fail updating the region countries to non-existent ones", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        await expect(
          service.updateRegions(
            { id: createdRegion.id },
            {
              countries: ["us", "neverland"],
            }
          )
        ).rejects.toThrow('Countries with codes: "neverland" do not exist')
      })
      it("should fail updating the region if there are duplicate countries", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        await expect(
          service.updateRegions(
            { id: createdRegion.id },
            {
              countries: ["us", "us"],
            }
          )
        ).rejects.toThrow(
          'Countries with codes: "us" are already assigned to a region'
        )
      })
      it("should unset the region ID on the country when deleting a region", async () => {
        const createdRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        await service.deleteRegions(createdRegion.id)

        const newRegion = await service.createRegions({
          name: "North America",
          currency_code: "USD",
          countries: ["us", "ca"],
        })

        const resp = await service.retrieveRegion(newRegion.id, {
          relations: ["countries"],
        })

        expect(resp.countries).toHaveLength(2)
      })
}
