// Verify pinned upstream excerpts under native/shipping against a local Medusa clone.
//
//   node examples/commerce/upstream/native/shipping/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it(" to the end of the file. Same contract as ../orders/source-check.mjs, applied here.
// Each slice also needs <slice>.test.mjs, the native runner that supplies the deps.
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

let checked = 0
const seen = new Set()
const counts = []
for (const slice of ranges) {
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
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it\("/m)
  assert(at >= 0, slice + ": no indented it(\" declaration found in " + slice + "-cases.mjs")
  const before = local.slice(0, at)
  assert(!/^\s*it\./m.test(before.split("\n").slice(1).join("\n")),
    slice + ": prose before the first body declares an it(), which breaks the verbatim scan")
  const header = before.replace(/\n$/, "").split("\n").at(-1).trim()
  assert(header.endsWith("{"),
    slice + ": the verbatim region must open directly inside the cases() header, got: " + header)
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  assert(existsSync(testFile), slice + ": missing " + slice + ".test.mjs native runner")
  for (const file of [casesFile, testFile]) {
    execFileSync(process.execPath, ["--check", file])
  }
  checked += rows.length
  counts.push([slice, rows.length, "ok"])
}

if (!ranges.length) {
  console.error("no <slice>.ranges.json files found in " + dir)
  process.exitCode = 1
}
for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
