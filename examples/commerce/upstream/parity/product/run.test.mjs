import {cases} from "./cases.mjs"
import {products} from "./fixture.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The shared fixture is the runner the native catalog-admin suites already use: it rebuilds the
// pinned beforeAll snapshot over Admin HTTP, reserves the "eur" region for variant price rules,
// deletes reservations before the products they block, and supplies getPricelistFixture.
// Iterating directories() keeps this file correct under the native-only filter.
for(const server of directories()) products(server,cases)
