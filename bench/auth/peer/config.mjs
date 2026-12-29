const defaults = {
  host: '127.0.0.1',
  port: 18491,
  authPath: '/api/auth',
  sessionTtlSeconds: 3600,
  otpTtlSeconds: 600,
  otpLength: 6,
  otpAllowedAttempts: 3,
  rateWindowSeconds: 60,
  rateMax: 100,
  otpRateMax: 100,
  dbPoolSize: 10,
  accounts: 10_000,
}

function num(env, key, fallback) {
  const raw = env[key]
  if (raw === undefined || raw === '') return fallback
  const value = Number(raw)
  if (!Number.isInteger(value) || value <= 0) throw new Error(`${key} must be a positive integer, got ${raw}`)
  return value
}

function list(env, key, fallback) {
  const items = (env[key] ?? '').split(',').map((item) => item.trim()).filter(Boolean)
  return items.length ? items : fallback
}

export function loadConfig(env = process.env) {
  const errors = []
  const databaseUrl = env.DATABASE_URL ?? ''
  if (!databaseUrl.startsWith('postgresql://') && !databaseUrl.startsWith('postgres://')) {
    errors.push('DATABASE_URL must be a postgresql:// URL (use scripts/db.sh up to get one)')
  }
  const secret = env.BETTER_AUTH_SECRET ?? ''
  if (secret.length < 32) errors.push('BETTER_AUTH_SECRET must be at least 32 characters')

  const host = env.PEER_HOST ?? defaults.host
  const port = num(env, 'PEER_PORT', defaults.port)
  const baseUrl = env.BETTER_AUTH_URL ?? `http://${host}:${port}`
  const outbox = env.PEER_OUTBOX
  if (host !== '127.0.0.1' && host !== 'localhost' && env.PEER_ALLOW_NON_LOOPBACK !== '1') {
    errors.push('the peer mail sink returns codes; bind loopback or set PEER_ALLOW_NON_LOOPBACK=1')
  }

  if (errors.length) throw new Error(`peer configuration invalid:\n  - ${errors.join('\n  - ')}`)

  return {
    host,
    port,
    baseUrl,
    secret,
    databaseUrl,
    authPath: env.PEER_AUTH_PATH ?? defaults.authPath,
    outbox: outbox || new URL('.outbox', import.meta.url).pathname,
    userTable: env.PEER_USER_TABLE ?? 'app_user',
    sessionTtlSeconds: num(env, 'PEER_SESSION_TTL_SECONDS', defaults.sessionTtlSeconds),
    otpTtlSeconds: num(env, 'PEER_OTP_TTL_SECONDS', defaults.otpTtlSeconds),
    otpLength: num(env, 'PEER_OTP_LENGTH', defaults.otpLength),
    otpAllowedAttempts: num(env, 'PEER_OTP_ALLOWED_ATTEMPTS', defaults.otpAllowedAttempts),
    rateLimitEnabled: (env.PEER_RATE_LIMIT ?? 'enabled') !== 'disabled',
    rateWindowSeconds: num(env, 'PEER_RATE_WINDOW_SECONDS', defaults.rateWindowSeconds),
    rateMax: num(env, 'PEER_RATE_MAX', defaults.rateMax),
    otpRateMax: num(env, 'PEER_OTP_RATE_MAX', defaults.otpRateMax),
    trustedOrigins: list(env, 'PEER_TRUSTED_ORIGINS', [baseUrl]),
    dbPoolSize: num(env, 'PEER_DB_POOL_SIZE', defaults.dbPoolSize),
    accounts: num(env, 'PEER_ACCOUNTS', defaults.accounts),
    mailTransport: 'file-sink',
  }
}
