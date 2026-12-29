import express from 'express'

const app = express()
app.disable('x-powered-by')
app.get('/health', (req, res) => res.send('ready'))
app.use('/orders', (req, res, next) => {
  res.set('Cache-Control', 'no-store')
  res.set('X-Content-Type-Options', 'nosniff')
  if (req.get('x-demo-role') !== 'member') return res.status(403).json({ error: 'denied' })
  next()
})
app.get('/orders/:id', (req, res) => {
  if (req.params.id !== '42') return res.status(404).json({ error: 'missing' })
  res.json({ id: 42 })
})
app.post('/orders', express.json(), (req, res) => {
  const quantity = req.body?.quantity
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 10)
    return res.status(422).json({ error: 'invalid' })
  res.status(201).json({ quantity })
})
app.use((err, req, res, next) => {
  if (err.type === 'entity.parse.failed') return res.status(422).json({ error: 'invalid' })
  next(err)
})
app.listen(18487, '127.0.0.1')
