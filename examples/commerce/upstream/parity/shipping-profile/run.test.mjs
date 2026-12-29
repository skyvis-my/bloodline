import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

for(const store of directories()) describe(store.name+" admin shipping profiles",()=>cases(store))
