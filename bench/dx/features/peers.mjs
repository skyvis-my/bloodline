// Shared response policy and multipart adapter. Each peer owns its routing.
import { createServer } from 'node:http'
import { Readable } from 'node:stream'
const [name, portArg = '18487', limitArg = '10'] = process.argv.slice(2)
const host = '127.0.0.1', port = Number(portArg), limit = Number(limitArg)
const headers = { 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' }
const reply = (status, body) => Response.json(body, { status, headers })
const routes = [
  ['get', '/health', () => new Response('ready')],
  ['get', '/orders/:id', (req, id) => id === '42' ? reply(200, { id: 42 }) : reply(404, { error: 'missing' })],
  ['post', '/orders', async req => {
    const quantity = (await req.json().catch(() => null))?.quantity
    return Number.isInteger(quantity) && quantity >= 1 && quantity <= limit
      ? reply(201, { quantity }) : reply(422, { error: 'invalid' })
  }],
  ['get', '/cookie', req => (req.headers.get('cookie') ?? '').split(';').some(s => s.trim() === 'theme=dark')
    ? new Response('dark', { headers: { 'set-cookie': 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/' } })
    : new Response('denied', { status: 403 })],
  ['post', '/upload', async req => {
    const file = (await req.formData().catch(() => null))?.get('file')
    if (!(file instanceof File)) return new Response('missing', { status: 422 })
    return file.size > 106000000 ? new Response('large', { status: 413 }) : new Response(String(file.size))
  }]
].map(([method, path, fn]) => [method, path, (req, id) =>
  path.startsWith('/orders') && req.headers.get('x-demo-role') !== 'member'
    ? reply(403, { error: 'denied' }) : fn(req, id)])

function request(req, payload = req) {
  return new Request('http://' + host + req.url, { method: req.method, headers: req.headers,
    ...(req.method === 'POST' ? { body: Readable.toWeb(payload), duplex: 'half' } : {}) })
}
async function send(res, promise) {
  const response = await promise
  res.writeHead(response.status, Object.fromEntries(response.headers))
  res.end(Buffer.from(await response.arrayBuffer()))
}
if (name === 'polka' || name === 'tinyhttp') {
  const app = name === 'polka' ? (await import('polka')).default() : new (await import('@tinyhttp/app')).App()
  for (const [method, path, fn] of routes)
    app[method](path, (req, res) => send(res, fn(request(req), req.params.id)))
  app.listen(port, host)
} else if (name === 'itty') {
  const { Router } = await import('itty-router')
  const router = Router()
  for (const [method, path, fn] of routes)
    router[method](path, req => fn(req, req.params.id))
  router.all('*', () => new Response('missing', { status: 404 }))
  createServer((req, res) => send(res, router.fetch(request(req)))).listen(port, host)
} else if (name === 'h3') {
  const { createApp, createRouter, eventHandler, toNodeListener } = await import('h3')
  const app = createApp(), router = createRouter()
  for (const [method, path, fn] of routes)
    router[method](path, eventHandler(event => fn(request(event.node.req), event.context.params.id)))
  app.use(router)
  createServer(toNodeListener(app)).listen(port, host)
} else if (name === 'hapi') {
  const { default: Hapi } = await import('@hapi/hapi')
  const app = Hapi.server({ port, host })
  for (const [method, path, fn] of routes) {
    app.route({ method: method.toUpperCase(), path: path.replace(':id', '{id}'),
      options: method === 'post' ? { payload: { parse: false, output: 'stream', maxBytes: 107000000 } } : {},
      handler: async (req, h) => {
        const result = await fn(request(req.raw.req, req.payload), req.params.id)
        const out = h.response(Buffer.from(await result.arrayBuffer())).code(result.status)
        for (const [key, value] of result.headers) out.header(key, value)
        return out
      } })
  }
  await app.start()
} else throw new Error('unknown peer')
