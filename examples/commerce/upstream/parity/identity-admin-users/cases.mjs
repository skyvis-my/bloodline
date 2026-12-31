import {it} from "node:test"
import {expect} from "expect"

// p18_identity (admin): the actor cannot erase its own seat. Body is a byte-exact
// slice of user/admin/user.spec.ts 295-304, required by upstream/check.mjs verify().
export function cases({api,adminHeaders,user}) {
      it("throws if you attempt to delete your own user", async () => {
        const error = await api
          .delete(`/admin/users/${user.id}`, adminHeaders)
          .catch((e) => e)

        expect(error.response.status).toEqual(400)
        expect(error.response.data.message).toEqual(
          "A user cannot delete itself"
        )
      })
}
