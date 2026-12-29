const {Modules}=require("@medusajs/framework/utils")
exports.POST=async(req,res)=>{
  const {operation,args}=req.body
  if(!["listCountries","createRegions","retrieveRegion","updateRegions","deleteRegions"].includes(operation)){
    return res.sendStatus(400)
  }
  const regions=req.scope.resolve(Modules.REGION)
  try{
    const result=await regions[operation](...args)
    res.json({result})
  }catch(error){
    res.status(400).json({message:error.message})
  }
}
