import express from 'express'
import multer from 'multer'
import { parseCookie } from 'cookie'

const app = express()
app.disable('x-powered-by')

const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 106_000_000 } })

app.get('/health', (_req, res) => {
  res.type('text/plain').send('ready')
})

app.get('/cookie', (req, res) => {
  if (parseCookie(req.headers.cookie ?? '').theme !== 'dark') return res.status(403).type('text/plain').send('denied')
  res.append('Set-Cookie', 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/')
  res.type('text/plain').send('dark')
})

app.post('/upload', upload.single('file'), (req, res) => {
  if (!req.file) return res.status(422).type('text/plain').send('missing')
  res.type('text/plain').send(String(req.file.buffer.length))
})

app.use((err, _req, res, _next) => {
  res.status(err.code === 'LIMIT_FILE_SIZE' ? 413 : 422).type('text/plain').send(String(err.code ?? err.message))
})

app.listen(18502, '127.0.0.1')
