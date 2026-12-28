import { createRequire } from 'node:module'

const require = createRequire(new URL('../dx/package.json', import.meta.url))
const polka = require('polka')
const app = polka()

function respond(res, status, contentType, body) {
  res.writeHead(status, { 'Content-Type': contentType, 'Content-Length': Buffer.byteLength(body) })
  res.end(body)
}

app.get('/', (_req, res) => respond(res, 200, 'text/plain', 'Hello, World!'))
app.get('/users/:id', (req, res) => {
  const { id } = req.params
  if (!/^\d+$/.test(id) || BigInt(id) !== 42n) {
    respond(res, 404, 'application/json', '{"error":"missing"}')
    return
  }
  respond(res, 200, 'application/json', JSON.stringify({ id: 42, name: 'Ada' }))
})

app.listen(18090, '127.0.0.1')
