// Verify pinned upstream excerpts under native/shipping-lane-admin against a local Medusa clone.
//
//   node examples/commerce/upstream/native/shipping-lane-admin/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it(" to the end of the file. Same contract as ../orders/source-check.mjs, applied here.
// Each slice also needs <slice>.test.mjs, the native runner that supplies the deps.
// Slices here come from the p14_shipping admin lane: shipping-option/admin/shipping-option.spec.ts
// and fulfillment/admin/fulfillment-sets.spec.ts. The store lanes (shipping-option.spec.ts,
// shipping-option-calculated.spec.ts, shipping-option-translation.spec.ts) are owned separately and
// stay out of this folder, as do the shipping-profile and shipping-option-type suites, whose single
// and four declarations already sit in ../shipping/profile and ../../parity/shipping-option-type.
// All twenty-five rows here also sit in ../../parity/*/ranges.json: the paired suites loop
// directories() and so need the Medusa reference server up, while this folder is the market-only
// lane that COMMERCE_SUBJECT=native runs without it. That reuse is the inventory-admin rule, restated
// in ../inventory-admin/source-check.mjs; nothing in this folder is a first-time pin.
import { execFileSync } from "node:child_process"
import { readFileSync, readdirSync, existsSync } from "node:fs"
import assert from "node:assert/strict"

const dir = new URL(".", import.meta.url).pathname
const root = new URL("../../", import.meta.url).pathname
const medusa = process.argv[2] && !process.argv[2].startsWith("-") ? process.argv[2] : "/tmp/medusa-ref"
const only = process.argv.slice(medusa === process.argv[2] ? 3 : 2)
const manifest = JSON.parse(readFileSync(root + "sources.json", "utf8"))
const commit = manifest.commit
const cache = new Map()

function lines(path) {
  if (!cache.has(path)) {
    cache.set(path, execFileSync("git", ["-C", medusa, "show", commit + ":" + path],
      { encoding: "utf8" }).split("\n"))
  }
  return cache.get(path)
}

const ranges = readdirSync(dir)
  .filter((f) => f.endsWith(".ranges.json"))
  .map((f) => f.slice(0, -".ranges.json".length))
  .filter((s) => only.length === 0 || only.includes(s))
  .sort()

// One bad slice is reported rather than thrown, so a single pass scores the
// whole folder while still exiting non-zero.
const seen = new Set()
const counts = []
function verify(slice, counts) {
  const rows = JSON.parse(readFileSync(dir + slice + ".ranges.json", "utf8"))
  assert(rows.length > 0, slice + ": ranges.json is empty")
  const original = rows.map(([path, start, end]) => {
    const key = path + "#" + start
    assert(!seen.has(key), slice + ": duplicate pinned case " + key)
    seen.add(key)
    const block = lines(path).slice(start - 1, end)
    assert.equal(block.length, end - start + 1, slice + ": short block " + key)
    assert.match(block[0], /^ +it(?:\("|\.each\()/, slice + ": block must open an it() " + key)
    const indent = block[0].match(/^ +/)[0]
    const multiline = block[0].trimStart().startsWith("it.each(") && block.at(-2).trim() === "}"
    assert.equal(block.at(-1), indent + (multiline ? ")" : "})"),
      slice + ": block must close an it() " + key)
    return block.join("\n") + "\n"
  }).join("")

  const casesFile = dir + slice + "-cases.mjs"
  const testFile = dir + slice + ".test.mjs"
  if (!existsSync(casesFile)) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs"])
    process.exitCode = 1
    return 0
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it\("/m)
  assert(at >= 0, slice + ": no indented it(\" declaration found in " + slice + "-cases.mjs")
  const before = local.slice(0, at)
  assert(!/^\s*it\./m.test(before),
    slice + ": prose before the first body declares an it(), which breaks the verbatim scan")
  assert(before.trimEnd().endsWith("{"),
    slice + ": the verbatim region must open directly inside the cases() header")
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  if (!existsSync(testFile)) {
    counts.push([slice, rows.length, "MISSING " + slice + ".test.mjs"])
    process.exitCode = 1
    return 0
  }
  for (const file of [casesFile, testFile]) {
    execFileSync(process.execPath, ["--check", file])
  }
  counts.push([slice, rows.length, "ok"])
  return rows.length
}

let checked = 0
for (const slice of ranges) {
  try {
    checked += verify(slice, counts)
  } catch (error) {
    counts.push([slice, "", "FAIL " + error.message])
    process.exitCode = 1
  }
}

if (!ranges.length) {
  console.error("no <slice>.ranges.json files found in " + dir)
  process.exitCode = 1
}
for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
