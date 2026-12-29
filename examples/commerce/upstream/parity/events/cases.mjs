import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,EVENT,status,listFailed,failEvent,eventBus}) {
      it("rejects a retry that selects nothing", async () => {
        await failEvent()

        expect(
          await status(api.post("/admin/events/failed/retry", {}, adminHeaders))
        ).toBe(400)
        expect(
          await status(
            api.post(
              "/admin/events/failed/retry",
              { filters: {} },
              adminHeaders
            )
          )
        ).toBe(400)
        expect((await listFailed()).count).toBe(1)
      })
      it("discards failed events", async () => {
        const { id } = await failEvent()

        const { data } = await api.post(
          "/admin/events/failed/discard",
          { ids: [id, "evbus_unknown"] },
          adminHeaders
        )

        expect(data).toEqual({ ids: [id], object: "event", deleted: true })
        expect(
          await status(api.get(`/admin/events/failed/${id}`, adminHeaders))
        ).toBe(404)
      })
      it("doesn't find a failed event", async () => {
        const { id } = await failEvent()
        expect(
          await status(api.get(`/admin/events/delivered/${id}`, adminHeaders))
        ).toBe(404)
      })
    it("lists queued events and summarizes them", async () => {
      await failEvent()
      await eventBus.emit(
        { name: EVENT, data: {} },
        { delay: 3_600_000, attempts: 3 }
      )

      const { data } = await api.get("/admin/events/queue", {
        ...adminHeaders,
        params: { name: EVENT, state: ["scheduled"] },
      })
      expect(data).toEqual({
        events: [
          expect.objectContaining({
            name: EVENT,
            state: "scheduled",
            attempts: 0,
            max_attempts: 3,
            due_at: expect.any(String),
          }),
        ],
        count: 1,
        offset: 0,
        limit: 20,
      })
      expect(data.events[0]).not.toHaveProperty("data")

      const { summary } = (await api.get("/admin/events/summary", adminHeaders))
        .data
      expect(summary.failed).toBe(1)
      expect(summary.states.scheduled).toBe(1)
    })
    it("lists subscribers with their source and failures", async () => {
      await failEvent()

      const { subscribers } = (
        await api.get("/admin/events/subscribers", adminHeaders)
      ).data

      expect(subscribers).toEqual(
        expect.arrayContaining([
          {
            id: "send-email",
            events: [EVENT],
            source: "src/subscribers/send-email.ts",
            in_process: false,
            registered: true,
            failed_count: 1,
          },
          expect.objectContaining({
            id: "payment-webhook-handler",
            events: ["payment.webhook_received"],
            source: "@medusajs/medusa",
          }),
        ])
      )
    })
}
