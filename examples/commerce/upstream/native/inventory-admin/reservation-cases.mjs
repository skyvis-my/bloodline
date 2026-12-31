import {it as test} from "node:test"
import {expect} from "expect"

// The pinned bodies read reservationId as a lexical capture and the runner cannot
// reach into cases(), so the fixture seam lives beside the shim that replays the
// upstream beforeAll and per-group beforeEach state before each row runs.
let fixtures = async () => {
  throw new Error("reservation fixtures are not bound")
}
let reservationId
let row = 0

export function bind(fn) {
  fixtures = fn
}

function it(title, body) {
  const pinned = row++
  test(title, async (context) => {
    reservationId = await fixtures(pinned)
    await body(context)
  })
}

export function cases({api,adminHeaders,inventoryItem1,stockLocation1,getLevel,inventoryService}) {
      it("should create a reservation item", async () => {
        const reservationResponse = await api.post(
          `/admin/reservations`,
          {
            line_item_id: "line-item-id-1",
            inventory_item_id: inventoryItem1.id,
            location_id: stockLocation1.id,
            description: "test description",
            quantity: 1,
          },
          adminHeaders
        )

        expect(reservationResponse.status).toEqual(200)
        expect(reservationResponse.data.reservation).toEqual(
          expect.objectContaining({
            line_item_id: "line-item-id-1",
            inventory_item_id: inventoryItem1.id,
            location_id: stockLocation1.id,
            description: "test description",
            quantity: 1,
          })
        )
      })
      it("should throw if available quantity is less than reservation quantity", async () => {
        const payload = {
          quantity: 10000,
          inventory_item_id: inventoryItem1.id,
          line_item_id: "line-item-id",
          location_id: stockLocation1.id,
        }

        const res = await api
          .post(
            `/admin/reservations?fields=*inventory_item.location_levels`,
            payload,
            adminHeaders
          )
          .catch((err) => err)

        const res1 = await api.get(
          `/admin/inventory-items/${inventoryItem1.id}`,
          adminHeaders
        )

        expect(res.response.status).toBe(400)
        expect(res.response.data).toEqual({
          type: "not_allowed",
          message: `Not enough stock available for item ${inventoryItem1.id} at location ${stockLocation1.id}`,
        })
      })
      it("should throw if available quantity is less than reservation quantity", async () => {
        const payload = { quantity: 100000 }
        const res = await api
          .post(`/admin/reservations/${reservationId}`, payload, adminHeaders)
          .catch((err) => err)

        expect(res.response.status).toBe(400)
        expect(res.response.data).toEqual({
          type: "not_allowed",
          message: `Not enough stock available for item ${inventoryItem1.id} at location ${stockLocation1.id}`,
        })
      })
      it("should update a reservation item description", async () => {
        const reservationResponse = await api.post(
          `/admin/reservations/${reservationId}`,
          {
            description: "test description 1",
          },
          adminHeaders
        )

        expect(reservationResponse.status).toEqual(200)
        expect(reservationResponse.data.reservation).toEqual(
          expect.objectContaining({
            description: "test description 1",
          })
        )
      })
      it("should update a reservation item", async () => {
        const reservationResponse = await api.post(
          `/admin/reservations/${reservationId}`,
          {
            quantity: 3,
          },
          adminHeaders
        )

        expect(reservationResponse.status).toEqual(200)
        expect(reservationResponse.data.reservation).toEqual(
          expect.objectContaining({
            quantity: 3,
          })
        )
      })
      it("should update a reservation item", async () => {
        const reservationResponse = await api.delete(
          `/admin/reservations/${reservationId}`,
          adminHeaders
        )

        expect(reservationResponse.status).toEqual(200)
        expect(reservationResponse.data).toEqual(
          expect.objectContaining({
            id: reservationId,
            object: "reservation",
            deleted: true,
          })
        )

        let error
        await api
          .get(`/admin/reservations/${reservationId}`, adminHeaders)
          .catch((err) => {
            error = err
          })

        expect(error.response.status).toBe(404)
      })
        it("should restore reserved_quantity to its pre-deletion value after a soft-delete/restore cycle", async () => {
          const before = await getLevel()
          expect(before.reserved_quantity).toBe(5)
          expect(before.available_quantity).toBe(5)

          await inventoryService.softDeleteReservationItems([reservationId])

          const afterDelete = await getLevel()
          expect(afterDelete.reserved_quantity).toBe(0)

          await inventoryService.restoreReservationItems([reservationId])

          const afterRestore = await getLevel()

          expect(afterRestore.reserved_quantity).toBe(5)
          expect(afterRestore.available_quantity).toBe(5)
        })
        it("should not accumulate negative reserved_quantity across repeated soft-delete/restore cycles", async () => {
          for (let i = 0; i < 3; i++) {
            await inventoryService.softDeleteReservationItems([reservationId])
            await inventoryService.restoreReservationItems([reservationId])
          }

          // Final deletion: leaves no visible reservation records.
          await inventoryService.softDeleteReservationItems([reservationId])

          const reservations = await api.get(
            `/admin/reservations?inventory_item_id[]=${inventoryItem1.id}`,
            adminHeaders
          )
          expect(reservations.data.reservations).toHaveLength(0)

          const level = await getLevel()

          expect(level.reserved_quantity).toBe(0)
          expect(level.available_quantity).toBe(10)
        })
}
