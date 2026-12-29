import { readFile, readdir } from 'node:fs/promises'
import { join } from 'node:path'
import { loadConfig } from '../config.mjs'

const distRoot = new URL('../node_modules/better-auth/dist/', import.meta.url).pathname
const config = loadConfig()
const origin = config.baseUrl

async function sources(dir) {
  const found = []
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name)
    if (entry.isDirectory()) found.push(...await sources(path))
    else if (entry.name.endsWith('.mjs')) found.push(path)
  }
  return found
}

const paths = new Set()
for (const file of await sources(distRoot)) {
  const body = await readFile(file, 'utf8')
  for (const match of body.matchAll(/createAuthEndpoint\(\s*"(\/[a-z0-9/$_-]+)"/gi)) paths.add(match[1])
}

const mounted = []
const missing = []
const throttled = []
for (const path of [...paths].sort()) {
  const url = `${origin}${config.authPath}${path}`
  const probe = async (method) => {
    try {
      const response = await fetch(url, {
        method,
        headers: { origin, 'content-type': 'application/json' },
        body: method === 'GET' ? undefined : '{}',
      })
      return response.status
    } catch {
      return 0
    }
  }
  let statuses = [await probe('GET'), await probe('POST')]
  if (statuses.every((status) => status === 429 || status === 0)) {
    await new Promise((resolve) => setTimeout(resolve, 1100))
    statuses = [await probe('GET'), await probe('POST')]
  }
  if (statuses.every((status) => status === 429)) throttled.push(path)
  else if (statuses.some((status) => status !== 404 && status !== 0)) mounted.push([path, statuses.join('/')])
  else missing.push(path)
}

console.log(`candidates from the installed package: ${paths.size}`)
console.log(`mounted under ${config.authPath}: ${mounted.length}`)
for (const [path, statuses] of mounted) console.log(`  ${path} (${statuses})`)
console.log(`not mounted (other plugins or disabled providers): ${missing.length}`)
if (throttled.length) {
  console.log(`inconclusive under the limiter: ${throttled.length} (${throttled.slice(0, 6).join(', ')})`)
  console.log('restart the peer with PEER_RATE_LIMIT=disabled for a clean inventory')
}
