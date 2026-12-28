import Fastify from 'fastify'
import cookie from '@fastify/cookie'
import multipart from '@fastify/multipart'

const app = Fastify({ logger: false })

await app.register(cookie)
await app.register(multipart, { limits: { fileSize: 106_000_000 }, throwFileSizeLimit: false })

app.get('/health', async (_req, reply) => reply.type('text/plain').send('ready'))

app.get('/cookie', async (req, reply) => {
  if (req.cookies.theme !== 'dark') return reply.code(403).type('text/plain').send('denied')
  reply.header('set-cookie', 'theme=dark; HttpOnly; Secure; SameSite=Lax; Path=/')
  return reply.type('text/plain').send('dark')
})

app.post('/upload', async (req, reply) => {
  if (!req.isMultipart()) return reply.code(422).type('text/plain').send('missing')

  let size = 0
  let received = false

  try {
    for await (const part of req.parts()) {
      if (part.type !== 'file') continue
      if (part.fieldname !== 'file') {
        part.file.resume()
        continue
      }
      received = true
      for await (const chunk of part.file) size += chunk.length
      if (part.file.truncated) return reply.code(413).type('text/plain').send('too large')
    }
  } catch {
    return reply.code(400).type('text/plain').send('malformed')
  }

  if (!received) return reply.code(422).type('text/plain').send('missing')
  return reply.code(200).type('text/plain').send(String(size))
})

await app.listen({ port: 18503, host: '127.0.0.1' })
