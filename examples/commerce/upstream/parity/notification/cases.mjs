import {it} from "node:test"
import {expect} from "expect"

export function cases({api,firstAdminHeaders,firstAdminNotification}) {
        it("should return the requester's feed notification", async () => {
          const response = await api.get(
            `/admin/notifications/${firstAdminNotification.id}`,
            firstAdminHeaders
          )

          expect(response.data.notification.id).toEqual(
            firstAdminNotification.id
          )
        })
}
