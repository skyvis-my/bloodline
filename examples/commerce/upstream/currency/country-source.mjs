export function countries(source){
  const rows=[]
  const record=/\{\s*alpha2: "([A-Z]{2})",\s*name: "([^"]+)",\s*alpha3: "([A-Z]{3})",\s*numeric: "(\d{3})",?\s*\}/g
  for(const [,a,name,b,n] of source.matchAll(record)){
    rows.push({iso_2:a.toLowerCase(),iso_3:b.toLowerCase(),num_code:n,name:name.toUpperCase(),display_name:name})
  }
  if(rows.length!==250||new Set(rows.map(r=>r.iso_2)).size!==250) throw Error("Unexpected country catalog "+rows.length)
  return rows
}
