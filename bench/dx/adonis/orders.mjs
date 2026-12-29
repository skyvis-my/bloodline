// Isolated HTTP fixture using Adonis's server and body parser factories.
import { createServer } from 'node:http'
import { ServerFactory } from '@adonisjs/core/factories/http'
import { BodyParserMiddlewareFactory } from '@adonisjs/core/factories/bodyparser'
import { AppFactory } from '@adonisjs/core/factories/app'
import vine from '@vinejs/vine'

const app = new AppFactory().create(new URL('./', import.meta.url))
await app.init()
await app.boot()
const server = new ServerFactory().merge({ app }).create()
const router = server.getRouter()
const parser = new BodyParserMiddlewareFactory().create()
const order = vine.compile(vine.object({
  quantity: vine.number({ strict: true }).withoutDecimals().min(1).max(10)
}))

router.get('/health', () => 'ready')
router.group(() => {
  router.get('/:id', ({ params, response }) =>
    params.id === '42' ? { id: 42 } : response.notFound({ error: 'missing' }))
  router.post('/', async (ctx) => {
    try {
      await parser.handle(ctx, async () => {})
      const draft = await order.validate(ctx.request.body())
      return ctx.response.created(draft)
    } catch (error) {
      if (error.status !== 422 && error.status !== 400) throw error
      return ctx.response.unprocessableEntity({ error: 'invalid' })
    }
  })
}).prefix('/orders').use(async ({ request, response }, next) => {
  response.header('Cache-Control', 'no-store')
  response.header('X-Content-Type-Options', 'nosniff')
  if (request.header('x-demo-role') !== 'member') return response.forbidden({ error: 'denied' })
  return next()
})

await server.boot()
createServer(server.handle.bind(server)).listen(18487, '127.0.0.1')
