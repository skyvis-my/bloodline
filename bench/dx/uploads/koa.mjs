import Koa from 'koa'
import Busboy from 'busboy'
import { parseCookie } from 'cookie'

const app = new Koa()
const MAX = 106_000_000

function text(ctx, status, body) {
  ctx.status = status
  ctx.type = 'text/plain'
  ctx.body = body
}

function upload(ctx) {
  return new Promise((done) => {
    let size = 0
    let seen = false
    let capped = false
    let settled = false

    const settle = (status, body) => {
      if (settled) return
      settled = true
      text(ctx, status, body)
      done()
    }

    const busboy = Busboy({
      headers: ctx.headers,
      // busboy fires 'limit' at exactly fileSize, so +1 admits the full cap.
      limits: { fileSize: MAX + 1 },
    })

    busboy.on('file', (field, stream, _info) => {
      if (field !== 'file') {
        stream.resume()
        return
      }
      seen = true
      stream.on('limit', () => { capped = true })
      stream.on('data', (chunk) => { size += chunk.length })
      stream.on('error', () => settle(422, 'unreadable'))
      stream.resume()
    })
    busboy.on('finish', () => {
      if (capped) settle(413, 'LIMIT_FILE_SIZE')
      else if (!seen) settle(422, 'missing')
      else settle(200, String(size))
    })
    busboy.on('error', () => settle(422, 'malformed'))

    ctx.req.on('aborted', () => {
      busboy.destroy()
      settle(400, 'aborted')
    })
    ctx.req.pipe(busboy)
  })
}

app.use((ctx) => {
  if (ctx.method === 'GET' && ctx.path === '/health') return text(ctx, 200, 'ready')

  if (ctx.method === 'GET' && ctx.path === '/cookie') {
    if (parseCookie(ctx.headers.cookie ?? '').theme !== 'dark') return text(ctx, 403, 'denied')
    ctx.append('Set-Cookie', 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/')
    return text(ctx, 200, 'dark')
  }

  if (ctx.method === 'POST' && ctx.path === '/upload') return upload(ctx)

  ctx.status = 404
})

app.listen(18505, '127.0.0.1')
