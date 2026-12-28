import Koa from 'koa'
import Router from '@koa/router'
import { json } from 'node:stream/consumers'

const app = new Koa()
const router = new Router()
router.get('/health', ctx => { ctx.body = 'ready' })
router.use('/orders', async (ctx, next) => {
  ctx.set('Cache-Control', 'no-store')
  ctx.set('X-Content-Type-Options', 'nosniff')
  if (ctx.get('x-demo-role') !== 'member') {
    ctx.status = 403
    ctx.body = { error: 'denied' }
    return
  }
  await next()
})
router.get('/orders/:id', ctx => {
  if (ctx.params.id !== '42') {
    ctx.status = 404
    ctx.body = { error: 'missing' }
  } else ctx.body = { id: 42 }
})
router.post('/orders', async ctx => {
  const body = await json(ctx.req).catch(() => null)
  const quantity = body?.quantity
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10) {
    ctx.status = 422
    ctx.body = { error: 'invalid' }
  } else {
    ctx.status = 201
    ctx.body = { quantity }
  }
})
app.use(router.routes())
app.listen(18487, '127.0.0.1')
