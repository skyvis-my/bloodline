"""Print standalone HTML using the validated measurement records."""
import json
from pathlib import Path
import sys
from statistics import median

root = Path(sys.argv[1])
rows = [json.loads(f.read_text()) for f in root.glob('*/*.json')]
data = []
for label, mode, path, duration in [
    ('Plaintext','public','/',4), ('JSON','public','/users/42',4),
    ('JSON · 60 s','public','/users/42',60), ('1,000 routes','1000','/catalog/999',4),
    ('1 MiB JSON','0','/payload/1048576',4), ('Approval replay','business','/api/deals/7',4),
    ('SQLite write','database','/increment',4), ('Guarded','dx','/orders/42',4),
    ('Guarded + log','logged','/orders/42',4), ('Guarded + trace','traced','/orders/42',4)]:
    values = []
    for e in ['blood','jit','aot']:
        group = [r for r in rows if (r['mode'],r['path'],r['engine'],r['seconds'])==(mode,path,e,duration)
                 and r['c']==(8 if mode in ['0','database'] else 32)]
        if not group or any(r['errors'] or r['warm']['errors'] for r in group):
            break
        values.append([round(median(r[k] for r in group),3) for k in ['rate','p99_ms','cpu_s_per_million']]
                      +[round(median(r['samples'][-1][0] for r in group)/1024,2)])
    if len(values)==3:
        data.append([label,values,len(group)])

print('''<!doctype html><meta charset="utf-8"><title>Bloodline and ASP.NET Core 11</title>
<style>
body{margin:0;font:13px var(--font-sans,system-ui);font-variant-numeric:tabular-nums;color:var(--foreground,inherit)}
header,aside{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
header{justify-content:space-between;margin:0 0 14px}
select{font:inherit;border:1px solid var(--border,#888);color:inherit;background:transparent;border-radius:6px;padding:5px}
section,aside{display:grid;grid-template-columns:1.3fr repeat(3,1fr);gap:8px;align-items:center}
section{margin:11px 0}
span{display:block;white-space:nowrap}
i{display:block;height:5px;border-radius:2px;margin-top:4px}
aside b,section span{text-align:right}
small{color:var(--muted-foreground,#888);font-size:11px}
@media(max-width:440px){body{font-size:11px}aside,section{gap:5px;grid-template-columns:1.4fr repeat(3,1fr)}}
</style>
<header><strong>Bloodline and .NET 11 · M4 Pro</strong>
<select aria-label="Metric" id="metric"><option>Requests / second</option><option>p99 latency · ms</option>
<option>CPU seconds / million</option><option>End RSS · MiB</option></select></header>
<aside><small id="direction"></small><b>Bloodline</b><b>.NET JIT</b><b>.NET AOT</b></aside>
<main id="grid"></main>
<small>Bars share a scale within each row. * Median of three runs. Other rows show one run. Shared host, 32 connections except 8 for payload and SQLite.</small>
<script>const rows=''' + json.dumps(data) + ''';
const menu=document.querySelector('#metric');
function display(){
 const k=menu.selectedIndex;
 document.querySelector('#direction').textContent=k?'Lower is better':'Higher is better';
 document.querySelector('#grid').innerHTML=rows.map(([name,v,n])=>{
 const max=Math.max(...v.map(x=>x[k]));
 return '<section><div>'+name+(n>1?' *':'')+'</div>'+v.map((x,i)=>{
 const value=x[k].toLocaleString('en-US',{maximumFractionDigits:[0,3,2,2][k]});
 const color='var(--chart-'+(i+1)+','+['#4574cf','#159778','#c77e2a'][i]+')';
 return '<span>'+value+'<i style="background:'+color+';width:'+100*x[k]/max+'%"></i></span>'
 }).join('')+'</section>'}).join('');
}
menu.onchange=display;display();
</script>''')
