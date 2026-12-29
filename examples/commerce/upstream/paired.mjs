import assert from "node:assert/strict"
import {performance} from "node:perf_hooks"

const warmups = 3
const pairs = 30

export function timer() {
  const times = {}
  async function measure(key, send) {
    const start = performance.now()
    const response = await send()
    times[key] = performance.now()-start
    assert.equal(response.status,200)
    return response.data
  }
  return {times,measure}
}

export async function compare(stores,journey,report=console.log) {
  const samples = {market:[],medusa:[]}
  for (let index=0;index<warmups+pairs;index++) {
    for (const store of index%2 ? [...stores].reverse() : stores) {
      const times = await journey(store,index)
      if (index>=warmups) samples[store.name].push(times)
    }
  }
  function summarize(rows) {
    assert.equal(rows.length,pairs)
    return Object.fromEntries(Object.keys(rows[0]).map(key=>{
      const sorted = rows.map(row=>row[key]).sort((a,b)=>a-b)
      const rank = p => Number(sorted[Math.ceil(p*sorted.length)-1].toFixed(3))
      return [key,{p50:rank(.5),p95:rank(.95)}]
    }))
  }
  report(JSON.stringify({node:process.version,warmups,pairs,unit:"ms",
    market:summarize(samples.market),medusa:summarize(samples.medusa),samples},null,2))
}
