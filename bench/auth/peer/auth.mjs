import { Pool } from 'pg'
import { Kysely, PostgresDialect } from 'kysely'
import { betterAuth } from 'better-auth'
import { emailOTP } from 'better-auth/plugins'
import { deliver } from './scripts/mail-sink.mjs'

export function createDatabase(config) {
  const pool = new Pool({
    connectionString: config.databaseUrl,
    max: config.dbPoolSize,
    application_name: 'bench_auth_peer',
  })
  return { pool, db: new Kysely({ dialect: new PostgresDialect({ pool }) }) }
}

export function createAuthOptions(config, { db, onDelivery }) {
  return {
    appName: 'Bloodline bench peer',
    baseURL: config.baseUrl,
    secret: config.secret,
    database: { type: 'postgres', db, transaction: true },
    telemetry: { enabled: false },
    trustedOrigins: config.trustedOrigins,
    advanced: { cookiePrefix: 'peer', ipHandling: 'hash' },
    user: { modelName: config.userTable },
    session: {
      expiresIn: config.sessionTtlSeconds,
      storeSessionInDatabase: true,
      cookieCache: { enabled: false },
    },
    rateLimit: {
      enabled: config.rateLimitEnabled,
      window: config.rateWindowSeconds,
      max: config.rateMax,
    },
    plugins: [
      emailOTP({
        disableSignUp: true,
        overrideDefaultEmailVerification: true,
        otpLength: config.otpLength,
        expiresIn: config.otpTtlSeconds,
        allowedAttempts: config.otpAllowedAttempts,
        storeOTP: 'hashed',
        resendStrategy: 'rotate',
        rateLimit: { window: config.rateWindowSeconds, max: config.otpRateMax },
        async sendVerificationOTP({ email, otp, type }) {
          const record = await deliver(config, { email, otp, type })
          await onDelivery?.(record)
        },
      }),
    ],
  }
}

export function createPeer(config, { onDelivery } = {}) {
  const { pool, db } = createDatabase(config)
  const auth = betterAuth(createAuthOptions(config, { db, onDelivery }))
  return {
    config,
    auth,
    db,
    pool,
    async close() {
      await pool.end()
    },
  }
}
