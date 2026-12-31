import {it as test} from "node:test"
import {expect} from "expect"

// p06_search admin: the two ordering declarations pinned byte-for-byte from upstream. The bodies
// compare the returned names against a localeCompare sort of themselves, so they only hold when the
// read folds case before the raw value. Derived claims about paging, count and direction live in
// run.test.mjs, which is where a suite may add assertions without touching the pinned text.
const it=(title,body)=>test(title,body)

export function cases({api,adminHeaders}) {
      it("gets categories sorted by name", async () => {
        const response = await api.get(
          `/admin/product-categories?order=name`,
          adminHeaders
        )

        const names = response.data.product_categories.map((pc) => pc.name)
        const sortedNames = [...names].sort((a: string, b: string) =>
          a.localeCompare(b)
        )
        expect(names).toEqual(sortedNames)
      })
      it("gets categories sorted by name descending", async () => {
        const response = await api.get(
          `/admin/product-categories?order=-name`,
          adminHeaders
        )

        const names = response.data.product_categories.map((pc) => pc.name)
        const sortedNames = [...names].sort((a: string, b: string) =>
          b.localeCompare(a)
        )
        expect(names).toEqual(sortedNames)
      })
}
