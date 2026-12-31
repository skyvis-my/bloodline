// Verify pinned upstream excerpts under native/customer-admin against a local Medusa clone.
//
//   node examples/commerce/upstream/native/customer-admin/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs (or <slice>-cases.mts) holds those rows concatenated, unchanged, from
// the first indented it(" or it.each( or it(` to the end of the file. Same contract as
// ../../orders/source-check.mjs and ../check.mjs, applied to this folder, with the header
// guard corrected: the body scan starts at a line boundary, so the guard tests the last
// non-empty line before the region instead of the empty remainder after it. Every case body
// in this folder shares one seen set, so two slices cannot claim the same upstream
// declaration.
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
  const original = rows.map(([path, start, end]) => {
    const key = path + "#" + start
    assert(!seen.has(key), slice + ": duplicate pinned case " + key)
    seen.add(key)
    const block = lines(path).slice(start - 1, end)
    assert.equal(block.length, end - start + 1, slice + ": short block " + key)
    assert.match(block[0], /^ +it(?:\(["'`]|\.each\()/, slice + ": block must open an it() " + key)
    const indent = block[0].match(/^ +/)[0]
    const multiline = block[0].trimStart().startsWith("it.each(") && block.at(-2).trim() === "}"
    assert.equal(block.at(-1), indent + (multiline ? ")" : "})"),
      slice + ": block must close an it() " + key)
    return block.join("\n") + "\n"
  }).join("")

  // A slice holds its bodies in .mjs, or in .mts when the pinned text carries TypeScript
  // annotations that byte-verbatim JavaScript cannot hold. Run .mts slices with
  // --experimental-strip-types, the same way upstream/run.sh runs locations/location-address.mts.
  const casesFile = ["-cases.mjs", "-cases.mts"].map((suffix) => dir + slice + suffix)
    .find(existsSync)
  if (!casesFile) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs|.mts"])
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it(?:\(["'`]|\.each\()/m)
  assert(at >= 0, slice + ": no indented it() declaration found in " + slice + "-cases.mjs")
  const before = local.slice(0, at)
// The scan starts at the first body, so anything before it is header text the pinned
// bodies never ran. Reject a declaration hidden there, and require the verbatim region to
// open directly inside the cases() header. The line holding the first body is matched by
// the search itself, so the region boundary is the newline that precedes it.
  const headerLines = before.replace(/\n+$/, "").split("\n")
  assert(!/^\s*it\./m.test(headerLines.slice(1).join("\n")),
    slice + ": prose before the first body declares an it(), which breaks the verbatim scan")
  assert(headerLines.at(-1).trimEnd().endsWith("{"),
    slice + ": the verbatim region must open directly inside the cases() header")
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  checked += rows.length
  counts.push([slice, rows.length, "ok"])
}

for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
