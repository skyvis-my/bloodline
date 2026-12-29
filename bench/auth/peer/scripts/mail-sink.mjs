import { createHash } from 'node:crypto'
import { mkdir, readFile, writeFile, appendFile, rm } from 'node:fs/promises'
import { join } from 'node:path'

const key = (email) => createHash('sha256').update(String(email).toLowerCase()).digest('hex').slice(0, 24)
const file = (config, email) => join(config.outbox, `${key(email)}.jsonl`)

async function ensureDir(config) {
  await mkdir(config.outbox, { recursive: true, mode: 0o700 })
}

export async function deliver(config, { email, otp, type }) {
  await ensureDir(config)
  const record = { at: new Date().toISOString(), to: email.toLowerCase(), type, otp }
  const path = file(config, email)
  await appendFile(path, `${JSON.stringify(record)}\n`, { mode: 0o600 })
  return record
}

export async function mailbox(config, email) {
  try {
    const body = await readFile(file(config, email), 'utf8')
    return body.split('\n').filter(Boolean).map((line) => JSON.parse(line))
  } catch (error) {
    if (error.code === 'ENOENT') return []
    throw error
  }
}

export async function latestOtp(config, email) {
  const messages = await mailbox(config, email)
  return messages.at(-1) ?? null
}

export async function resetMailbox(config) {
  await rm(config.outbox, { recursive: true, force: true })
  await ensureDir(config)
}
