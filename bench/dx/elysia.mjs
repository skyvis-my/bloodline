import { Elysia } from 'elysia'

new Elysia()
  .get('/orders/:id', ({ set, headers, params, status }) => {
    set.headers['cache-control'] = 'no-store'
    set.headers['x-content-type-options'] = 'nosniff'
    if (headers['x-demo-role'] !== 'member') return status(403, { error: 'denied' })
    if (params.id !== '42') return status(404, { error: 'missing' })
    return { id: 42 }
  })
  .listen({ hostname: '127.0.0.1', port: 18485 })
