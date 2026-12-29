import { readFile } from 'node:fs/promises'
import { loadConfig } from './config.mjs'
import { createPeer } from './auth.mjs'
import { mailbox, latestOtp, resetMailbox } from './scripts/mail-sink.mjs'

const config = loadConfig()
const verbose = process.argv.includes('--verbose')
const base = config.baseUrl
const api = `${base}${config.authPath}`

class Jar {
  constructor() { this.cookies = new Map() }
  header() {
    return [...this.cookies].map(([name, value]) => `${name}=${value}`).join('; ')
  }
  absorb(response) {
    for (const line of response.headers.getSetCookie?.() ?? []) {
      const [pair] = line.split(';')
      const index = pair.indexOf('=')
      if (index === -1) continue
      const name = pair.slice(0, index).trim()
      const value = pair.slice(index + 1).trim()
      if (value === '' || /max-age=0/i.test(line)) this.cookies.delete(name)
      else this.cookies.set(name, value)
    }
  }
}

async function call(path, { method = 'GET', jar, body, origin = base, headers = {} } = {}) {
  const response = await fetch(`${base}${path}`, {
    method,
    headers: {
      ...(body ? { 'content-type': 'application/json' } : {}),
      origin,
      ...(jar?.header() ? { cookie: jar.header() } : {}),
      ...headers,
    },
    body: body ? JSON.stringify(body) : undefined,
    redirect: 'manual',
  })
  jar?.absorb(response)
  const text = await response.text()
  let json = null
  try { json = JSON.parse(text) } catch {}
  return { status: response.status, headers: response.headers, json, text }
}

const results = []
function record(name, state, detail) {
  results.push({ name, state, detail })
  const marker = { pass: 'ok  ', fail: 'FAIL', note: 'note' }[state]
  console.log(`${marker}  ${name}${detail ? ` — ${detail}` : ''}`)
}
function expect(name, condition, detail) {
  record(name, condition ? 'pass' : 'fail', condition ? (verbose ? detail : undefined) : detail)
  return Boolean(condition)
}

const known = 'peer-000001@bench.invalid'
const unknown = 'nobody-here@bench.invalid'
const suspended = 'peer-000500@bench.invalid'
const alt = 'peer-000002@bench.invalid'

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

async function sendCode(email) {
  return call(`${config.authPath}/email-otp/send-verification-otp`, {
    method: 'POST',
    body: { email, type: 'sign-in' },
  })
}

async function requestCode(email) {
  const before = (await mailbox(config, email)).length
  let response = await sendCode(email)
  if (response.status === 429) {
    await wait((config.rateWindowSeconds + 1) * 1000)
    response = await sendCode(email)
  }
  const after = await mailbox(config, email)
  return { response, delivered: after.length - before, messages: after, latest: after.at(-1) ?? null }
}

const peer = createPeer(config)
const db = peer.db

async function rows(table) {
  return db.selectFrom(table).selectAll().execute()
}

