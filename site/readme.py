"""Regenerate the GitHub README illustrations from the site's mark and measured JSON medians."""
from pathlib import Path
from html import escape
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
red, ink, muted = '#ff526b', '#faf9fc', '#b7bac6'

def text(x, y, value, size, color=ink, weight=500, anchor='start'):
    return (f'<text x="{x}" y="{y}" fill="{color}" font-size="{size}" '
            f'font-weight="{weight}" text-anchor="{anchor}">{escape(value)}</text>')

def write(name, height, title, content):
    (root/'assets'/f'{name}.svg').write_text(f'''<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="{height}" viewBox="0 0 1000 {height}" role="img">
<title>{escape(title)}</title>
<rect width="1000" height="{height}" rx="20" fill="#0d0e12"/>
<g font-family="Inter, Helvetica Neue, Arial, sans-serif">
{content}
</g>
</svg>
''')

mark = (root/'docs/mark.svg').read_text().strip().replace('<svg ', '<svg x="48" y="73" width="88" height="88" ')
hero = '''<defs><linearGradient id="line"><stop stop-color="#ff2149" stop-opacity="0"/><stop offset=".42" stop-color="#fc2046"/><stop offset=".85" stop-color="#ff788a"/><stop offset="1" stop-color="#f9264f"/></linearGradient></defs>
<g fill="none" stroke="url(#line)" stroke-width="1.65">'''
for i in range(40):
    hero += f'\n<path opacity="{.38+i/70:.2f}" d="M365 {275+i*2} C640 {316-i*5} 608 {65+i*7} 775 {75+i*3} S925 {240-i*5} 1040 {-18+i*3}"/>'
hero += '</g>\n'+mark+text(148,151,'Bloodline',92,weight=750)+text(55,211,'Native HTTP APIs for Blood',34,muted)
write('bloodline',288,'Bloodline — Native HTTP APIs for Blood',hero)

flow = text(40,52,'POST',23,red,700)+text(120,52,'/projects/{id}/preview',23,weight=600)
flow += '<path d="M40 80H960" stroke="#343641"/><g fill="none" stroke="#83889a" stroke-width="2.5"><path d="M218 148H276l-9 -8m9 8 -9 8M493 148H542l-9 -8m9 8 -9 8M742 148H794l-9 -8m9 8 -9 8"/><path d="M125 185V220H387V185M255 220V241M641 185V241"/></g>'
for x,label,desc in [(125,'Guard','Verify identity'),(387,'Ownership','Check project ID'),(641,'Validation','Read JSON'),(882,'Response','Return draft')]:
    flow += text(x,139,label,25,weight=700,anchor='middle')+text(x,170,desc,20,muted,anchor='middle')
for x,label,color in [(255,'403  Denied',red),(641,'422  Invalid',red),(882,'200  OK','#8be3bf')]:
    flow += text(x,271,label,23,color,700,'middle')
write('project-route',306,'Project preview checks for a request within the body limit',flow)

report = subprocess.check_output([sys.executable, root/'bench/comparison/summary.py'],text=True)
rows = [line.strip('|').split('|') for line in report.splitlines()[2:]]
rates = {row[0].strip():int(row[3].strip().replace(',','')) for row in rows}
chart = text(40,53,'JSON requests per second',30,weight=700)+text(960,53,'Bloodline ÷ peer',20,muted,anchor='end')
for i,(name,rate) in enumerate(rates.items()):
    y = 106+47*i
    color = red if name=='Bloodline' else ink
    bar = red if name=='Bloodline' else '#63697b'
    chart += '\n'+text(40,y,name,23,color,650)
    chart += f'<rect x="200" y="{y-16}" width="{rate/max(rates.values())*468:.1f}" height="16" rx="4" fill="{bar}"/>'
    chart += text(798,y,f'{rate:,}',23,color,600,'end')
    chart += text(956,y,f'{rates["Bloodline"]/rate:.2f}×',23,color,600,'end')
chart += text(40,491,'Apple M4 Pro   ·   64 keep-alive connections   ·   Median of five rounds',20,muted)
write('json-throughput',524,'GET /users/42 throughput and Bloodline throughput divided by each peer',chart)
