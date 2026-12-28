import { Elysia, t } from 'elysia'

new Elysia({
  serve: { maxRequestBodySize: 106000000 }
})
  .get('/health', () => 'ready')
  .get('/cookie', ({ cookie, status }) => {
    if (cookie.theme?.value !== 'dark') return status(403, 'denied')

    cookie.theme.set({
      value: 'dark',
      httpOnly: true,
      secure: true,
      sameSite: 'Lax',
      path: '/'
    })

    return 'dark'
  })
  .post(
    '/upload',
    {
      body: t.Form({
        file: t.File({
          minSize: '1k',
          maxSize: '100m'
        })
      })
    },
    ({ body }) => String(body.file.size)
  )
  .listen({ hostname: '127.0.0.1', port: 18501 })