try {
  await resetMailbox(config)

  const live = await call('/config')
  const declared = {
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
  }
  const drift = Object.entries(declared).filter(([key, value]) => live.json?.[key] !== value)
    .map(([key, value]) => `${key}: peer ${live.json?.[key]} vs local ${value}`)
  expect('peer answers with the pinned configuration', live.status === 200 && drift.length === 0,
    drift.join(', ') || `sink ${live.json?.mailTransport}, session cache ${live.json?.sessionCache}`)

  const bare = await call('/')
  expect('bare json route', bare.status === 200 && bare.json?.ok === true,
    `status ${bare.status}, content-type ${bare.headers.get('content-type')}`)

  const anonSession = await call('/session')
  const anonAccount = await call('/account')
  expect('anonymous guarded reads denied', anonSession.status === 401 && anonAccount.status === 401,
    `/session ${anonSession.status}, /account ${anonAccount.status}`)

  const send = await requestCode(known)
  expect('code request delivers locally',
    send.response.status < 300 && send.delivered === 1 && send.latest?.otp?.length === config.otpLength,
    `status ${send.response.status}, delivered ${send.delivered}, digits ${send.latest?.otp?.length}`)

  const challenge = (await rows('verification')).at(-1)
  expect('stored otp is not plaintext',
    Boolean(challenge) && challenge.value !== send.latest.otp && !challenge.value.includes(send.latest.otp),
    `stored ${String(challenge?.value).slice(0, 24)}...`)

  const ghost = await requestCode(unknown)
  expect('unknown address request is indistinguishable',
    ghost.response.status === send.response.status && ghost.text === send.text,
    `${ghost.response.status} ${ghost.text} vs ${send.response.status} ${send.text}`)
  expect('unknown address delivers no mail', ghost.delivered === 0, `delivered ${ghost.delivered}`)

  const jar = new Jar()
  const signIn = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', jar, body: { email: known, otp: send.latest.otp },
  })
  const cookieLine = (signIn.headers.getSetCookie?.() ?? []).find((line) => line.startsWith('peer.session_token=')) ?? ''
  const flags = {
    httpOnly: /httponly/i.test(cookieLine),
    sameSite: (cookieLine.match(/samesite=([^;]+)/i)?.[1] ?? 'absent').toLowerCase(),
    secure: /secure/i.test(cookieLine),
    maxAge: cookieLine.match(/max-age=(\d+)/i)?.[1] ?? 'absent',
  }
  const signedIn = signIn.status === 200 && Boolean(signIn.json?.token) && jar.cookies.size > 0
  expect('sign-in issues session cookie', signedIn,
    `status ${signIn.status}, cookie ${jar.cookies.size}, token in body ${Boolean(signIn.json?.token)}`)
  record('cookie attributes', 'note',
    `HttpOnly=${flags.httpOnly} SameSite=${flags.sameSite} Secure=${flags.secure} Max-Age=${flags.maxAge}`)
  expect('cookie matches configured expiry', flags.maxAge === String(config.sessionTtlSeconds),
    `Max-Age ${flags.maxAge}, configured ${config.sessionTtlSeconds}`)
  const storedSession = (await rows('session')).find((row) => row.token === signIn.json?.token)
  record('stored session handle', 'note',
    storedSession ? 'database row keeps the presented handle verbatim' : 'database keeps a digest of the handle')
  const cookieValue = cookieLine.split(';')[0].split('=').slice(1).join('=')
  const signature = decodeURIComponent(cookieValue.split('.')[1] ?? '')
  expect('cookie signature stays out of bodies', Boolean(signature) && !signIn.text.includes(signature),
    'the body carries the handle without its signature')

  const replay = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', body: { email: known, otp: send.latest.otp },
  })
  expect('consumed code rejected on replay', replay.status >= 400, `status ${replay.status} ${replay.text}`)

  const wrong = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', body: { email: alt, otp: '000000' },
  })
  expect('wrong code rejected', wrong.status >= 400, `status ${wrong.status}`)

  const first = await requestCode(alt)
  const second = await requestCode(alt)
  expect('resend changes the code', first.latest.otp !== second.latest.otp,
    `${first.latest.otp} then ${second.latest.otp}`)
  const stale = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', body: { email: alt, otp: first.latest.otp },
  })
  expect('superseded code rejected', stale.status >= 400, `status ${stale.status}`)
  const fresh = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', jar: new Jar(), body: { email: alt, otp: second.latest.otp },
  })
  expect('latest code signs in', fresh.status === 200, `status ${fresh.status}`)

  const sessionRead = await call('/session', { jar })
  const subjectOnly = sessionRead.status === 200
    && sessionRead.json?.subject === signIn.json.user.id
    && !sessionRead.text.includes(known)
  expect('guarded subject read', subjectOnly,
    `status ${sessionRead.status}, address in body ${sessionRead.text.includes(known)}`)
  expect('guarded read is uncached', (sessionRead.headers.get('cache-control') ?? '').includes('no-store'),
    `cache-control ${sessionRead.headers.get('cache-control')}`)
  const accountRead = await call('/account', { jar })
  expect('protected application read', accountRead.status === 200 && accountRead.json?.id === signIn.json.user.id,
    `status ${accountRead.status}`)
  const apiSession = await call(`${config.authPath}/get-session`, { jar })
  record('peer session endpoint payload', 'note',
    apiSession.text.includes(known) ? 'returns the full user record including the address' : 'minimal subject only')

  const suspendedJar = new Jar()
  const suspendedSend = await requestCode(suspended)
  const suspendedIn = await call(`${config.authPath}/sign-in/email-otp`, {
    method: 'POST', jar: suspendedJar, body: { email: suspended, otp: suspendedSend.latest.otp },
  })
  const suspendedPolicy = await call('/account', { jar: suspendedJar })
  const suspendedSubject = await call('/session', { jar: suspendedJar })
  expect('suspended account authenticates but is denied',
    suspendedIn.status === 200 && suspendedPolicy.status === 403 && suspendedSubject.status === 200,
    `sign-in ${suspendedIn.status}, /account ${suspendedPolicy.status}, /session ${suspendedSubject.status}`)

  const signedOut = await call(`${config.authPath}/sign-out`, { method: 'POST', jar })
  const afterOut = await call('/session', { jar })
  const afterOutApi = await call(`${config.authPath}/get-session`, { jar })
  const gone = await rows('session')
  expect('sign-out revokes the session',
    signedOut.status === 200 && afterOut.status === 401 && !gone.some((row) => row.token === signIn.json.token),
    `sign-out ${signedOut.status}, guarded read ${afterOut.status}, rows ${gone.length}`)
  record('anonymous session endpoint', 'note',
    `peer get-session answers ${afterOutApi.status} with ${afterOutApi.text.slice(0, 12)}`)

  const crossOrigin = await call(`${config.authPath}/email-otp/send-verification-otp`, {
    method: 'POST', origin: 'https://evil.example', body: { email: alt, type: 'sign-in' },
  })
  expect('cross-origin request denied', crossOrigin.status === 403 && crossOrigin.json?.code === 'INVALID_ORIGIN',
    `status ${crossOrigin.status} ${crossOrigin.text.slice(0, 60)}`)
  const crossGuarded = await call('/account', { jar: new Jar(), origin: 'https://evil.example' })
  expect('cross-origin guarded read still needs a session', crossGuarded.status === 401,
    `status ${crossGuarded.status}`)

  const lockfile = await readFile(new URL('package-lock.json', import.meta.url), 'utf8')
  const transports = ['nodemailer', 'smtp', 'sendgrid', 'mailgun', 'postmark', 'resend', 'SES', 'mailgun']
    .filter((needle) => lockfile.toLowerCase().includes(needle.toLowerCase()))
  expect('no external mail transport pinned', transports.length === 0, `found ${transports.join(', ') || 'none'}`)
  const delivered = (await Promise.all([known, unknown, alt, suspended].map((email) => mailbox(config, email))))
    .flat()
  const shaped = delivered.every((entry) => entry.to && entry.otp && entry.type && entry.at)
  expect('every delivery landed in the local sink', delivered.length === 4 && shaped,
    `${delivered.length} records (4 expected: known, two resends, suspended) in ${config.outbox}`)

  const burst = []
  for (let index = 0; index < config.otpRateMax + 12; index += 1) {
    burst.push((await call(`${config.authPath}/email-otp/send-verification-otp`, {
      method: 'POST', body: { email: `burst-${index}@bench.invalid`, type: 'sign-in' },
    })).status)
  }
  const throttledAt = burst.findIndex((status) => status === 429)
  expect('request throttling engages', throttledAt !== -1,
    `first 429 after ${throttledAt} requests, limit ${config.otpRateMax} per ${config.rateWindowSeconds}s`)
  const afterBurst = await call(`${config.authPath}/email-otp/send-verification-otp`, {
    method: 'POST', body: { email: known, type: 'sign-in' },
  })
  record('throttle scope', 'note',
    afterBurst.status === 429
      ? 'the limiter is shared across addresses, so load runs must stay under it'
      : 'the limiter is not shared across addresses')

  const failures = results.filter((entry) => entry.state === 'fail')
  console.log(`\n${results.filter((e) => e.state === 'pass').length} passed, ${failures.length} failed, ${results.filter((e) => e.state === 'note').length} recorded`)
  if (failures.length) process.exitCode = 1
} finally {
  await peer.close()
}
