import {describe,before} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const labels={"en-US":"English (United States)","fr-FR":"French (France)",
  "de-DE":"German (Germany)","es-ES":"Spanish (Spain)","ja-JP":"Japanese (Japan)"}

for(const {api,name,adminHeaders} of directories()){
  describe(name+" Admin locales",()=>{
    // Medusa seeds its locale catalog from the translation module loader at boot;
    // the market server only reports the tags its tenant registered.
    before(async()=>{
      if(name!=="market") return
      for(const [locale,label] of Object.entries(labels)) {
        const existing=await api.get("/admin/locales/"+locale,
          {...adminHeaders,validateStatus:status=>status===200||status===404})
        if(existing.status===404) await api.post("/admin/locales",{locale,name:label},adminHeaders)
      }
    })
    cases({api,adminHeaders})
  })
}
