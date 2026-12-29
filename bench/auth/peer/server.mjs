import { createServer } from 'node:http'
import { toNodeHandler } from 'better-auth/node'
import { loadConfig } from './config.mjs'
import { createPeer } from './auth.mjs'

const config = loadConfig()
const peer = createPeer(config)
const handleAuth = toNodeHandler(peer.auth)

const json = (res, status, body, headers = {}) => {
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(payload),
    'cache-control': 'no-store',
    ...headers,
  })
  res.end(payload)
}

function headersFrom(req) {
  const headers = new Headers()
  for (const [name, value] of Object.entries(req.headers)) {
    if (Array.isArray(value)) for (const item of value) headers.append(name, item)
    else if (value !== undefined) headers.append(name, value)
  }
  return headers
}

async function readBody(req) {
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const raw = Buffer.concat(chunks).toString('utf8')
  if (!raw) return {}
  return JSON.parse(raw)
}

async function session(req) {
  return peer.auth.api.getSession({ headers: headersFrom(req) })
}

const routes = {
  'GET /': async (_req, res) => json(res, 200, { ok: true }),
  'GET /config': async (_req, res) => json(res, 200, {
    userTable: config.userTable,
    authPath: config.authPath,
    sessionTtlSeconds: config.sessionTtlSeconds,
    otpTtlSeconds: config.otpTtlSeconds,
    otpLength: config.otpLength,
    otpAllowedAttempts: config.otpAllowedAttempts,
    rateLimitEnabled: config.rateLimitEnabled,
    rateWindowSeconds: config.rateWindowSeconds,
    rateMax: config.rateMax,
    otpRateMax: config.otpRateMax,
    dbPoolSize: config.dbPoolSize,
    mailTransport: config.mailTransport,
    sessionCache: false,
  }),
  'GET /healthz': async (_req, res) => {
    try {
      await peer.db.selectFrom(config.userTable).select('id').limit(1).execute()
      json(res, 200, { ok: true, database: 'ready' })
    } catch (error) {
      json(res, 503, { ok: false, error: 'storage_unavailable', detail: String(error?.message ?? error) })
    }
  },
  'GET /session': async (req, res) => {
    const current = await session(req)
    if (!current) return json(res, 401, { error: 'unauthorized' })
    json(res, 200, {
      subject: current.user.id,
      authenticatedAt: current.session.createdAt,
      expiresAt: current.session.expiresAt,
    })
  },
  'GET /account': async (req, res) => {
    const current = await session(req)
    if (!current) return json(res, 401, { error: 'unauthorized' })
    const account = await peer.db
      .selectFrom(config.userTable)
      .select(['id', 'status', 'createdAt'])
      .where('id', '=', current.user.id)
      .executeTakeFirst()
    if (!account) return json(res, 401, { error: 'unauthorized' })
    if (account.status !== 'active') return json(res, 403, { error: 'forbidden' })
    json(res, 200, { id: account.id, name: current.user.name ?? null, createdAt: account.createdAt })
  },
  'POST /account/suspend': async (req, res) => {
    const current = await session(req)
    if (!current) return json(res, 401, { error: 'unauthorized' })
    const { status } = await readBody(req)
    if (!['active', 'suspended'].includes(status)) return json(res, 400, { error: 'bad_request' })
    await peer.db.updateTable(config.userTable).set({ status }).where('id', '=', current.user.id).execute()
    json(res, 200, { ok: true, status })
  },
}

const server = createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', config.baseUrl)
  try {
    if (url.pathname === config.authPath || url.pathname.startsWith(`${config.authPath}/`)) {
      await handleAuth(req, res)
      return
    }
    const handler = routes[`${req.method} ${url.pathname}`]
    if (!handler) {
      json(res, 404, { error: 'not_found' })
      return
    }
    await handler(req, res)
  } catch (error) {
    json(res, 500, { error: 'internal', detail: String(error?.message ?? error) })
  }
})

server.listen(config.port, config.host, () => {
  console.log(`peer: better-auth on http://${config.host}:${config.port}${config.authPath} (node ${process.version})`)
  console.log(`peer: account directory ${config.userTable}, mail sink file:${config.outbox}`)
})

const shutdown = async () => {
  server.close()
  await peer.close()
  process.exit(0)
}
process.on('SIGINT', shutdown)
process.on('SIGTERM', shutdown)
