import {it} from "node:test"
import {expect} from "expect"

export function cases({api}){
      it("should return feature flags when unauthenticated", async () => {
        const response = await api.get("/admin/feature-flags")

        expect(response.status).toEqual(200)
        expect(response.data).toHaveProperty("feature_flags")
        expect(response.data.feature_flags).toEqual(
          expect.objectContaining({
            view_configurations: false,
          })
        )
      })
}
