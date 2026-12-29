import Fastify from 'fastify'

const app = Fastify({ ajv: { customOptions: { coerceTypes: false } } })
app.get('/health', async () => 'ready')
app.register(async orders => {
  orders.addHook('onRequest', async (req, reply) => {
    reply.header('Cache-Control', 'no-store')
    reply.header('X-Content-Type-Options', 'nosniff')
    if (req.headers['x-demo-role'] !== 'member') return reply.code(403).send({ error: 'denied' })
  })
  orders.setErrorHandler((err, req, reply) => {
    if (err.statusCode === 400) return reply.code(422).send({ error: 'invalid' })
    throw err
  })
  orders.get('/orders/:id', async (req, reply) => {
    if (req.params.id !== '42') return reply.code(404).send({ error: 'missing' })
    return { id: 42 }
  })
  const body = {
    type: 'object', required: ['quantity'],
    properties: { quantity: { type: 'integer', minimum: 1, maximum: 10 } }
  }
  orders.post('/orders', { schema: { body } }, async (req, reply) => {
    return reply.code(201).send({ quantity: req.body.quantity })
  })
})
await app.listen({ host: '127.0.0.1', port: 18487 })
