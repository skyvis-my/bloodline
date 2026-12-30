import ranges from "./ranges.json" with {type: "json"}
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

import {register} from "../store-promotions/fixture.mjs"

for (const subject of directories()) register(subject, cases, ranges)
