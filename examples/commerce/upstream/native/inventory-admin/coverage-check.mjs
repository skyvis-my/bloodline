// Prove the pinned slices under native/inventory-admin account for every upstream test declaration.
//
//   node examples/commerce/upstream/native/inventory-admin/coverage-check.mjs [/path/to/medusa]
//
// The p13_inventory lane of ../../universe.tsv is one row per spec file, holding the number of
// literal it()/test declarations upstream has at the commit in ../../sources.json. This folder
// owns the specs its <slice>.ranges.json files touch, and every declaration in those specs must
// be pinned here exactly once or be listed in EXCLUDED below with a reason; the lane specs no
// slice here touches must instead be fully selected by ../sources.json. Declarations are
// enumerated the way ../check.mjs does it, and each pinned start line is checked against that
// enumeration. Complementary to source-check.mjs: that gate proves the pinned text is verbatim,
// this one proves nothing was quietly dropped or pinned twice on the way in.
import { execFileSync } from "node:child_process"
import { readFileSync, readdirSync } from "node:fs"
import assert from "node:assert/strict"

const dir = new URL(".", import.meta.url).pathname
const root = new URL("../../", import.meta.url).pathname
const medusa = process.argv[2] && !process.argv[2].startsWith("-") ? process.argv[2] : "/tmp/medusa-ref"
const manifest = JSON.parse(readFileSync(root + "sources.json", "utf8"))
const commit = manifest.commit
const lane = "p13_inventory"
const prefix = "integration-tests/http/__tests__/"
const DECL = "^[[:space:]]*(it|test)([.]each)?[(]"

const inventory = prefix + "inventory/admin/inventory.spec.ts"
const reservations = prefix + "reservations/admin/reservations.spec.ts"

// [path, first, last, reason] for every declaration this folder will not pin. These are the only
// three declarations in the lane that touch jest, so the loop below requires a pinned block to
// stay free of "jest." and treats these three as the whole spy set. Two of them have no HTTP call
// at all, but inventory.spec.ts#286 does POST /admin/inventory-items/location-levels/batch; it is
// excluded for its spy assertion, not for a missing request.
const EXCLUDED = [
  [inventory, 286, 317, "empty-batch POST judged by a spy on the inventory service; no native spy target"],
  [inventory, 1136, 1153, "runs updateInventoryItemsWorkflow on the container; no admin route is exercised"],
  [reservations, 569, 585, "runs updateReservationsWorkflow on the container; no admin route is exercised"],
]

const universe = new Map()
for (const row of readFileSync(root + "universe.tsv", "utf8").trimEnd().split("\n").slice(1)) {
  const [owner, spec, scope, count] = row.split("\t")
  if (owner !== lane) continue
  assert(!universe.has(prefix + spec), "Duplicate " + lane + " row for " + spec)
  universe.set(prefix + spec, { scope, count: Number(count) })
}
assert(universe.size > 0, lane + " owns no rows in universe.tsv")
for (const [path] of EXCLUDED) assert(universe.has(path), "Excluded spec " + path + " outside " + lane)

const cache = new Map()
function lines(path) {
  if (!cache.has(path)) {
    cache.set(path, execFileSync("git", ["-C", medusa, "show", commit + ":" + path],
      { encoding: "utf8" }).split("\n"))
  }
  return cache.get(path)
}

function declarations(path) {
  let out = ""
  try {
    out = execFileSync("git", ["-C", medusa, "grep", "-nE", DECL, commit, "--", path],
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] })
  } catch (error) {
    assert.equal(error.status, 1, path + ": git grep failed: " + error.stderr)
  }
  const head = commit + ":" + path + ":"
  return out.split("\n").filter(Boolean).map((line) => {
    const body = line.startsWith(head) ? line.slice(head.length) : line
    const at = body.slice(0, body.indexOf(":"))
    return { at: Number(at), text: body.slice(at.length + 1) }
  })
}

// Reported rather than thrown, so one pass scores the whole folder while still exiting non-zero.
const problems = []
function fail(message) {
  problems.push(message)
  process.exitCode = 1
}

const slices = readdirSync(dir).filter((f) => f.endsWith(".ranges.json")).sort()
assert(slices.length > 0, "no <slice>.ranges.json files found in " + dir)
const pinned = new Map()
for (const file of slices) {
  const slice = file.slice(0, -".ranges.json".length)
  for (const [path, start, end] of JSON.parse(readFileSync(dir + file, "utf8"))) {
    if (!universe.has(path)) {
      fail(slice + ": " + path + "#" + start + " is outside the " + lane + " lane")
      continue
    }
    const rows = pinned.get(path) ?? new Map()
    if (rows.has(start)) {
      fail("double-pinned " + path + "#" + start + " by " + rows.get(start).slice + " and " + slice)
      continue
    }
    rows.set(start, { slice, end })
    pinned.set(path, rows)
  }
}

