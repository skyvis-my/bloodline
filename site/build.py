"""Run with uv run --no-project --with markdown==3.9 python site/build.py."""
import csv
from html import escape
import json
import os
from pathlib import Path
import posixpath
import re
from statistics import median

import markdown

os.chdir(Path(__file__).resolve().parent.parent)
out = Path('docs')
repo = 'https://github.com/skyvis-my/bloodline'
base = 'https://skyvis-my.github.io/bloodline/'
pages = {
    'start': ('Quickstart','site/start.md'),
    'development': ('CLI and contracts','DEVELOPMENT.md'),
    'operations': ('Reference application','OPERATIONS.md'),
    'business': ('Business APIs','BUSINESS.md'),
    'routing': ('Routes and services','skills/bloodline/references/development.md'),
    'middleware': ('Route middleware','MIDDLEWARE.md'),
    'files': ('Uploads and sessions','FILES.md'),
    'security': ('Security and telemetry','SECURITY.md'),
    'comparison': ('HTTP benchmarks','bench/comparison/README.md'),
    'net11': ('.NET 11 Minimal API','bench/net11-matrix/RESULTS.md'),
    'results': ('Integration results','bench/next/RESULTS.md'),
    'uploads': ('Upload benchmarks','bench/dx/uploads/README.md'),
    'contributing': ('Contributing','CONTRIBUTING.md'),
}
github = '<svg width="19" height="19" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 .7a11.6 11.6 0 0 0-3.7 22.6c.6.1.8-.3.8-.6v-2.2c-3.3.7-4-1.4-4-1.4-.5-1.4-1.3-1.7-1.3-1.7-1-.7.1-.7.1-.7 1.2.1 1.8 1.3 1.8 1.3 1 1.8 2.8 1.3 3.5 1 .1-.7.4-1.2.8-1.5-2.7-.3-5.4-1.3-5.4-5.8 0-1.3.4-2.3 1.2-3.2-.1-.3-.5-1.5.1-3.1 0 0 1-.3 3.3 1.2a11.5 11.5 0 0 1 6 0C17.5 5 18.5 5.4 18.5 5.4c.6 1.6.2 2.8.1 3.1a4.7 4.7 0 0 1 1.3 3.2c0 4.5-2.8 5.5-5.5 5.8.5.4.9 1.1.9 2.2v3c0 .3.2.7.8.6A11.6 11.6 0 0 0 12 .7Z"/></svg>'
copy = '<svg width="18" height="18" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.6" fill="none" aria-hidden="true"><rect x="8" y="8" width="12" height="13" rx="2"/><path d="M15 5V3H4v13h1"/></svg>'
brand = '<a class="brand" href="index.html"><img width="34" height="34" src="mark.svg" alt="">Bloodline</a>'
def page(key,title,body,description):
    description = ' '.join(description.split())
    slug = key+'.html'
    canonical = base+('' if key=='index' else slug)
    text = f'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Bloodline</title><meta name="description" content="{escape(description)}">
