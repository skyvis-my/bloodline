import { Hono } from 'hono'
import { serve } from '@hono/node-server'

const app = new Hono()
app.get('/orders/:id', c => {
  c.header('Cache-Control', 'no-store')
  c.header('X-Content-Type-Options', 'nosniff')
  if (c.req.header('x-demo-role') !== 'member') return c.json({ error: 'denied' }, 403)
  if (c.req.param('id') !== '42') return c.json({ error: 'missing' }, 404)
  return c.json({ id: 42 })
})
serve({ fetch: app.fetch, port: 18485, hostname: '127.0.0.1' })
