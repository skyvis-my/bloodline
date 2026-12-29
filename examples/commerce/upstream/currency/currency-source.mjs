export function currencies(source){
  const rows=[]
  for(const match of source.matchAll(/^  [A-Z]{3}: \{\n([\s\S]*?)^  \},/gm)){
    const raw=match[1].replace(/^    (\w+): /gm,'"$1": ').replace(/,\s*$/,"")
    const {code,name,symbol,symbol_native,decimal_digits,rounding}=JSON.parse("{"+raw+"}")
    rows.push({code:code.toLowerCase(),name,symbol,symbol_native,decimal_digits,rounding})
  }
  if(rows.length!==128||new Set(rows.map(c=>c.code)).size!==128) throw Error("Unexpected currency catalog")
  return rows
}
