import { sql } from 'kysely'
import { getAuthTables } from 'better-auth/db'
import { loadConfig } from '../config.mjs'
import { createAuthOptions, createDatabase } from '../auth.mjs'

const config = loadConfig()
const { db, pool } = createDatabase(config)
const tables = getAuthTables(createAuthOptions(config, { db }))
const accepted = {
  string: ['text', 'character varying', 'uuid'],
  boolean: ['boolean'],
  number: ['integer', 'bigint', 'smallint'],
  date: ['timestamp with time zone', 'date', 'bigint'],
}

const columns = await sql`
  select table_name, column_name, data_type, is_nullable
  from information_schema.columns
  where table_schema = current_schema()
  order by table_name, ordinal_position
`.execute(db)

const foreignKeys = await sql`
  select src.relname as table_name, con.conname as name, ref.relname as referenced
  from pg_catalog.pg_constraint con
  join pg_catalog.pg_class src on src.oid = con.conrelid
  join pg_catalog.pg_class ref on ref.oid = con.confrelid
  where con.contype = 'f' and src.relnamespace = current_schema()::regnamespace
`.execute(db)

const byTable = new Map()
for (const row of columns.rows) {
  if (!byTable.has(row.table_name)) byTable.set(row.table_name, [])
  byTable.get(row.table_name).push(row)
}

const problems = []
for (const [model, table] of Object.entries(tables)) {
  const present = byTable.get(table.modelName)
  if (!present) {
    problems.push(`${table.modelName}: table missing (model "${model}")`)
    continue
  }
  const mapped = new Set(['id'])
  for (const [field, spec] of Object.entries(table.fields)) {
    const name = spec.fieldName || field
    mapped.add(name)
    const column = present.find((entry) => entry.column_name === name)
    if (!column) {
      problems.push(`${table.modelName}.${name}: column missing`)
      continue
    }
    const wanted = accepted[spec.type]
    if (wanted && !wanted.includes(column.data_type)) {
      problems.push(`${table.modelName}.${name}: type ${column.data_type}, Better Auth expects ${wanted.join('/')}`)
    }
    if (spec.required !== false && column.is_nullable === 'YES') {
      problems.push(`${table.modelName}.${name}: nullable while the schema declares it required`)
    }
  }
  const extra = present.filter((entry) => !mapped.has(entry.column_name)).map((entry) => entry.column_name)
  if (table.modelName === config.userTable && extra.length) {
    console.log(`${config.userTable}: app-owned columns Better Auth ignores: ${extra.join(', ')}`)
  }
}

const authTables = Object.values(tables).map((table) => table.modelName)
const refs = foreignKeys.rows
  .filter((row) => authTables.includes(row.table_name))
  .map((row) => `${row.table_name}->${row.referenced}`)
console.log(`foreign keys: ${refs.join(', ') || '(none)'}`)
const sessionRefs = foreignKeys.rows.filter((row) => row.table_name === 'session').map((row) => row.referenced)
if (!sessionRefs.includes(config.userTable)) {
  problems.push(`session has no foreign key to ${config.userTable}`)
}

await pool.end()

if (problems.length) {
  console.error('schema drift against the pinned Better Auth schema:')
  for (const problem of problems) console.error(`  - ${problem}`)
  process.exit(1)
}
console.log(`schema: ok for ${Object.keys(tables).length} models (${Object.values(tables).map((t) => t.modelName).join(', ')})`)