// The lane is bigger than this folder: ../sources.json keeps its own rows for the other
// p13_inventory specs, so a spec no slice here touches must be fully accounted for there.
function selected(value) {
  if (!Array.isArray(value)) {
    return value && typeof value === "object" ? Object.values(value).flatMap(selected) : []
  }
  if (value.length >= 3 && typeof value[0] === "string" && typeof value[1] === "number") return [value]
  return value.flatMap(selected)
}
const elsewhere = Object.values(manifest).flatMap(selected)
const owned = new Set([...pinned.keys(), ...EXCLUDED.map(([path]) => path)])

let pinnedTotal = 0
let excludedTotal = 0
let declaredTotal = 0
let laneTotal = 0
for (const [path, { scope, count }] of [...universe].sort()) {
  const name = path.slice(prefix.length)
  if (!owned.has(path)) {
    const there = elsewhere.filter(([from]) => from === path)
    // Equal counts can conceal a repeated span and an omitted test.
    const expected = new Set(declarations(path).map(({at}) => at))
    const actual = new Set(there.map(([, start]) => start))
    const complete = there.length === count && expected.size === count &&
      actual.size === count && [...expected].every(at => actual.has(at))
    if (!complete) {
      fail(name + ": universe.tsv says " + count +
        " declarations but ../sources.json matches " + [...expected].filter(at => actual.has(at)).length + " distinct starts")
    }
    console.log([name, scope, "pinned 0 here", "pinned " + there.length + " upstream",
      "total " + count, "universe " + count, complete ? "ok" : "MISMATCH"].join("\t"))
    laneTotal += count
    continue
  }
  const found = declarations(path)
  const starts = new Map(found.map(({ at, text }) => [at, text]))
  const rows = pinned.get(path) ?? new Map()
  const notes = []
  const gone = new Map(EXCLUDED.filter(([from]) => from === path)
    .map(([, first, last, why]) => [first, { last, why }]))

  for (const start of rows.keys()) {
    if (!starts.has(start)) fail(name + "#" + start + " is not a test declaration line")
    if (gone.has(start)) fail(name + "#" + start + " is both pinned and excluded")
    const block = lines(path).slice(start - 1, rows.get(start).end).join("\n")
    if (/jest\./.test(block)) {
      fail(name + "#" + start + " is pinned but spies on a module (jest.), unlike the excluded cases")
    }
  }
  for (const [start, { last, why }] of gone) {
    notes.push("  excluded " + name + "#" + start + "-" + last + "\t" + why)
    const text = starts.get(start)
    if (text === undefined) {
      fail(name + "#" + start + " is excluded but is not a test declaration line")
      continue
    }
    if (rows.has(start)) {
      continue
    }
    const block = lines(path)
    const indent = text.match(/^ +/)[0]
    const multiline = text.trimStart().startsWith("it.each(") && block[last - 2].trim() === "}"
    if (block[last - 1] !== indent + (multiline ? ")" : "})")) {
      fail(name + "#" + start + " excludes a span that does not close an it() at " + last)
    }
    for (const other of starts.keys()) {
      if (other > start && other <= last) {
        fail(name + "#" + other + " falls inside the excluded span ending at " + last)
      }
    }
  }
  const left = found.filter(({ at }) => !rows.has(at) && !gone.has(at)).map(({ at }) => name + "#" + at)
  if (left.length) fail("unexplained gap: " + left.join(", "))
  if (count !== found.length) {
    fail(name + ": universe.tsv says " + count + " declarations, found " + found.length)
  }

  // Folder scope only: the same upstream body can sit in ../sources.json as well, which this
  // gate reports without failing, because the two folders are checked by different gates.
  const shared = [...rows.keys()].filter((start) =>
    elsewhere.some(([from, at]) => from === path && at === start))
  if (shared.length) {
    notes.push("  note " + name + ": " + shared.length +
      " pinned row(s) also sit in ../sources.json: " + shared.join(", "))
  }

  console.log([name, scope,
    "pinned " + rows.size,
    "excluded " + gone.size,
    "total " + found.length,
    "universe " + count,
    count === found.length ? "ok" : "MISMATCH"].join("\t"))
  for (const note of notes) console.log(note)
  pinnedTotal += rows.size
  excludedTotal += gone.size
  declaredTotal += found.length
  laneTotal += found.length
}

console.log(pinnedTotal + " pinned + " + excludedTotal + " excluded = " + declaredTotal +
  " declarations across " + owned.size + " spec(s) owned by " + slices.length + " slice(s) here, " +
  laneTotal + " of " + universe.size + " spec(s) in " + lane + " at " + commit)
for (const problem of problems) console.error("FAIL " + problem)
if (problems.length) console.error(problems.length + " coverage problem(s)")
