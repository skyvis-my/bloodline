import {describe,before,after} from "node:test"
import {execFileSync} from "node:child_process"
import {randomUUID} from "node:crypto"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const path="/admin/notifications"

// The original suite created its feed row through the notification module service.
// The pinned Medusa Admin API has no notification write route, so the fixture records
// the same row in the disposable database that the Admin read path then queries.
function medusa(sql,id){
  execFileSync("psql",["-Xq","-v","ON_ERROR_STOP=1","-d","medusa","-v","id="+id],
    {encoding:"utf8",input:sql})
}

for(const {api,name,adminHeaders} of directories()){
  const firstAdminHeaders=adminHeaders
  const firstAdminNotification={}
  const feed=name==="medusa" ? "noti_"+randomUUID().replace(/-/g,"").slice(0,24) : undefined
  describe(name+" Admin notifications",()=>{
    before(async()=>{
      if(name==="market"){
        // Admin keeps its feed record through the endpoint it already serves.
        const created=await api.post(path,{title:"Order export",message:"Announcement"},adminHeaders)
        Object.assign(firstAdminNotification,created.data.notification)
        return
      }
      // Everyone is the only recipient the fixture can address: reproducing the
      // original recipient match needs the user and auth services, not Admin HTTP.
      firstAdminNotification.id=feed
      medusa(`INSERT INTO public.notification (id,"to",channel,template,data)
        VALUES (:'id','','feed','admin-ui','{"title":"Announcement"}'::jsonb);`,feed)
    })
    after(()=>{
      if(feed) medusa("DELETE FROM public.notification WHERE id=:'id';",feed)
    })
    cases({api,firstAdminHeaders,firstAdminNotification})
  })
}
