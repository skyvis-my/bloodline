const {Modules}=require("@medusajs/framework/utils")
exports.POST=async(req,res)=>{
  const {operation,args}=req.body
  if(!["listCurrencies","listAndCountCurrencies","retrieveCurrency"].includes(operation)){
    return res.sendStatus(400)
  }
  try{
    const result=await req.scope.resolve(Modules.CURRENCY)[operation](...args)
    res.json({result})
  }catch(error){
    res.status(400).json({message:error.message})
  }
}
