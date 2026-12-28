import Fastify from 'fastify'

const app = Fastify()
app.get('/orders/:id', async (req, reply) => {
  reply.header('Cache-Control', 'no-store')
  reply.header('X-Content-Type-Options', 'nosniff')
  if (req.headers['x-demo-role'] !== 'member') return reply.code(403).send({ error: 'denied' })
  if (req.params.id !== '42') return reply.code(404).send({ error: 'missing' })
  return { id: 42 }
})
await app.listen({ port: 18485, host: '127.0.0.1' })
