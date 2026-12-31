import {cases} from "./cases.mjs"
import {products} from "../../parity/product/fixture.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The shared product fixture is the runner the catalog-admin suites already use: it rebuilds the
// pinned beforeAll snapshot over Admin HTTP, including deletedProduct, which is created with
// getProductFixture and then deleted. That deleted row is what the two soft-delete listings count.
// Iterating directories() keeps this file correct under the native-only filter.
for(const server of directories()) products(server,cases)
