import {cartLock} from "../cart/cart-lock.mjs"
import {execFileSync} from "node:child_process"
import {readFileSync,rmSync} from "node:fs"
import {dirname,join} from "node:path"
import {randomUUID} from "node:crypto"

export function paymentModule(market,api,adminHeaders){
  const Modules={PAYMENT:"payment",LOCKING:"locking"}
  const locking=cartLock(market,api,adminHeaders)
  const snapshots=new Map()
  function medusa(args){
    const cwd=join(dirname(process.env.FIXTURE),"medusa")
    const result=join(cwd,randomUUID()+".json")
    try{
      execFileSync("node_modules/.bin/medusa",["exec","./src/scripts/authorize.js"],{
        cwd,stdio:"inherit",env:{...process.env,PGUSER:undefined,PGPASSWORD:undefined,PGDATABASE:undefined,
          NODE_ENV:"production",...args,SESSION_RESULT:result},timeout:60000})
      return JSON.parse(readFileSync(result))
    }finally{rmSync(result,{force:true})}
  }
  function reverse(action,id,amount,receipt=randomUUID()){
    if(!market) return medusa({SESSION_REVERSE:JSON.stringify({action,id,amount})})
    return execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-v","id="+id,"-v","action="+action,
      "-v","amount="+amount,"-v","receipt="+receipt],{encoding:"utf8",
      input:"SELECT market.reverse_cart_payment('demo',:'id',:'receipt',:'action',:'amount'::numeric);"}).trim()
  }
  const module={
    updatePaymentCollections:locking.updatePaymentCollections,
    async refundPayment({payment_id,amount,receipt}){return reverse("refund",payment_id,amount,receipt)},
    async cancelPayment(id){return reverse("cancel",id,0)},
    async listPaymentSessions({payment_collection_id:id}){
      if(!market) return medusa({SESSION_LIST:id})
      return JSON.parse(execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-v","id="+id],
        {input:"SELECT coalesce(json_agg(json_build_object('id',id,'status',status)),'[]') FROM market.current_sessions WHERE tenant='demo' AND collection_id=:'id';",encoding:"utf8"}))
    },
    async capturePayment({payment_id:id}){
      if(!market) return medusa({SESSION_CAPTURE:id})
      await api.post("/admin/payments/"+id+"/capture",undefined,
        {headers:{...adminHeaders.headers,"Idempotency-Key":randomUUID()}})
    },
    async updatePaymentSession(input){
      if(market){
        if(input.data?.payment_received!==true) throw new Error("Expected a provider confirmation")
        const sql=`SELECT CASE WHEN s.status='pending' THEN market.confirm_cart_payment('demo',:'id',:'currency',:'amount'::numeric)
          ELSE market.confirm_pending_payment('demo',:'id',:'currency',:'amount'::numeric) END
          FROM market.payment_sessions s WHERE s.tenant='demo' AND s.id=:'id';`
        const id=execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-v","id="+input.id,
          "-v","amount="+input.amount,"-v","currency="+input.currency_code],
          {input:sql,encoding:"utf8"}).trim()
        if(id!==input.id) throw new Error("Provider receipt did not match session")
        return
      }
      execFileSync("node_modules/.bin/medusa",["exec","./src/scripts/authorize.js"],{
        cwd:join(dirname(process.env.FIXTURE),"medusa"),stdio:"inherit",timeout:60000,
        env:{...process.env,PGUSER:undefined,PGPASSWORD:undefined,PGDATABASE:undefined,
          NODE_ENV:"production",SESSION_UPDATE:JSON.stringify(input)}})
    },
    async authorizePaymentSession(id){
      if(market){
        const sql=`SELECT market.begin_authorization('demo', :'id');
          SELECT json_build_object('session',json_build_object('status',s.status,'data',s.data),
            'payment',CASE WHEN s.status='authorized' THEN jsonb_build_object('id',s.id) ELSE to_jsonb(k) END)
          FROM market.payment_sessions s LEFT JOIN market.payment_captures k
            ON k.tenant=s.tenant AND k.session_id=s.id
          WHERE s.tenant='demo' AND s.id=:'id';`
        const out=execFileSync("psql",["-XqAt","-v","ON_ERROR_STOP=1","-v","id="+id],{input:sql,encoding:"utf8"})
        const {session,payment}=JSON.parse(out)
        snapshots.set(id,session)
        return payment
      }
      const {session,payment}=medusa({SESSION_ID:id})
      snapshots.set(id,session)
      return payment
    },
    async retrievePaymentSession(id){return snapshots.get(id)}
  }
  return {Modules,getContainer:()=>({resolve:key=>{
    if(key===Modules.LOCKING) return locking
    if(key!==Modules.PAYMENT) throw new Error("Unknown module")
    return module
  }})}
}
