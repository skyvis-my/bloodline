import { Elysia, t } from 'elysia'

new Elysia()
  .get('/health', () => 'ready')
  .onRequest(({ request, set, status }) => {
    if (!new URL(request.url).pathname.startsWith('/orders')) return
    set.headers['cache-control'] = 'no-store'
    set.headers['x-content-type-options'] = 'nosniff'
    if (request.headers.get('x-demo-role') !== 'member') return status(403, { error: 'denied' })
  })
  .onError(({ error, status }) => {
    if (['validation', 'parse'].includes(error.code)) return status(422, { error: 'invalid' })
  })
  .get('/orders/:id', ({ params, status }) => {
    if (params.id !== '42') return status(404, { error: 'missing' })
    return { id: 42 }
  })
  .post('/orders', {
    body: t.Object({ quantity: t.Number({ multipleOf: 1, minimum: 1, maximum: 10 }) })
  }, ({ body, status }) => status(201, { quantity: body.quantity }))
  .listen({ hostname: '127.0.0.1', port: 18487 })
