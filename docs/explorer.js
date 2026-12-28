(() => {
  const byId = id => document.getElementById(id);
  const element = (tag, text) => {
    const node = document.createElement(tag);
    node.textContent = text;
    return node;
  };
  const ports = [
    ['app.MapGet("/items/{id}", (ulong id) => Find(id));',
     'Implement Lookup for Catalog. The adapter checks a positive ID, calls find with your context and serializes the returned item.'],
    ['mux.HandleFunc("GET /items/{id}", find)',
     'The adapter binds the ID. To control the response directly, use .write(find) with bloodline.number(req, "id").'],
    ['Router::new().route("/items/{id}", get(find))',
     'Use Lookup for a single positive integer. Use a typed model for additional path, query or header values.']
  ];
  byId('origin').onchange = () => {
    const [code,note] = ports[byId('origin').selectedIndex];
    byId('origin-code').textContent = code;
    byId('port-note').textContent = note;
  };
  byId('origin').onchange();
  const methods = new Set(['get','post','put','delete','patch','head','options','trace']);
  let entries;
  function parse(doc) {
    if (!String(doc?.openapi).startsWith('3.') || !doc.paths || typeof doc.paths !== 'object')
      throw Error('Expected an OpenAPI 3 document with paths.');
    const list = [];
    for (const [path, item] of Object.entries(doc.paths)) {
      for (const [verb, op] of Object.entries(item || {})) {
        if (methods.has(verb) && op && typeof op === 'object')
          list.push({title:verb.toUpperCase()+' '+path, op, common:item.parameters});
      }
    }
    return list;
  }
  function inspect(entry, selected) {
    const box = byId('operation');
    for (const link of byId('operations').children)
      link.setAttribute('aria-pressed', String(link === selected));
    box.replaceChildren(element('h2', entry.title));
    if (entry.op.summary) box.append(element('p', entry.op.summary));
    const guarded = entry.op['x-bloodline-guarded'];
    if (typeof guarded === 'boolean')
      box.append(element('p', guarded ? 'Bloodline guard registered' : 'No Bloodline guard registered'));
    for (const [label, data] of [['Path parameters',entry.common], ['Parameters',entry.op.parameters],
      ['Request body',entry.op.requestBody],['Responses',entry.op.responses]]) {
      if (data && (!Array.isArray(data) || data.length))
        box.append(element('h3',label),element('pre',JSON.stringify(data,null,2)));
    }
  }
  function render() {
    const input = byId('filter').value.toLowerCase().trim();
    const list = entries.filter(row => row.title.toLowerCase().includes(input));
    byId('summary').textContent = list.length+' of '+entries.length+' operations';
    const nav = byId('operations');
    nav.replaceChildren();
    byId('operation').replaceChildren();
    for (const entry of list) {
      const btn = element('button',entry.title);
      btn.onclick = () => inspect(entry,btn);
      nav.append(btn);
    }
    nav.firstElementChild?.click();
  }
  // A JSON integer outside the browser's safe range must remain exact.
  function load(raw) {
    const doc = JSON.parse(raw, (_key, value, ctx) =>
      typeof value === 'number' && !Number.isSafeInteger(value) && ctx?.source && JSON.rawJSON
        ? JSON.rawJSON(ctx.source) : value);
    entries = parse(doc);
    byId('filter').value = '';
    render();
  }
  byId('document').onchange = async event => {
    const file = event.target.files[0];
    if (!file) return;
    try {
      if (file.size>2000000) throw Error('Choose a file under 2 MB.');
      load(await file.text());
    } catch (error) {
      byId('summary').textContent = 'Could not open file. '+error.message;
    }
  };
  byId('filter').oninput = render;
  const symbols = JSON.parse(byId('api').textContent);
  byId('symbols').oninput = () => {
    const term = byId('symbols').value.trim().toLowerCase();
    const rows = symbols.filter(([sig]) => sig.toLowerCase().includes(term));
    const box = byId('declarations');
    box.replaceChildren(element('small',rows.length+' matches · showing up to 30'));
    for (const [sig,source] of rows.slice(0,30)) {
      const a = element('a',sig);
      a.href = 'https://github.com/skyvis-my/bloodline/blob/main/bloodline/'+source;
      box.append(a);
    }
  };
  byId('symbols').oninput();
  load(byId('catalog').textContent);
})();
