// Prove that each pinned slice's cases({...}) seam supplies every identifier its bodies read.
//
//   node examples/commerce/upstream/native/inventory-admin/shadow-check.mjs [slice ...]
//
// source-check.mjs proves <slice>-cases.mjs is byte-identical to the pin and that a runner
// exists; it never runs the bodies. The runners need examples/commerce/upstream/node_modules,
// which is not installed here, so nothing permanent connects the pinned text to its seam. This
// tool closes that gap with node builtins only: it copies each slice into a fresh os.tmpdir()
// directory, swaps only the "expect" import specifier for a permissive stub, and registers the
// bodies with node:test while handing a self-returning Proxy to every name in that slice's
// cases({...}) parameter list. The pinned text is then executed as-is.
//
// A body that reads a name the seam never supplied throws ReferenceError: <name> is not defined.
// That is UNBOUND: a genuine missing fixture seam, reported loudly. Every other failure that the
// stub shape explains is STUB-LIMITED, classified by error kind plus the throwing expression so
// the tool does not cry wolf on the assertions it never meant to check:
//   - TypeError reading 'response' off undefined. The pinned reject paths capture through
//     .catch((e) => e), but a proxied request resolves instead of rejecting, so the capture never
//     runs and the following error.response read has nothing behind it.
//   - RangeError: Invalid time value. new Date(<proxy>) cannot be a real timestamp, so the
//     upstream date-operator bodies coerce to an invalid date before they assert.
// A failure in neither class is OTHER and is printed with its stack.
//
// Exit status is non-zero on UNBOUND, on a slice that fails to load or register, or on OTHER.
// It stays zero when every failure is an expected stub limitation.
//
// Limits: a name is only observed on an executed path, so a body that fails early says nothing
// about its later statements, and a seam name that no body reads is not proven necessary.
// Slices that export bind() (reservation, reservation-query) are given bind(async () => deep);
// without it their own shim throws "fixtures are not bound" and every body fails for the wrong
// reason.
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { basename, join } from "node:path"
import { run } from "node:test"

const dir = new URL(".", import.meta.url).pathname
const argv = process.argv.slice(2)
const keep = argv.includes("--keep")
const only = argv.filter((a) => !a.startsWith("-"))

// One <slice>-cases.mjs per pinned slice, the same folder convention source-check.mjs reads.
const slices = readdirSync(dir)
  .filter((f) => f.endsWith("-cases.mjs"))
  .map((f) => f.slice(0, -"-cases.mjs".length))
  .filter((s) => only.length === 0 || only.includes(s))
  .sort()

const EXPECT_STUB = `const stub = new Proxy(function expectStub() {}, {
  get(target, key) {
    if (key === "then" || key === "catch" || key === "finally") return undefined
    if (key === Symbol.toPrimitive) return () => "expect-stub"
    return stub
  },
  apply() { return stub },
  construct() { return stub },
})

export const expect = stub
export default stub
`

// One Proxy does double duty: callable (a request seam), awaitable (a call returns a real
// promise), array-like and iterable (a collection seam), and coercible to a string or a number
// (a value seam such as an id or a quantity). Property reads are deliberately not thenable, so
// awaiting a property value resolves to the same Proxy instead of adopting itself forever.
const FIXTURES = `const LABEL = "shadow-stub"

function make() {
  const target = function shadowStub() {}
  let proxy
  proxy = new Proxy(target, {
    get(current, key) {
      if (key === "then" || key === "catch" || key === "finally") return undefined
      if (key === Symbol.toPrimitive) return (hint) => (hint === "number" ? 1 : LABEL)
      if (key === Symbol.iterator) return function* () { yield proxy }
      if (key === Symbol.toStringTag) return "ShadowStub"
      if (key === Symbol.for("nodejs.util.inspect.custom")) return () => "ShadowStub"
      if (key === "length") return 1
      if (key === "toString" || key === "valueOf") return () => LABEL
      return proxy
    },
    apply() { return Promise.resolve(proxy) },
    construct() { return proxy },
    has() { return true },
    set() { return true },
    deleteProperty() { return true },
    ownKeys(current) {
      // Reflect's keys have to stay in the list: the callable target owns a non-configurable
      // "prototype", and omitting it is a trap invariant violation rather than a stub shape.
      return ["0", ...Reflect.ownKeys(current).filter((key) => key !== "0")]
    },
    getOwnPropertyDescriptor(current, key) {
      if (key === "0") return { value: proxy, enumerable: true, configurable: true, writable: true }
      return Reflect.getOwnPropertyDescriptor(current, key)
    },
  })
  return proxy
}

export const deep = make()

export function seam(names) {
  const params = {}
  for (const name of names) params[name] = deep
  return params
}
`

