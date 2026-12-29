import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// The upstream beforeEach registers manage-waiting and manage-failing through the in-process
// engine and needs the workflow_engine_v2 flag, so the cancel, waiting and compensation-retry
// cases have no admin HTTP surface on either server. Only the list validator case is portable.
for (const {api,name,adminHeaders} of directories()) {
  const list = async (query) =>
    (
      await api.get(
        `/admin/workflows-executions?fields=%2Bstatus,%2Bfinished_at&${query}`,
        adminHeaders
      )
    ).data.workflow_executions

  describe(name+" admin workflow engine management",()=>cases({list}))
}
