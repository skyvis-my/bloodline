import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Each case reads only the column metadata of an entity, which both servers build from the
// model and the view config rather than from stored rows: the original orders beforeEach
// (createOrderSeeder) feeds no assertion here, and the sales_channel/order_extra/
// shipping_address groups the first case filters are never read afterwards.
// Reference Medusa answers 404 {"type":"not_found","message":"Route not found"} for all five
// cases unless it boots with the view_configurations flag on, which gates
// /admin/views/[entity]/columns in views/[entity]/configurations/middleware.ts. Only the
// Medusa boot env/config can lift that gate; no fixture in this runner can.
for(const store of directories()) describe(store.name+" admin view columns",()=>cases(store))