<link rel="canonical" href="{canonical}"><meta property="og:title" content="{title} · Bloodline"><meta property="og:description" content="{escape(description)}"><meta property="og:url" content="{canonical}">
<link rel="icon" href="mark.svg"><link rel="stylesheet" href="style.css"><script src="app.js" defer></script></head>
<body><a class="skip" href="#main">Skip to content</a>
<header><div class="wrap nav">{brand}<nav aria-label="Main"><a href="start.html">Docs</a><a href="index.html#benchmarks">Benchmarks</a><a class="git" href="{repo}" aria-label="GitHub">{github}<span>GitHub</span></a></nav></div></header>
{body}
<footer><div class="wrap">{brand}<span>Experimental · Blood 0.0.25</span><a href="{repo}/blob/main/LICENSE">MIT License</a><a href="contributing.html">Contribute</a></div></footer></body></html>'''
    (out/slug).write_text(text+'\n')

def highlight(src):
    pattern = r'("[^"]*"|\b(?:let|move|fn|pub|priv|mut)\b|\b\w+(?=\()|\b\d+\b)'
    def color(m):
        word = m[0]
        kind = 'string' if word.startswith('"') else 'fn' if src[m.end():].startswith('(') else 'keyword'
        return f'<span class="{kind}">{escape(word)}</span>'
    return re.sub(pattern,color,src)

examples = ['''let projects = bloodline
    .guard("/projects", verify)
    .post("/{id}/preview")
    .require(owns_project)
    .limit_body(4096)
    .handle(preview)''','''let assets = bloodline
    .public_group("assets", "")
    .post("/upload").multipart()
    .file("photo").accept(["image/png"])
    .max_size(2097152)
    .handle(save)''','''let home = bloodline
    .public_group("home", "")
    .get("/")
    .handle(hello)
    .get("/health")
    .handle(health)''']
snippets = ''.join('<pre'+(' hidden' if i else '')+'><code>'+highlight(src)+'</code></pre>' for i,src in enumerate(examples))
rows = list(csv.DictReader(open('bench/comparison/runs.tsv'),delimiter='\t'))
def rates(name,route):
    return int(median(float(r['rps']) for r in rows if r['route']==route and r['server']==name))
data = sorted([(rates(n,'json'),rates(n,'plaintext'),n) for n in {r['server'] for r in rows}],reverse=True)
bars = ''.join(f'<div class="bar {"ours" if n=="Bloodline" else ""}" data-json="{j}" data-plain="{t}"><span>{n}</span><i><b style="width:{j/data[0][0]*100:.2f}%"></b></i><strong>{j:,}</strong><small>{rates("Bloodline","json")/j:.2f}×</small></div>' for j,t,n in data)
waves = ''.join(f'<path opacity="{.22+i/120:.2f}" d="M270 {650+i*2} C690 {640-i*4} 701 {480+i*3} 966 {202+i*4} S1300 {60+i*6} 1520 {130-i*4}"/>' for i in range(0,74,2))
home = Path('site/home.html').read_text().replace('GITHUB',github).replace('COPY',copy).replace('EXAMPLES',snippets).replace('WAVES',waves).replace('BARS',bars)
def highlight_metric(key):
    return median(float(r[key]) for r in rows if r['server']=='Bloodline' and r['route']=='json')
home = (home.replace('JSON_RATE', f'{highlight_metric("rps"):,.0f}')
            .replace('JSON_P99', f'{highlight_metric("p99"):.2f}')
            .replace('JSON_RSS', f'{highlight_metric("rss_mib"):.1f}')
            .replace('FIRST_MS', f'{highlight_metric("startup_ms"):.0f}'))
# Keep the 32-connection comparison separate from the 64-connection TSV.
matrix = Path('bench/net11-matrix')
table = re.search(r'^\| GET /users/42 .*?(?=\n\n)', Path('README.md').read_text(), re.M | re.S)[0]
home = home.replace('NET11_TABLE', markdown.markdown(table, extensions=['tables']))
chart = (matrix/'chart.html').read_text().replace('<meta charset="utf-8">', """<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>html{color-scheme:dark;background:#0c0d10;color:#f7f6f7;padding:5vw;--chart-1:#ff536a;--chart-2:#62c6cb;--chart-3:#efb96d;--muted-foreground:#b2b2bd}
body{max-width:900px;margin-inline:auto!important}a{color:#ff8192}</style>""")
(out/'net11-chart.html').write_text(chart + '<p><a href="net11.html">Full results and methodology →</a></p></html>\n')
flow = re.search(r'<svg class="flow".*?</svg>',home)[0]
(out/'wave.svg').write_text(flow.replace('class="flow"', 'xmlns="http://www.w3.org/2000/svg"')+'\n')
home = home.replace(flow,'')
page('index','Native HTTP APIs in Blood',home,'Build native HTTP APIs with typed guards, scoped middleware and request validation in Blood.')
# Generate a searchable, local index of public declarations and source anchors.
symbols = []
for source in sorted(Path('bloodline').glob('*.blood')):
    if source.stem.endswith('_tests') or source.stem in ('tests', 'package'):
        continue
    lines = source.read_text().splitlines()
    for line, text in enumerate(lines, 1):
        if re.match(r'^pub (?:linear )?(?:fn|layer|trait|struct|enum|service|const) ', text):
            signature = text
            for continuation in lines[line:line+12]:
                if signature.count('(') <= signature.count(')'):
                    break
                signature += ' ' + continuation.strip()
            symbols.append((signature.split(' {')[0], f'{source.name}#L{line}'))
def inline_data(data):
    return json.dumps(data, separators=(',', ':')).replace('<', r'\u003c')
spec = Path('site/catalog.json').read_text()
(out/'catalog.json').write_text(spec)
explorer = Path('site/explorer.html').read_text().replace('CATALOG_DATA', inline_data(json.loads(spec)))
page('explorer','OpenAPI explorer',explorer.replace('API_DATA', inline_data(symbols)),
     'Inspect a local OpenAPI contract and search Bloodline public declarations.')
search = [['Performance','Catalog history','history.html','compare performance logs latency throughput RSS'],
          ['Reference','API explorer','explorer.html','openapi api explorer search declarations reference']]
for key,(title,source) in pages.items():
    def link(m):
        url = m[1]
        if url in (base+'explorer.html', base+'history.html'):
            return f'href="{url[len(base):]}"'
        if url.startswith(('https:', 'http:','#','mailto:')): return m[0]
        path,sep,fragment = url.partition('#')
        path = posixpath.normpath(posixpath.join(posixpath.dirname(source),path))
        if path == 'bench/net11-matrix/chart.html':
            return 'href="net11-chart.html"'
        if not Path(path).exists(): raise ValueError((source,path))
        target = next((k+'.html' for k,(_,p) in pages.items() if p==path),repo+'/blob/main/'+path)
        return f'href="{target}{sep}{fragment}"'
    md = markdown.Markdown(extensions=['tables','fenced_code','toc','sane_lists'])
    html = re.sub(r'href="([^"]+)"',link,md.convert(Path(source).read_text()))
    html = html.replace('<table>','<div class="scroll"><table>').replace('</table>','</table></div>')
    nav = ''.join(f'<a href="{k}.html"'+(' aria-current="page"' if key==k else '')+f'>{label}</a>' for k,(label,_) in pages.items())
    toc = ''.join(f'<a href="#{anchor}">{label}</a>' for anchor,label in re.findall(r'<h2 id="([^"]+)">(.*?)</h2>',html))
    for section in re.split('(?=<h[12] )',html):
        h = re.match(r'<h[12] id="([^"]+)">(.*?)</h[12]>',section)
        if h: search.append([title,h[2],key+'.html#'+h[1],re.sub('<[^>]*>',' ',section).lower()])
    body = f'''<main id="main" class="wrap layout"><aside><label for="query">Search docs</label>
<input id="query" type="search" placeholder="Search docs…" autocomplete="off"><div id="matches" aria-live="polite"></div>
<nav aria-label="Documentation">{nav}</nav></aside><article>{html}<a class="source" href="{repo}/blob/main/{source}">View source on GitHub ↗</a></article>
<nav class="toc" aria-label="On this page"><strong>On this page</strong>{toc}</nav></main><script src="search.js" defer></script>'''
    page(key,title,body,'Bloodline documentation for '+title.lower()+'. '+re.sub('<[^>]*>',' ',html).strip()[:118])
(out/'search.js').write_text('window.sections='+json.dumps(search,separators=(',',':'))+';\n')
history = [{'name': f'M4 Pro · 28 Dec 2026 · run {i}',
            'rows': [json.loads(line) for line in Path('bench/catalog', filename).read_text().splitlines()]}
           for i, filename in enumerate(['m4-pro.jsonl', 'm4-pro-2.jsonl'], 1)]
page('history','Catalog performance',Path('site/history.html').read_text().replace('HISTORY_DATA',inline_data(history)),
     'Compare local qualification logs for throughput, p99 latency and memory.')
