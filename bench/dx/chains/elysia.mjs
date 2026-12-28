import { Elysia } from 'elysia'

const member = ({ headers, set, status }) => {
  set.headers['cache-control'] = 'no-store'
  set.headers['x-content-type-options'] = 'nosniff'
  if (headers['x-demo-role'] !== 'member') return status(403, { error: 'denied' })
}
const permit = i => ({ headers, status }) => {
  if (headers['x-permits']?.[i] !== '1') return status(403, { error: 'denied' })
}
const read = ({ params, status }) =>
  params.id === '42' ? { id: 42 } : status(404, { error: 'missing' })

const app = new Elysia()
for (const n of [0, 1, 3, 5, 10]) {
  const beforeHandle = [member, ...Array.from({length:n}, (_, i) => permit(i))]
  app.get('/orders/' + n + '/:id', { beforeHandle }, read)
}
app.listen({ hostname: '127.0.0.1', port: 18489 })
