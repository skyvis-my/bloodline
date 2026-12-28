import { Hono } from 'hono'
import { getCookie, setCookie } from 'hono/cookie'
import { serve } from '@hono/node-server'

const MAX_BYTES = 106000000
// Multipart framing adds bytes around the part, so the early body guard needs headroom.
const FRAMING_ALLOWANCE = 8192

const app = new Hono()

app.get('/health', (c) => c.text('ready'))

app.get('/cookie', (c) => {
  if (getCookie(c, 'theme') !== 'dark') return c.text('forbidden', 403)
  setCookie(c, 'theme', 'dark', { path: '/', httpOnly: true, secure: true, sameSite: 'Lax' })
  return c.text('dark')
})

app.post('/upload', async (c) => {
  const declared = Number(c.req.header('content-length'))
  if (Number.isFinite(declared) && declared > MAX_BYTES + FRAMING_ALLOWANCE) return c.text('too large', 413)

  const file = (await c.req.formData()).get('file')
  if (!(file instanceof File)) return c.text('missing file', 422)
  if (file.size > MAX_BYTES) return c.text('too large', 413)

  return c.text(String(file.size))
})

serve({ fetch: app.fetch, port: 18504, hostname: '127.0.0.1' })
