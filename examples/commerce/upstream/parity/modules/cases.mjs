import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
      it("lists the installed modules without the disabled RBAC module", async () => {
        const response = await api.get("/admin/modules", adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.modules).toEqual(
          expect.arrayContaining([{ key: "product" }, { key: "user" }])
        )
        expect(response.data.modules).not.toContainEqual({ key: "rbac" })
      })
      it("does not list link modules", async () => {
        const response = await api.get("/admin/modules", adminHeaders)

        expect(
          response.data.modules.some(({ key }) => key.endsWith("Link"))
        ).toBe(false)
      })
      it("requires authentication", async () => {
        const error = await api.get("/admin/modules").catch((e) => e)

        expect(error.response.status).toEqual(401)
      })
}
