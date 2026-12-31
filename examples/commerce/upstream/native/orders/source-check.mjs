// Verify pinned upstream excerpts under native/orders against a local Medusa clone.
//
//   node examples/commerce/upstream/native/orders/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it(" to the end of the file. Same contract as ../check.mjs, applied to this folder.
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

// Coverage added by this folder has to be coverage that does not exist yet. Every row already
// pinned by the manifest, by a parity suite or by a sibling slice is reported, because a ported
// body that another suite already runs buys nothing and doubles the run.
const covered = new Map()
const note = (row, where) => {
  const key = row[0] + "#" + row[1]
  if (!covered.has(key)) covered.set(key, new Set())
  covered.get(key).add(where)
}
const walk = (rows, where) => {
  for (const row of rows) if (Array.isArray(row) && typeof row[0] === "string") note(row, where)
}
walk(manifest.cases, "sources.json")
for (const [key, value] of Object.entries(manifest)) {
  if (Array.isArray(value)) walk(value, "sources.json:" + key)
  else if (value && typeof value === "object")
    for (const nested of Object.values(value)) walk(nested, "sources.json:" + key)
}
for (const suite of readdirSync(root + "parity")) {
  const file = root + "parity/" + suite + "/ranges.json"
  if (existsSync(file)) walk(JSON.parse(readFileSync(file, "utf8")), "parity/" + suite)
}

let checked = 0
const seen = new Set()
const counts = []
const duplicates = []
for (const slice of ranges) {
  const rows = JSON.parse(readFileSync(dir + slice + ".ranges.json", "utf8"))
  for (const row of rows) {
    const prior = [...(covered.get(row[0] + "#" + row[1]) ?? [])].filter((w) => w !== "native/orders:" + slice)
    if (prior.length) duplicates.push(slice + " " + row[0] + ":" + row[1] + "-" + row[2] +
      " already pinned by " + prior.join(", "))
    note(row, "native/orders:" + slice)
  }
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
  if (!existsSync(casesFile)) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs"])
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it\("/m)
  assert(at >= 0, slice + ": no indented it(\" declaration found in " + slice + "-cases.mjs")
  const head = local.slice(0, at)
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  checked += rows.length
  counts.push([slice, rows.length, "ok, " + head.split("\n").length + " setup lines"])
}

for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
for (const d of duplicates) console.log("duplicate: " + d)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
