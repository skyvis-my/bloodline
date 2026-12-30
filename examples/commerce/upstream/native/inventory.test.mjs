import {directories} from "../currency/currency-fixture.mjs"
import {inventory} from "../locations/inventory.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()
await inventory("Native", api, adminHeaders, storeHeaders, {})
