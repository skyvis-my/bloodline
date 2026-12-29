import {createRequire} from "node:module"
import {dirname,join} from "node:path"
import assert from "node:assert/strict"

export function cartLock(market,api,adminHeaders){
  let client,cart
  const send=(action,extra={})=>api.post("/admin/fixture-cart-lock",{action,cart,...extra},adminHeaders)
  async function close(){
    if(client){
      const db=client
      client=undefined
      await db.end()
    }
  }
  return {
    async acquire(id,{expire}){
      cart=id
      if(!market) return send("acquire")
      const require=createRequire(join(dirname(process.env.FIXTURE),"medusa","package.json"))
      const {Client}=require("pg")
      client=new Client()
      await client.connect()
      try{
        await client.query("BEGIN")
        await client.query("SELECT set_config('idle_in_transaction_session_timeout',$1,true)",[expire+"s"])
        const held=await client.query("SELECT id FROM market.carts WHERE tenant='demo' AND id=$1 FOR UPDATE",[cart])
        assert.equal(held.rowCount,1)
      }catch(error){await close();throw error}
    },
    async updatePaymentCollections(collection,{amount}){
      if(!market) return send("update",{collection,amount})
      try{
        const waiting=await client.query(`SELECT 1 FROM pg_stat_activity
          WHERE usename='shop' AND pg_backend_pid()=ANY(pg_blocking_pids(pid))`)
        assert.ok(waiting.rowCount,"Market must be waiting on the cart lock")
        const result=await client.query(`UPDATE market.payment_collections p SET amount=$3::numeric*100
          FROM market.carts c WHERE p.tenant='demo' AND p.cart_id=$1 AND p.id=$2
          AND c.tenant=p.tenant AND c.id=p.cart_id AND c.version=p.version AND NOT c.completed
          AND NOT EXISTS (SELECT FROM market.current_sessions s WHERE s.tenant=p.tenant AND s.collection_id=p.id)`,
          [cart,collection,amount])
        assert.equal(result.rowCount,1)
      }catch(error){await close();throw error}
    },
    async release(id){
      assert.equal(id,cart)
      if(!market) return send("release")
      try{await client.query("COMMIT")}finally{await close()}
    }
  }
}
