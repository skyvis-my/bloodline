/* OpenAPI explorer: schema-driven editable requests, examples, curl/TS/Blood
   copy, and loopback-only execution. All DOM is built with createElement and
   textContent (never innerHTML). Renders into the existing page hosts. */
const explorer = (() => {
  const methods = new Set(['get','post','put','delete','patch','head','options','trace']);
  const byId = id => document.getElementById(id);
  const el = (tag, text) => { const n = document.createElement(tag); if (text != null) n.textContent = text; return n; };
  const button = (text, cls) => { const b = el('button', text); if (cls) b.className = cls; b.type = 'button'; return b; };
  const label = (text, control) => { const l = el('label'); l.append(el('span', text), control); return l; };

  // --- OpenAPI model ---------------------------------------------------------
  function parse(doc) {
    if (!String(doc && doc.openapi).startsWith('3.') || !doc.paths || typeof doc.paths !== 'object')
      throw Error('Expected an OpenAPI 3 document with paths.');
    const list = [];
    for (const [path, item] of Object.entries(doc.paths)) {
      for (const [verb, op] of Object.entries(item || {})) {
        if (methods.has(verb) && op && typeof op === 'object')
          list.push({path, verb, title: verb.toUpperCase() + ' ' + path, op, common: item.parameters});
      }
    }
    return list;
  }
  function resolveRef(node, doc, seen) {
    if (!node || typeof node !== 'object') return node || {};
    if (!node.$ref) return node;
    seen = seen || new Set();
    if (seen.has(node.$ref)) return {};
    seen.add(node.$ref);
    const parts = String(node.$ref).replace(/^#\//, '').split('/');
    let cur = doc;
    for (const p of parts) { cur = cur && cur[p.replace(/~1/g, '/').replace(/~0/g, '~')]; }
    return resolveRef(cur, doc, seen);
  }
  function firstSchema(content, doc) {
    if (!content || typeof content !== 'object') return null;
    const mt = content['application/json'] ? 'application/json' : Object.keys(content)[0];
    const raw = content[mt] && content[mt].schema;
    return raw ? {mt, schema: resolveRef(raw, doc)} : null;
  }

  // Fields derived from parameters and (object) request-body schema.
  function collectFields(entry, doc) {
    const fields = [];
    const params = [...(entry.common || []), ...(entry.op.parameters || [])]
      .map(p => resolveRef(p, doc));
    for (const p of params) {
      if (!p || !p.name || !p.in) continue;
      const schema = resolveRef(p.schema, doc);
      fields.push({kind: p.in, name: p.name, required: !!p.required, schema,
        example: p.example !== undefined ? p.example : firstExample(schema)});
    }
    const rb = entry.op.requestBody && resolveRef(entry.op.requestBody, doc);
    const body = rb && firstSchema(rb.content, doc);
    if (body) {
      const s = body.schema;
      if (s.type === 'object' && s.properties) {
        const req = new Set(s.required || []);
        for (const [key, prop] of Object.entries(s.properties))
          fields.push({kind: 'body', name: key, required: req.has(key),
            schema: resolveRef(prop, doc), mt: body.mt,
            example: prop.example !== undefined ? prop.example : firstExample(resolveRef(prop, doc))});
      } else {
        fields.push({kind: 'body', name: '__body__', required: !!rb.required, schema: s,
          mt: body.mt, example: s.example !== undefined ? s.example : firstExample(s)});
      }
    }
    return fields;
  }
  function firstExample(schema) {
    if (!schema || typeof schema !== 'object') return undefined;
    if (schema.example !== undefined) return schema.example;
    if (Array.isArray(schema.enum) && schema.enum.length) return schema.enum[0];
    if (schema.properties) {
      const obj = {};
      for (const [k, p] of Object.entries(schema.properties)) {
        const v = firstExample(resolveRefIn(schema, p));
        if (v !== undefined) obj[k] = v;
      }
      return Object.keys(obj).length ? obj : undefined;
    }
    if (schema.items) { const v = firstExample(schema.items); return v === undefined ? undefined : [v]; }
    return undefined;
  }
  function resolveRefIn(host, node) { return node && node.$ref ? node : node; }

  // Operation-level and request-body examples for the picker.
  function collectExamples(entry, doc) {
    const out = [];
    const push = (name, value) => { if (value !== undefined) out.push({name, value}); };
    const rb = entry.op.requestBody && resolveRef(entry.op.requestBody, doc);
    const body = rb && firstSchema(rb.content, doc);
    if (body && rb.content[body.mt]) {
      const c = rb.content[body.mt];
      push('Request example', c.example);
      for (const [k, ex] of Object.entries(c.examples || {}))
        push('Request: ' + k, ex && ex.value !== undefined ? ex.value : ex);
    }
    push('Operation example', entry.op.example);
    for (const [k, ex] of Object.entries(entry.op.examples || {}))
      push('Operation: ' + k, ex && ex.value !== undefined ? ex.value : ex);
    return out;
  }

  // --- Value coercion + validation ------------------------------------------
  function inputValue(v) {
    if (v === undefined || v === null) return '';
    if (typeof v === 'string') return v;
    if (typeof v === 'boolean' || typeof v === 'number') return String(v);
    return JSON.stringify(v, null, 2); // arrays, objects, big-integer wrappers
  }
  function coerce(raw, schema) {
    if (raw === '' || raw == null) return {missing: true};
    const t = schema && schema.type;
    if (t === 'integer' || t === 'number') {
      const n = Number(raw);
      if (!Number.isFinite(n)) return {error: 'not a number'};
      if (t === 'integer' && !Number.isInteger(n)) return {error: 'not an integer'};
      return {value: n};
    }
    if (t === 'boolean') {
      if (raw === 'true') return {value: true};
      if (raw === 'false') return {value: false};
      return {error: 'expected true or false'};
    }
    if (t === 'object' || t === 'array' || (schema && (schema.properties || schema.items))) {
      try { return {value: JSON.parse(raw)}; } catch (e) { return {error: 'invalid JSON: ' + e.message}; }
    }
    return {value: raw};
  }
  function validateInstance(value, schema, doc, path, out) {
    schema = resolveRef(schema, doc);
    if (!schema || typeof schema !== 'object') return;
    const type = schema.type || (schema.properties ? 'object' : schema.items ? 'array' : null);
    if (value === null) { if (schema.nullable) return; out.push(path + ': null not allowed'); return; }
    if (Array.isArray(schema.enum) && !schema.enum.some(v => eq(v, value)))
      out.push(path + ': value not in enum [' + schema.enum.join(', ') + ']');
    if (type === 'object') {
      for (const key of schema.required || [])
        if (!(key in (value || {}))) out.push(path + '.' + key + ': required');
      for (const [key, prop] of Object.entries(schema.properties || {}))
        if (value && key in value) validateInstance(value[key], prop, doc, path + '.' + key, out);
    } else if (type === 'array') {
      if (!Array.isArray(value)) { out.push(path + ': expected array'); return; }
      if (schema.minItems != null && value.length < schema.minItems) out.push(path + ': fewer than minItems');
      if (schema.maxItems != null && value.length > schema.maxItems) out.push(path + ': exceeds maxItems');
      if (schema.items) value.forEach((v, i) => validateInstance(v, schema.items, doc, path + '[' + i + ']', out));
    } else if (type === 'integer' || type === 'number') {
      if (typeof value !== 'number') { out.push(path + ': expected number'); return; }
      if (schema.minimum != null && value < schema.minimum) out.push(path + ': below minimum ' + schema.minimum);
      if (schema.maximum != null && value > schema.maximum) out.push(path + ': above maximum ' + schema.maximum);
    } else if (type === 'string') {
      if (typeof value !== 'string') { out.push(path + ': expected string'); return; }
      if (schema.minLength != null && value.length < schema.minLength) out.push(path + ': shorter than minLength');
      if (schema.maxLength != null && value.length > schema.maxLength) out.push(path + ': longer than maxLength');
      if (schema.pattern && !new RegExp(schema.pattern).test(value)) out.push(path + ': does not match pattern');
    }
  }
  const eq = (a, b) => JSON.stringify(a) === JSON.stringify(b);

  // --- Request assembly ------------------------------------------------------
  function buildRequest(entry, doc, values, baseUrl) {
    const errors = [];
    const fields = collectFields(entry, doc);
    let url = String(baseUrl || '').replace(/\/+$/, '') + entry.path;
    const headers = {};
    const query = [];
    const bodyObj = Object.create(null);
    let bodyScalar = undefined;
    for (const f of fields) {
      const raw = values[f.kind + ':' + f.name];
      const c = coerce(raw, f.schema);
      if (c.error) { errors.push(f.name + ': ' + c.error); continue; }
      if (c.missing) { if (f.required) errors.push(f.name + ': required'); continue; }
      if (f.kind === 'path') { url = url.replace('{' + f.name + '}', encodeURIComponent(String(c.value))); }
      else if (f.kind === 'query') query.push(encodeURIComponent(f.name) + '=' + encodeURIComponent(String(c.value)));
      else if (f.kind === 'header') headers[f.name.toLowerCase()] = String(c.value);
      else if (f.kind === 'cookie') headers['cookie'] = (headers['cookie'] ? headers['cookie'] + '; ' : '') + f.name + '=' + c.value;
      else if (f.name === '__body__') bodyScalar = c.value;
      else bodyObj[f.name] = c.value;
    }
    if (query.length) url += (url.includes('?') ? '&' : '?') + query.join('&');
    const bodyHas = bodyScalar !== undefined || Object.keys(bodyObj).length > 0;
    const body = bodyScalar !== undefined ? bodyScalar : (bodyHas ? bodyObj : undefined);
    return {method: entry.verb.toUpperCase(), url, headers, body: body === undefined ? null : body,
      bodyType: bodyScalar !== undefined ? 'scalar' : 'object', errors, operation: entry.op,
      contentType: (fields.find(f => f.kind === 'body') || {}).mt || 'application/json'};
  }

  // --- Snippet generation ----------------------------------------------------
  function shellQuote(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'"; }
  function buildCurl(req) {
    let out = 'curl -i -X ' + req.method + ' ' + shellQuote(req.url);
    for (const [h, v] of Object.entries(req.headers)) out += ' \\\n  -H ' + shellQuote(h + ': ' + v);
    if (req.body !== null) {
      const json = req.bodyType === 'scalar' ? JSON.stringify(req.body) : JSON.stringify(req.body, null, 2);
      out += ' \\\n  -H ' + shellQuote('content-type: ' + req.contentType) + ' \\\n  --data-raw ' + shellQuote(json);
    }
    return out;
  }
  function buildTS(req) {
    const lines = ['const res = await fetch(' + JSON.stringify(req.url) + ', {',
      '  method: ' + JSON.stringify(req.method) + ','];
    const h = Object.assign({}, req.headers);
    if (req.body !== null) h['content-type'] = req.contentType;
    if (Object.keys(h).length) lines.push('  headers: ' + JSON.stringify(h, null, 4).replace(/\n/g, '\n  ') + ',');
    if (req.body !== null) {
      const json = req.bodyType === 'scalar' ? JSON.stringify(req.body) : JSON.stringify(req.body, null, 2);
      lines.push('  body: JSON.stringify(' + json + '),');
    }
    lines.push('});', 'const data = await res.text();',
      'console.log(res.status, [...res.headers], data);');
    return lines.join('\n');
  }
  function buildBlood(req) {
    const method = req.method.toLowerCase();
    if (!['get','post','put','delete','patch','head','options'].includes(method)) return '// Unsupported test method';
    let url;
    try { url = new URL(req.url); } catch { return '// Enter a valid base URL'; }
    const quote = value => JSON.stringify(value).replaceAll('$', () => '$$');
    const lines = ['// In a test with your http.App layer provided', 'let reply = bloodline.Client.new().' + method + '(' + quote(url.pathname + url.search) + ')'];
    for (const [h, v] of Object.entries(req.headers)) lines.push('    .header(' + quote(h) + ', ' + quote(String(v)) + ')');
    if (req.body !== null) lines.push('    .json(' + quote(JSON.stringify(req.body)) + ')');
    lines.push('    .send()', 'reply.expect_ok()');
    return lines.join('\n');
  }

  // --- Loopback gate ---------------------------------------------------------
  function isLoopback(urlText) {
    try {
      const url = new URL(urlText);
      if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) return false;
      const host = url.hostname.replace(/^\[|\]$/g, '').toLowerCase();
      return host === 'localhost' || host === '::1' ||
        host === '127.0.0.1' || /^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host);
    } catch (e) { return false; }
  }

  // --- DOM rendering ---------------------------------------------------------
  function copyText(text, btn) {
    const flash = () => { const t = btn.textContent; btn.textContent = 'Copied'; setTimeout(() => { btn.textContent = t; }, 1200); };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(flash, () => fallback());
    } else fallback();
    function fallback() {
      const ta = el('textarea'); ta.value = text; ta.style.position = 'fixed'; ta.style.top = '-1000px';
      document.body.appendChild(ta); ta.select();
      try { document.execCommand('copy'); flash(); } catch (e) {} finally { ta.remove(); }
    }
  }

  function snippetBlock(title, text, btnLabel) {
    const wrap = el('div', null); wrap.className = 'explorer-snippet';
    wrap.append(el('h3', title));
    const pre = el('pre'); const code = el('code'); code.textContent = text; pre.append(code);
    const b = button(btnLabel || 'Copy');
    b.onclick = () => copyText(text, b);
    const head = el('div'); head.append(b);
    wrap.append(head, pre);
    return wrap;
  }

  function renderOperation(entry, doc, box) {
    box.replaceChildren(el('h2', entry.title));
    if (entry.op.summary) box.append(el('p', entry.op.summary));
    const guarded = entry.op['x-bloodline-guarded'];
    if (typeof guarded === 'boolean')
      box.append(el('p', guarded ? 'Bloodline guard registered' : 'No Bloodline guard registered'));

    const fields = collectFields(entry, doc);
    const values = Object.create(null);
    for (const f of fields) values[f.kind + ':' + f.name] = inputValue(f.example);

    const base = el('input'); base.type = 'text';
    base.value = defaultBaseUrl(); base.spellcheck = false;
    box.append(el('h3', 'Request'), label('Base URL (loopback only)', base));

    const form = el('div'); form.className = 'explorer-fields';
    const inputs = Object.create(null);
    for (const f of fields) {
      const key = f.kind + ':' + f.name;
      const schema = f.schema || {};
      let input;
      if (Array.isArray(schema.enum)) {
        input = el('select');
        for (const v of schema.enum) { const o = el('option', String(v)); o.value = String(v); input.append(o); }
        input.value = String(values[key]);
      } else if (schema.type === 'boolean') {
        input = el('input'); input.type = 'checkbox'; input.checked = values[key] === 'true';
      } else if (schema.type === 'object' || schema.type === 'array' || schema.properties || schema.items) {
        input = el('textarea'); input.rows = 6; input.value = values[key]; input.spellcheck = false;
      } else {
        input = el('input');
        input.type = schema.type === 'integer' || schema.type === 'number' ? 'number' : 'text';
        if (schema.format === 'date') input.type = 'date';
        if (schema.format === 'date-time') input.type = 'datetime-local';
        input.value = values[key];
      }
      input.oninput = () => { values[key] = readInput(input, schema); sync(); };
      input.onchange = input.oninput;
      inputs[key] = input;
      const lab = label(f.name + ' (' + f.kind + (schema.type ? ': ' + schema.type : '') + (f.required ? ', required' : '') + ')', input);
      form.append(lab);
    }
    box.append(form);

    const examples = collectExamples(entry, doc);
    if (examples.length) {
      const sel = el('select');
      sel.append(el('option', 'Load an example…'));
      examples.forEach((ex, i) => { const o = el('option', ex.name); o.value = String(i); sel.append(o); });
      sel.onchange = () => {
        const ex = examples[Number(sel.value)];
        if (!ex) return;
        applyExample(ex.value, fields, values, inputs);
        sync();
      };
      box.append(label('Examples', sel));
    }

    const preview = el('div'); preview.className = 'explorer-preview';
    const runWrap = el('div'); runWrap.className = 'explorer-run';
    const status = el('div'); status.setAttribute('role', 'status'); status.className = 'explorer-status';
    const contract = el('details');
    contract.append(el('summary', 'Operation schema'), el('pre', JSON.stringify(entry.op, null, 2)));
    box.append(runWrap, status, contract, preview);

    base.oninput = sync;
    function currentRequest() { return buildRequest(entry, doc, values, base.value); }
    function sync() {
      const req = currentRequest();
      preview.replaceChildren(
        snippetBlock('curl', buildCurl(req)),
        snippetBlock('TypeScript', buildTS(req)),
        snippetBlock('Blood', buildBlood(req)));
      const local = isLoopback(location.href);
      const loop = local && isLoopback(req.url);
      const send = button(loop ? 'Send request' : 'Send blocked: not loopback');
      send.className = 'explorer-send';
      send.disabled = !loop;
      send.onclick = () => execute(req, status, send);
      runWrap.replaceChildren(...(local ? [send] : []));
      status.textContent = loop ? '' : 'Run bloodline-cli dev --playground locally and select a loopback API to send requests.';
    }
    sync();
  }

  function execute(req, status, btn) {
    if (!isLoopback(location.href) || !isLoopback(req.url)) return;
    const reqErrors = req.errors.slice();
    if (reqErrors.length) {
      const box = el('pre'); box.textContent = 'Request validation failed:\n- ' + reqErrors.join('\n- ');
      status.replaceChildren(el('p', 'Request not sent.'), box);
      return;
    }
    btn.disabled = true; const prev = btn.textContent; btn.textContent = 'Sending…';
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 15000);
    const started = performance.now();
    const init = {credentials: 'omit', redirect: 'error', method: req.method, headers: Object.assign({}, req.headers), signal: controller.signal};
    if (req.body !== null) {
      init.headers['content-type'] = req.contentType;
      init.body = JSON.stringify(req.body);
    }
    fetch(req.url, init).then(async res => {
      const duration = performance.now() - started;
      const text = await res.text();
      const head = el('p');
      head.append(el('strong', res.status + ' ' + res.statusText + ' · '),
        el('span', duration.toFixed(1) + ' ms'));
      const hlist = el('ul');
      res.headers.forEach((v, k) => hlist.append(el('li', k + ': ' + v)));
      const body = el('pre'); body.textContent = text || '(empty body)';
      const detail = el('details'); detail.append(el('summary', 'Response body'), body);
      const checks = el('div');
      renderResponseValidation(checks, req, res, text);
      status.replaceChildren(head, el('h4', 'Response headers'), hlist, checks, detail);
    }).catch(err => {
      status.replaceChildren(el('p', 'Request failed: ' + (err && err.message || err)));
    }).finally(() => {
      clearTimeout(timer); btn.disabled = false; btn.textContent = prev;
    });
  }

  function renderResponseValidation(box, req, res, text) {
    const schema = responseSchema(req, res.status);
    const p = el('p', schema ? 'Response validation' : 'No response schema declared for status ' + res.status);
    box.append(p);
    if (!schema) return;
    let parsed;
    try { parsed = JSON.parse(text); }
    catch (e) { box.append(el('pre', 'Body is not JSON: ' + e.message)); return; }
    const out = [];
    validateInstance(parsed, schema, docRef(res), '$', out);
    box.append(el('pre', out.length ? 'Issues:\n- ' + out.join('\n- ') : 'Body matches the declared schema.'));
  }
  function responseSchema(req, status) {
    // req is rebuilt with the operation attached for response lookup.
    const op = req.operation;
    if (!op || !op.responses) return null;
    const key = Object.keys(op.responses).find(k => String(k) === String(status) ||
      (String(status)[0] && String(k) === String(status)[0] + 'XX'));
    const def = key && op.responses[key];
    const c = def && def.content && (def.content['application/json'] || Object.values(def.content)[0]);
    return c && c.schema;
  }
  function docRef() { return currentDoc; }

  function applyExample(value, fields, values, inputs) {
    if (!value || typeof value !== 'object') return;
    const src = value.requestBody !== undefined ? Object.assign({}, value.parameters,
      value.requestBody && typeof value.requestBody === 'object' ? flattenBody(value.requestBody) : {__body__: value.requestBody})
      : value;
    for (const f of fields) {
      const key = f.kind + ':' + f.name;
      let raw;
      if (f.kind === 'body' && f.name === '__body__') raw = src.__body__ !== undefined ? src.__body__ : value;
      else raw = src[f.name];
      if (raw === undefined) continue;
      values[key] = inputValue(raw);
      const input = inputs[key];
      if (!input) continue;
      if (input.type === 'checkbox') input.checked = String(raw) === 'true';
      else input.value = values[key];
    }
  }
  function flattenBody(b) { const o = {}; for (const [k, v] of Object.entries(b)) o[k] = v; return o; }
  function readInput(input, schema) {
    if (input.type === 'checkbox') return String(input.checked);
    return input.value;
  }
  function defaultBaseUrl() {
    try {
      if (typeof location !== 'undefined' && isLoopback(location.href) && location.port !== '18488') return location.origin;
    } catch (e) {}
    return 'http://127.0.0.1:18486';
  }

  // --- Page wiring -----------------------------------------------------------
  let entries = [];
  let currentDoc = null;

  function boot() {
    if (typeof document === 'undefined' || !byId('operations')) return;
    const originSel = byId('origin');
    const ports = [
      ['app.MapGet("/items/{id}", (ulong id) => Find(id));',
       'Implement Lookup for Catalog. The adapter checks a positive ID, calls find with your context and serializes the returned item.'],
      ['mux.HandleFunc("GET /items/{id}", find)',
       'The adapter binds the ID. To control the response directly, use .write(find) with bloodline.number(req, "id").'],
      ['Router::new().route("/items/{id}", get(find))',
       'Use Lookup for a single positive integer. Use a typed model for additional path, query or header values.']
    ];
    if (originSel) originSel.onchange = () => {
      const [code, note] = ports[originSel.selectedIndex];
      byId('origin-code').textContent = code;
      byId('port-note').textContent = note;
    };
    if (originSel) originSel.onchange();

    function render() {
      const input = (byId('filter').value || '').toLowerCase().trim();
      const list = entries.filter(row => row.title.toLowerCase().includes(input));
      byId('summary').textContent = list.length + ' of ' + entries.length + ' operations';
      const nav = byId('operations');
      nav.replaceChildren();
      byId('operation').replaceChildren();
      for (const entry of list) {
        const btn = el('button', entry.title);
        btn.setAttribute('aria-pressed', 'false');
        btn.onclick = () => {
          for (const link of nav.children) link.setAttribute('aria-pressed', String(link === btn));
          renderOperation(entry, currentDoc, byId('operation'));
        };
        nav.append(btn);
      }
      if (nav.firstElementChild) nav.firstElementChild.click();
      else if (entries.length === 0) byId('summary').textContent = 'No operations matched.';
    }

    function load(raw) {
      let doc;
      try {
        doc = JSON.parse(raw, (key, value, ctx) =>
          typeof value === 'number' && !Number.isSafeInteger(value) && ctx && ctx.source && JSON.rawJSON
            ? JSON.rawJSON(ctx.source) : value);
      } catch (e) {
        byId('summary').textContent = 'Could not read the contract JSON. ' + e.message;
        return;
      }
      currentDoc = doc;
      entries = parse(doc);
      byId('filter').value = '';
      render();
    }

    byId('document').onchange = async event => {
      const file = event.target.files[0];
      if (!file) return;
      try {
        if (file.size > 2000000) throw Error('Choose a file under 2 MB.');
        load(await file.text());
      } catch (error) {
        byId('summary').textContent = 'Could not open file. ' + error.message;
      }
    };
    byId('filter').oninput = render;

    const apiNode = byId('api');
    if (apiNode) try {
      const symbols = JSON.parse(apiNode.textContent);
      const oninput = () => {
        const term = byId('symbols').value.trim().toLowerCase();
        const rows = symbols.filter(([sig]) => sig.toLowerCase().includes(term));
        const box = byId('declarations');
        box.replaceChildren(el('small', rows.length + ' matches · showing up to 30'));
        for (const [sig, source] of rows.slice(0, 30)) {
          const a = el('a', sig);
          a.href = 'https://github.com/skyvis-my/bloodline/blob/main/bloodline/' + source;
          box.append(a);
        }
      };
      byId('symbols').oninput = oninput;
      oninput();
    } catch (e) {}

    const catalogNode = byId('catalog');
    if (catalogNode && catalogNode.textContent && catalogNode.textContent.trim()[0] === '{') load(catalogNode.textContent);
  }
  boot();

  return {parse, resolveRef, collectFields, collectExamples, validateInstance,
    buildRequest, buildCurl, buildTS, buildBlood, isLoopback, inputValue, coerce};
})();

if (typeof module !== 'undefined' && module.exports) module.exports = explorer;
if (typeof globalThis !== 'undefined') globalThis.BloodlineExplorer = explorer;
