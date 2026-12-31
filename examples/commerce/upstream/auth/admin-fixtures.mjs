// Faithful ports of the file-scope helpers the pinned auth suites call. They sit outside the
// pinned it-blocks, so no upstream assertion changes; they only rebuild the setup those
// assertions were written against, over HTTP and Node builtins instead of Medusa's container.
//
// generateTotpCode and enrollmentCode reproduce integration-tests/helpers/totp.ts and
// packages/modules/auth/src/utils/totp.ts at 099ee0fc. That module is plain RFC 6238: Base32
// secret, HMAC-SHA1, 6 digits, 30-second period, counter as a big-endian 8-byte buffer, then the
// standard dynamic truncation. jwt.decode is the same unverified payload read jsonwebtoken does.
import { createHmac } from "node:crypto"
import { expect } from "expect"

const BASE32_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

function decodeBase32(secret) {
  const normalized = String(secret).replace(/=+$/g, "").replace(/\s+/g, "").toUpperCase()
  let bits = 0
  let value = 0
  const bytes = []
  for (const char of normalized) {
    const index = BASE32_ALPHABET.indexOf(char)
    if (index === -1) throw new Error("Invalid TOTP secret")
    value = (value << 5) | index
    bits += 5
    if (bits >= 8) {
      bytes.push((value >> (bits - 8)) & 255)
      bits -= 8
      value &= (1 << bits) - 1
    }
  }
  return Uint8Array.from(bytes)
}

export function generateTotpCode({ secret, digits = 6, period = 30, timestamp = Date.now() }) {
  const buffer = new ArrayBuffer(8)
  const view = new DataView(buffer)
  const counter = Math.floor(timestamp / 1000 / period)
  view.setUint32(0, Math.floor(counter / 4294967296))
  view.setUint32(4, counter >>> 0)
  const hmac = createHmac("sha1", Buffer.from(decodeBase32(secret)))
    .update(Buffer.from(buffer)).digest()
  const offset = hmac[hmac.length - 1] & 15
  const binary = ((hmac[offset] & 127) << 24) | (hmac[offset + 1] << 16) |
    (hmac[offset + 2] << 8) | hmac[offset + 3]
  return String(binary % 10 ** digits).padStart(digits, "0")
}

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms))
const PERIOD_MS = 30_000
const REQUEST_MARGIN_MS = 5_000

// A TOTP code is accepted once, so enrollment uses the previous time step's code (still inside
// the default window) and leaves the current one for the MFA challenge that follows.
export const enrollmentCode = async (secret) => {
  const remaining = PERIOD_MS - (Date.now() % PERIOD_MS)
  if (remaining < REQUEST_MARGIN_MS) await delay(remaining + 50)
  return generateTotpCode({ secret, timestamp: Date.now() - PERIOD_MS })
}

export const jwt = {
  decode(token) {
    const parts = String(token).split(".")
    if (parts.length < 2) return null
    return JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"))
  },
}

// mfa.spec.ts: enrollment runs on the caller's own admin session and asserts the setup response,
// so a server without the MFA routes fails here with the status it actually answered.
export const makeEnrollTotpFactor = (adminHeaders) => async (api) => {
  const setup = await api.post(
    "/auth/mfa/factors",
    { provider: "totp", label: "Authenticator app" },
    adminHeaders
  )

  expect(setup.status).toEqual(200)
  expect(setup.data).toEqual({
    mfa_factor: expect.objectContaining({
      provider: "totp",
      status: "pending",
    }),
    secret: expect.any(String),
    otpauth_url: expect.stringContaining("otpauth://totp/"),
  })

  const code = await enrollmentCode(setup.data.secret)
  const verified = await api.post(
    `/auth/mfa/factors/${setup.data.mfa_factor.id}/verify`,
    { code },
    adminHeaders
  )

  expect(verified.status).toEqual(200)
  expect(verified.data.mfa_factor.status).toEqual("enabled")

  return {
    secret: setup.data.secret,
    factorId: setup.data.mfa_factor.id,
    headers: { headers: { authorization: `Bearer ${verified.data.token}` } },
  }
}

