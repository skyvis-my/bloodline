const {Modules}=require("@medusajs/framework/utils")
exports.POST=async(req,res)=>{
  const {action,cart,collection,amount}=req.body
  if(!/^cart_[a-zA-Z0-9]+$/.test(cart)) return res.sendStatus(400)
  const locks=req.scope.resolve(Modules.LOCKING)
  if(action==="acquire") await locks.acquire(cart,{expire:10})
  else if(action==="release") await locks.release(cart)
  else if(action==="update" && /^pay_col_[a-zA-Z0-9]+$|^paycol_[a-zA-Z0-9]+$/.test(collection)
      && Number.isSafeInteger(amount) && amount>0){
    await req.scope.resolve(Modules.PAYMENT).updatePaymentCollections(collection,{amount})
  }else return res.sendStatus(400)
  res.json({ok:true})
}
