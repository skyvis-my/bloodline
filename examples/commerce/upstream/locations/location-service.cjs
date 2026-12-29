const {Modules}=require("@medusajs/framework/utils")
exports.GET=async(req,res)=>{
  const sets=await req.scope.resolve(Modules.FULFILLMENT).listFulfillmentSets()
  res.json({sets})
}
exports.POST=async(req,res)=>{
  const {operation,args}=req.body
  if(!["createStockLocations","upsertStockLocations","updateStockLocationAddresses"].includes(operation)){
    return res.sendStatus(400)
  }
  try{
    const result=await req.scope.resolve(Modules.STOCK_LOCATION)[operation](...args)
    res.json({result})
  }catch(error){
    res.status(400).json({message:error.message})
  }
}
