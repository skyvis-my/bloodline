import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for (const {api,name,adminHeaders} of directories()) {
  describe(name+" Admin product SKU search", () => {
    cases({api,adminHeaders})
  })
}
