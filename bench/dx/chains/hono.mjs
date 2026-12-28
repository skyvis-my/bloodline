import { Hono } from 'hono'
import { serve } from '@hono/node-server'

const member = (c, next) => {
  c.header('Cache-Control', 'no-store')
  c.header('X-Content-Type-Options', 'nosniff')
  if (c.req.header('x-demo-role') !== 'member') return c.json({ error: 'denied' }, 403)
  return next()
}
const permit = i => (c, next) =>
  c.req.header('x-permits')?.[i] === '1' ? next() : c.json({ error: 'denied' }, 403)
const read = c => c.req.param('id') === '42' ? c.json({ id: 42 }) : c.json({ error: 'missing' }, 404)

const app = new Hono()
for (const n of [0, 1, 3, 5, 10]) {
  app.get('/orders/' + n + '/:id', member, ...Array.from({length:n}, (_, i) => permit(i)), read)
}
serve({ fetch: app.fetch, hostname: '127.0.0.1', port: 18489 })