// mfa-authorization.spec.ts: the same two calls without the status assertions, and the recovery
// codes the first enable hands back instead of a bearer header.
export const makeEnrollAdminFactor = (adminHeaders) => async (api) => {
  const setup = await api.post(
    "/auth/mfa/factors",
    { provider: "totp", label: "Authenticator app" },
    adminHeaders
  )

  const verified = await api.post(
    `/auth/mfa/factors/${setup.data.mfa_factor.id}/verify`,
    { code: await enrollmentCode(setup.data.secret) },
    adminHeaders
  )

  expect(verified.data.mfa_factor.status).toEqual("enabled")

  return {
    secret: setup.data.secret,
    factorId: setup.data.mfa_factor.id,
    recoveryCodes: verified.data.recovery_codes,
  }
}

export const makeLoginWithoutCompletingMfa = ({ EMAIL, PASSWORD }) => async (api) => {
  const login = await api.post("/auth/user/emailpass", {
    email: EMAIL,
    password: PASSWORD,
  })

  expect(login.data.mfa_required).toBe(true)
  expect(jwt.decode(login.data.token).actor_id).toEqual("")

  return {
    challenge: login.data.mfa_challenge,
    headers: { headers: { authorization: `Bearer ${login.data.token}` } },
  }
}

// Upstream asserts mfa_required is undefined here, so this only holds before a factor is enabled.
export const makeLoginBeforeMfa = ({ EMAIL, PASSWORD }) => async (api) => {
  const login = await api.post("/auth/user/emailpass", {
    email: EMAIL,
    password: PASSWORD,
  })

  expect(login.data.mfa_required).toBeUndefined()

  return { headers: { authorization: `Bearer ${login.data.token}` } }
}

export const makeCompleteMfa = (loginWithoutCompletingMfa) => async (api, secret) => {
  const pending = await loginWithoutCompletingMfa(api)

  const completed = await api.post(
    `/auth/mfa/challenges/${pending.challenge.id}/verify`,
    { method: "totp", code: generateTotpCode({ secret }) },
    pending.headers
  )

  return { headers: { headers: { authorization: `Bearer ${completed.data.token}` } } }
}

// A pinned body that reached for the in-process container fails here with the gap named, rather
// than with "Cannot read properties of undefined", if its skip is ever dropped from blocked.mjs.
export const unavailable = (name) => new Proxy(function () {}, {
  get() { throw new Error("paired harness has no in-process " + name) },
  apply() { throw new Error("paired harness has no in-process " + name) },
})

// Upstream helpers/create-admin-user.ts builds adminHeaders as a bearer for the user row it
// seeds through the container. The paired harness has only a secret API key in its fixture
// (extensions/borm/commerce/medusa/src/scripts/seed.js), so the same identity is created here
// through the routes: invite, register, accept, sign in. Returns the lane's own headers unchanged
// when a leg is missing, so the pinned bodies report the real status instead of a setup error.
export const ADMIN = {email: "admin@medusa.js", password: "somepassword"}

const settled = (request) => request.then((response) => response).catch((error) => error.response)

export async function seedAdmin(store, email = ADMIN.email) {
  const {api, adminHeaders} = store
  const password = email === ADMIN.email ? ADMIN.password : "somepassword"
  const invite = await settled(api.post("/admin/invites", {email}, adminHeaders))
  if (!invite || invite.status > 299) return adminHeaders
  const signup = await settled(api.post("/auth/user/emailpass/register", {email, password}))
  const token = invite.data?.invite?.token
  if (!token || !signup?.data?.token) return adminHeaders
  const accepted = await settled(api.post("/admin/invites/accept?token=" + token,
    {email, first_name: "Parity", last_name: "Admin"},
    {headers: {authorization: "Bearer " + signup.data.token}}))
  if (!accepted || accepted.status > 299) return adminHeaders
  const login = await settled(api.post("/auth/user/emailpass", {email, password}))
  if (!login || login.status > 299) return adminHeaders
  return {headers: {authorization: "Bearer " + login.data.token}}
}
