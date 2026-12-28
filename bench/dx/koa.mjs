import Koa from 'koa'
import Router from '@koa/router'

const app = new Koa()
const router = new Router()
router.get('/orders/:id', ctx => {
  ctx.set('Cache-Control', 'no-store')
  ctx.set('X-Content-Type-Options', 'nosniff')
  if (ctx.get('x-demo-role') !== 'member') {
    ctx.status = 403
    ctx.body = { error: 'denied' }
  } else if (ctx.params.id !== '42') {
    ctx.status = 404
    ctx.body = { error: 'missing' }
  } else ctx.body = { id: 42 }
})
app.use(router.routes())
app.listen(18485, '127.0.0.1')
