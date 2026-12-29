import { loadConfig } from '../config.mjs'
import { createDatabase } from '../auth.mjs'

const config = loadConfig()
const flag = (name, fallback) => {
  const hit = process.argv.find((arg) => arg.startsWith(`--${name}=`))
  return hit ? Number(hit.slice(name.length + 3)) : fallback
}
const accounts = flag('accounts', config.accounts)
const chunkSize = flag('chunk', 500)

const email = (index) => `peer-${String(index).padStart(6, '0')}@bench.invalid`
const row = (index) => ({
  id: `acc_${String(index).padStart(6, '0')}`,
  name: `Peer Account ${index}`,
  email: email(index),
  emailVerified: true,
  createdAt: new Date('2026-01-01T00:00:00Z'),
  updatedAt: new Date('2026-01-01T00:00:00Z'),
  status: index % 500 === 0 ? 'suspended' : 'active',
})

if (!Number.isInteger(accounts) || accounts < 1) throw new Error('--accounts must be a positive integer')

const { db, pool } = createDatabase(config)
const seeded = await db.transaction().execute(async (trx) => {
  for (let start = 0; start < accounts; start += chunkSize) {
    const values = Array.from({ length: Math.min(chunkSize, accounts - start) }, (_, i) => row(start + i + 1))
    await trx
      .insertInto('app_user')
      .values(values)
      .onConflict((oc) => oc.column('id').doNothing())
      .execute()
  }
  const live = await trx.selectFrom('app_user').select(({ fn }) => fn.countAll().as('n')).executeTakeFirst()
  return Number(live.n)
})

console.log(`accounts: ${seeded} rows in ${config.userTable} (requested ${accounts})`)
if (seeded < accounts) {
  console.error(`expected at least ${accounts} rows, found ${seeded}`)
  await pool.end()
  process.exit(1)
}
await pool.end()
