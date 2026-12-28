import { Elysia, t } from 'elysia'

const invalid = { error: 'invalid' }
const missing = { error: 'missing' }
const idSchema = t.Object({ id: t.String({ pattern: '^[0-9]+$' }) })

const app = new Elysia()
  .onError(({ error, status }) => {
    if (["validation", "parse"].includes(String(error.code).toLowerCase())) return status(422, invalid)
    if (error.code === 'not-found') return status(404, missing)
  })
  .get('/', () => 'hello')
  .get('/users/:id', {
    params: idSchema
  }, ({ params }) => ({ id: Number(params.id), name: 'Ada' }))
  .post('/users', {
    body: t.Object({
      name: t.String({ minLength: 1 }),
      age: t.Integer({ minimum: 0, maximum: 130 })
    })
  }, ({ body, status }) => status(201, { name: body.name, age: body.age }))
  .get('/orders/:id', {
    derive({ headers, status, set }) {
      set.headers['cache-control'] = 'no-store'
      if (headers['x-demo-role'] !== 'member') return status(403, { error: 'denied' })
      return { actor: 'ada' }
    }
  }, ({ params, actor, status }) => {
    const id = Number(params.id)
    if (!/^[0-9]+$/.test(params.id)) return status(422, invalid)
    if (id !== 42) return status(404, missing)
    return { id, actor, total_cents: 2599 }
  })

if (Bun.argv.includes("--scale")) {
  for (let i = 0; i < 256; i++) app.get(`/catalog/${i}`, () => "ok")
}
app.listen({ hostname: '127.0.0.1', port: 18483 })
