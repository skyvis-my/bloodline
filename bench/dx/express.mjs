import express from 'express'

const app = express()
app.disable('x-powered-by')
app.get('/orders/:id', (req, res) => {
  res.set('Cache-Control', 'no-store')
  res.set('X-Content-Type-Options', 'nosniff')
  if (req.get('x-demo-role') !== 'member') return res.status(403).json({ error: 'denied' })
  if (req.params.id !== '42') return res.status(404).json({ error: 'missing' })
  res.json({ id: 42 })
})
app.listen(18485, '127.0.0.1')
