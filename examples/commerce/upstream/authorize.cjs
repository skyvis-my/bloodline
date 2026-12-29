const {writeFileSync}=require("node:fs")
exports.default=async ({container})=>{
  const payments=container.resolve("payment")
  if(process.env.SESSION_LIST){
    const rows=await payments.listPaymentSessions({payment_collection_id:process.env.SESSION_LIST})
    return writeFileSync(process.env.SESSION_RESULT,JSON.stringify(rows))
  }
  if(process.env.SESSION_REVERSE){
    const {action,id,amount}=JSON.parse(process.env.SESSION_REVERSE)
    if(action==="refund") await payments.refundPayment({payment_id:id,amount})
    else await payments.cancelPayment(id)
    return writeFileSync(process.env.SESSION_RESULT,"null")
  }
  if(process.env.SESSION_CAPTURE){
    await payments.capturePayment({payment_id:process.env.SESSION_CAPTURE})
    return writeFileSync(process.env.SESSION_RESULT,"null")
  }
  const id=process.env.SESSION_ID
  if(process.env.SESSION_UPDATE) return payments.updatePaymentSession(JSON.parse(process.env.SESSION_UPDATE))
  const payment=await payments.authorizePaymentSession(id,{})
  const session=await payments.retrievePaymentSession(id)
  writeFileSync(process.env.SESSION_RESULT,JSON.stringify({payment,session}))
}