const lineCache = new Map()
function lineAt(file, at) {
  if (!lineCache.has(file)) {
    try {
      lineCache.set(file, readFileSync(file, "utf8").split("\n"))
    } catch {
      lineCache.set(file, [])
    }
  }
  return (lineCache.get(file)[at - 1] || "").trim()
}

// The innermost frame inside the copied slice is the throwing expression of the pinned body. The
// shim frames a bind() slice adds sit below it, so the first match is the body, not the shim.
function throwingFrame(error, casesFile) {
  const stack = String(error?.cause?.stack || error?.stack || "")
  for (const row of stack.split("\n")) {
    const m = /((?:file:\/\/)?[^\s()]+\.mjs):(\d+):(\d+)/.exec(row)
    if (!m) continue
    const file = m[1].replace(/^file:\/\//, "")
    if (basename(file) !== basename(casesFile)) continue
    return { file, line: Number(m[2]), column: Number(m[3]), text: lineAt(file, Number(m[2])) }
  }
  return null
}

const PROPERTY = /reading '([^']+)'|property '([^']+)'/
const TIME = /invalid time value|invalid date|time value/

function classify(error, casesFile, rejects) {
  const cause = error?.cause ?? error
  const kind = cause?.name || "Error"
  const message = cause?.message || String(cause)
  const frame = throwingFrame(error, casesFile)
  // Nothing below the import line shifts, so the frame is quoted by file name plus pinned line.
  const where = frame ? basename(frame.file) + ":" + frame.line + ":" + frame.column : "unknown frame"
  const text = frame?.text || ""
  const detail = { kind, message, where, frame, stack: cause?.stack || String(error?.stack || "") }
  const read = PROPERTY.exec(message)
  const property = read && (read[1] || read[2])

  if (kind === "ReferenceError") {
    const m = /(\S+) is not defined/.exec(message)
    return m
      ? { status: "UNBOUND", missing: m[1], reason: "cases() supplies no " + m[1], ...detail }
      : { status: "OTHER", reason: "ReferenceError without a missing name", ...detail }
  }
  if (kind === "TimeoutError" || error?.failureType === "testTimeoutFailure") {
    return { status: "OTHER", reason: "body never settled", ...detail }
  }
  // A resolved request leaves the .catch capture undefined, so the assertion that follows reads
  // a response field off nothing. Keyed on the error kind plus the response property in the
  // throwing expression, never on a case title.
  if (rejects && kind === "TypeError" && /of (undefined|null)/.test(message) &&
      (property === "response" || /\.response\b|[{,]\s*response\s*[,}]/.test(text))) {
    return { status: "STUB-LIMITED", reason: "resolved request never rejects, so the .catch capture is empty", ...detail }
  }
  if (kind === "RangeError" && TIME.test(message)) {
    return { status: "STUB-LIMITED", reason: "new Date(<proxy>) coerces to an invalid time value", ...detail }
  }
  return { status: "OTHER", reason: "unclassified failure", ...detail }
}

function paramsOf(text, slice) {
  const header = /^export function cases\(\s*\{([\s\S]*?)\}\s*\)\s*\{/m.exec(text)
  if (!header) throw new Error(slice + ": no export function cases({...}) header")
  const names = header[1].split(",").map((p) => p.trim()).filter(Boolean)
  if (!names.length) throw new Error(slice + ": cases() declares no parameters")
  // Rest or defaulted bindings would need a different seam shape, and silently feeding them as a
  // key would make the run claim coverage it does not have.
  for (const name of names) {
    if (!/^[A-Za-z_$][\w$]*$/.test(name)) {
      throw new Error(slice + ": unsupported cases() parameter " + JSON.stringify(name))
    }
  }
  return names
}

async function shadow(slice, scratch) {
  const text = readFileSync(dir + slice + "-cases.mjs", "utf8")
  const names = paramsOf(text, slice)
  const binds = /^export function bind\b/m.test(text)

  // Only the import specifier changes. The pinned region from the first body to end of file has
  // to stay byte-identical, or the run is not testing the pin.
  const stubbed = text.replace(/from\s*["']expect["']/g, 'from "./expect-stub.mjs"')
  const start = text.search(/^ +it\("/m)
  if (start < 0) throw new Error(slice + ': no indented it(" body found')
  if (stubbed.slice(stubbed.search(/^ +it\("/m)) !== text.slice(start)) {
    throw new Error(slice + ": the scratch copy altered pinned body text")
  }

  const casesFile = join(scratch, slice + "-cases.mjs")
  const driverFile = join(scratch, slice + ".shadow.mjs")
  writeFileSync(casesFile, stubbed)
  writeFileSync(driverFile, [
    'import { describe } from "node:test"',
    'import { deep, seam } from "./fixtures.mjs"',
    'const pinned = await import("./' + slice + '-cases.mjs")',
    'describe("shadow ' + slice + '", () => {',
    binds ? "  pinned.bind(async () => deep)" : "  // this slice has no bind() seam",
    "  pinned.cases(seam(" + JSON.stringify(names) + "))",
    "})",
    "",
  ].join("\n"))

  const rows = []
  let load = null
  for await (const event of run({ files: [driverFile], concurrency: 1, timeout: 20000 })) {
    const data = event.data
    if (data.nesting === 0) {
      // Anything that fails here without being a parent of failed subtests is the file or the
      // suite itself: the import or the cases() registration never produced bodies.
      if (event.type === "test:fail" && data.details?.error?.failureType !== "subtestsFailed") {
        load = data.details.error
      }
      continue
    }
    if (event.type === "test:pass") {
      rows.push({ title: data.name, status: "pass" })
      continue
    }
    if (event.type === "test:fail") {
      rows.push({ title: data.name, ...classify(data.details?.error, casesFile, /\.catch\(/.test(text)) })
    }
  }
  return { slice, names, rows, load }
}

const scratch = mkdtempSync(join(tmpdir(), "bloodline-shadow-"))
writeFileSync(join(scratch, "expect-stub.mjs"), EXPECT_STUB)
writeFileSync(join(scratch, "fixtures.mjs"), FIXTURES)

const results = []
for (const slice of slices) {
  try {
    results.push(await shadow(slice, scratch))
  } catch (error) {
    results.push({ slice, names: [], rows: [], load: null, broken: error.message })
    process.exitCode = 1
  }
}

const width = Math.max(5, ...results.map((r) => r.slice.length))
const pad = (value, size) => String(value).padStart(size)
const totals = { bodies: 0, pass: 0, stub: 0, unbound: 0, other: 0 }

console.log("slice".padEnd(width) + " bodies  pass  stub-limited  UNBOUND")
for (const result of results) {
  const count = (status) => result.rows.filter((row) => row.status === status).length
  const passed = count("pass")
  const unbound = count("UNBOUND")
  console.log(pad(result.slice, width) + pad(result.rows.length, 7) + pad(passed, 5) +
    pad(count("STUB-LIMITED"), 14) + pad(unbound, 8))
  totals.bodies += result.rows.length
  totals.pass += passed
  totals.stub += count("STUB-LIMITED")
  totals.unbound += unbound
  totals.other += count("OTHER")

  if (result.broken) {
    console.log("  LOAD-FAIL " + result.slice + ": " + result.broken)
    process.exitCode = 1
  }
  if (!result.rows.length) {
    console.log("  LOAD-FAIL " + result.slice + ": no body registered" +
      (result.load ? " (" + (result.load.cause?.message || result.load.message || "") + ")" : ""))
    process.exitCode = 1
  }
  for (const row of result.rows) {
    if (row.status === "pass") continue
    const head = "  " + (row.status === "UNBOUND" ? "UNBOUND" : row.status.toLowerCase()) +
      " " + result.slice + ' "' + row.title + '"'
    const thrown = row.frame ? row.frame.text : ""
    if (row.status === "UNBOUND") {
      console.log(head + ": the seam does not supply " + row.missing)
      console.log("      " + thrown + "   at " + row.where)
      console.log("      " + row.message + " -- add the name to cases() in the slice and to " +
        result.slice + ".test.mjs")
      process.exitCode = 1
    } else if (row.status === "STUB-LIMITED") {
      console.log(head + ": " + row.reason)
      console.log("      " + thrown + "   at " + row.where)
      console.log("      " + row.kind + ": " + row.message)
    } else {
      console.log(head + ": unclassified failure, triage the classifier or the seam")
      if (thrown) console.log("      " + thrown + "   at " + row.where)
      console.log("      " + String(row.stack).split("\n").slice(0, 3).join("\n      "))
      process.exitCode = 1
    }
  }
}

console.log("shadow-ran " + totals.bodies + " pinned bodies from " + results.length + " slice(s)" +
  (only.length ? " " + only.join(",") : "") + " in " + scratch + ": " + totals.pass + " pass, " +
  totals.stub + " stub-limited, " + totals.unbound + " UNBOUND, " + totals.other + " other")

if (keep) console.log("kept scratch: " + scratch)
else rmSync(scratch, { recursive: true, force: true })
