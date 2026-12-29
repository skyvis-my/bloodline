import {it} from "node:test"
import {expect} from "expect"

export function cases({list}) {
    it("rejects a status that does not exist", async () => {
      const { response } = await list("status=nope").catch((e) => e)
      expect(response.status).toEqual(400)
    })
}
