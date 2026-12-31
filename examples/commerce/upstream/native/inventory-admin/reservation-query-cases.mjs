import {it as test} from "node:test"
import {expect} from "expect"

// The fifteen pinned bodies are the GET /admin/reservations list, free-text search and
// operator-filter lane of reservations/admin/reservations.spec.ts, kept byte-exact from the
// pinned commit. Upstream files the two holds in the group beforeEach and every body reads
// them as lexical captures, so the row names below are rebound per test by the shim rather
// than handed to cases() once at registration; the beforeAll fixtures (the client, the admin
// headers, both inventory items and the first stock location) stay parameters.
let fixtures = async () => {
  throw new Error("reservation-query fixtures are not bound")
}
let reservation
let reservation2

export function bind(fn) {
  fixtures = fn
}

function it(title, body) {
  test(title, async (context) => {
    const held = await fixtures()
    reservation = held.reservation
    reservation2 = held.reservation2
    await body(context)
  })
}

export function cases({api,adminHeaders,inventoryItem1,inventoryItem2,stockLocation1}) {
      it("lists reservation items", async () => {
        const reservationsRes = await api
          .get(`/admin/reservations`, adminHeaders)
          .catch(console.warn)

        expect(reservationsRes.data.reservations.length).toBe(2)
        expect(reservationsRes.data.reservations).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: reservation.id,
            }),
            expect.objectContaining({
              id: reservation2.id,
            }),
          ])
        )
      })
      it("lists reservation items with free text search on SKU on inventory item", async () => {
        const reservationsRes = await api
          .get(`/admin/reservations?q=second`, adminHeaders)
          .catch(console.warn)

        expect(reservationsRes.data.reservations.length).toBe(1)
        expect(reservationsRes.data.reservations).toEqual([
          {
            id: reservation2.id,
            created_at: expect.any(String),
            description: "test description",
            inventory_item: {
              created_at: expect.any(String),
              description: null,
              height: null,
              hs_code: "hs001",
              id: inventoryItem2.id,
              length: null,
              material: null,
              metadata: null,
              mid_code: null,
              origin_country: "UK",
              requires_shipping: true,
              unit_of_measure: null,
              reserved_quantity: 1,
              sku: "second",
              stocked_quantity: 100,
              thumbnail: null,
              title: null,
              updated_at: expect.any(String),
              weight: null,
              width: null,
            },
            inventory_item_id: inventoryItem2.id,
            line_item_id: "line-item-id-2",
            location_id: stockLocation1.id,
            metadata: null,
            quantity: 1,
            updated_at: expect.any(String),
          },
        ])
      })
      it("lists reservation items with free text search on description", async () => {
        const reservationsRes = await api
          .get(`/admin/reservations?q=test`, adminHeaders)
          .catch(console.warn)

        expect(reservationsRes.data.reservations.length).toBe(1)
        expect(reservationsRes.data.reservations).toEqual([
          {
            id: reservation2.id,
            created_at: expect.any(String),
            description: "test description",
            inventory_item: {
              created_at: expect.any(String),
              description: null,
              height: null,
              hs_code: "hs001",
              id: inventoryItem2.id,
              length: null,
              material: null,
              metadata: null,
              mid_code: null,
              origin_country: "UK",
              requires_shipping: true,
              unit_of_measure: null,
              reserved_quantity: 1,
              sku: "second",
              stocked_quantity: 100,
              thumbnail: null,
              title: null,
              updated_at: expect.any(String),
              weight: null,
              width: null,
            },
            inventory_item_id: inventoryItem2.id,
            line_item_id: "line-item-id-2",
            location_id: stockLocation1.id,
            metadata: null,
            quantity: 1,
            updated_at: expect.any(String),
          },
        ])
      })
      it("lists reservations with inventory_items", async () => {
        const res = await api.get(
          `/admin/reservations?fields=%2binventory_item.*`,
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.reservations.length).toEqual(2)
        expect(res.data.reservations).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              inventory_item: expect.objectContaining({
                id: inventoryItem1.id,
              }),
            }),
            expect.objectContaining({
              inventory_item: expect.objectContaining({
                id: inventoryItem2.id,
              }),
            }),
          ])
        )
      })
        it("filters by location", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?location_id[]=${stockLocation1.id}`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(2)
          expect(reservationsRes.data.reservations[0].location_id).toBe(
            stockLocation1.id
          )
        })
        it("filters by itemID", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?inventory_item_id[]=${inventoryItem1.id}`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].inventory_item_id).toBe(
            inventoryItem1.id
          )
        })
        it("filters by quantity", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?quantity[$gt]=1`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation.id)
        })
        it("filters by date", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?created_at[$gte]=${new Date(
              reservation2.created_at
            ).toISOString()}`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation2.id)
        })
        it("filters by description using equals", async () => {
          const reservationsRes = await api
            .get(
              `/admin/reservations?description=test%20description`,
              adminHeaders
            )
            .catch(console.warn)

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation2.id)
        })
        it("filters by description using equals removes results", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?description=description`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(0)
        })
        it("filters by description using contains", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?description[$ilike]=%descri%`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation2.id)
        })
        it("filters by description using starts_with", async () => {
          const reservationsRes = await api
            .get(`/admin/reservations?description[$ilike]=test%`, adminHeaders)
            .catch(console.log)

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation2.id)
        })
        it("filters by description using starts_with removes results", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?description[$ilike]=description%`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(0)
        })
        it("filters by description using ends_with", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?description[$ilike]=%test`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(0)
        })
        it("filters by description using ends_with removes results", async () => {
          const reservationsRes = await api.get(
            `/admin/reservations?description[$ilike]=%description`,
            adminHeaders
          )

          expect(reservationsRes.data.reservations.length).toBe(1)
          expect(reservationsRes.data.reservations[0].id).toBe(reservation2.id)
        })
}
