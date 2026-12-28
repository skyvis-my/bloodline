import { Hono } from 'hono'
import { serve } from '@hono/node-server'

const app = new Hono()
app.get('/health', c => c.text('ready'))
app.use('/orders/*', async (c, next) => {
  c.header('Cache-Control', 'no-store')
  c.header('X-Content-Type-Options', 'nosniff')
  if (c.req.header('x-demo-role') !== 'member') return c.json({ error: 'denied' }, 403)
  await next()
})
app.get('/orders/:id', c => {
  if (c.req.param('id') !== '42') return c.json({ error: 'missing' }, 404)
  return c.json({ id: 42 })
})
app.post('/orders', async c => {
  const body = await c.req.json().catch(() => null)
  const quantity = body?.quantity
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10)
    return c.json({ error: 'invalid' }, 422)
  return c.json({ quantity }, 201)
})
serve({ fetch: app.fetch, port: 18487, hostname: '127.0.0.1' })
