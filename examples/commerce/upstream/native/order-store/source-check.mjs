// Verify pinned upstream excerpts under native/order-store against a local Medusa clone.
//
//   node examples/commerce/upstream/native/order-store/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it(" to the end of the file. Same contract as ../orders/source-check.mjs, applied to
// this folder, with the pinned set held disjoint across slices and every module syntax-checked.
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
      { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }).split("\n"))
  }
  return cache.get(path)
}

const ranges = readdirSync(dir)
  .filter((f) => f.endsWith(".ranges.json"))
  .map((f) => f.slice(0, -".ranges.json".length))
  .filter((s) => only.length === 0 || only.includes(s))
  .sort()

const seen = new Map()
const counts = []
let checked = 0
for (const slice of ranges) {
  const rows = JSON.parse(readFileSync(dir + slice + ".ranges.json", "utf8"))
  assert(Array.isArray(rows) && rows.length > 0, slice + ": ranges.json must be a non-empty array")
  const original = rows.map(([path, start, end]) => {
    const key = path + "#" + start
    assert(!seen.has(key), slice + ": duplicate pinned case " + key + " already in " + seen.get(key))
    seen.set(key, slice)
    const block = lines(path).slice(start - 1, end)
    assert.equal(block.length, end - start + 1, slice + ": short block " + key)
    assert.match(block[0], /^ +it(?:\("|\.each\()/, slice + ": block must open an it() " + key)
    const indent = block[0].match(/^ +/)[0]
    const multiline = block[0].trimStart().startsWith("it.each(") && block.at(-2).trim() === "}"
    assert.equal(block.at(-1), indent + (multiline ? ")" : "})"),
      slice + ": block must close an it() " + key)
    return block.join("\n") + "\n"
  }).join("")

  // Upstream bodies that keep TypeScript annotations go in a .mts pair, as the confirmed parity
  // suites do, so node strips the types instead of the excerpt being rewritten.
  const casesFile = ["mjs", "mts"].map((ext) => dir + slice + "-cases." + ext)
    .find((file) => existsSync(file))
  if (!casesFile) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs|mts"])
    process.exitCode = 1
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it\("/m)
  assert(at >= 0, slice + ": no indented it(\" declaration found in " + slice + "-cases.mjs")
  const header = local.slice(0, at).split("\n")
  assert(!/^\s*it[.(]/m.test(header.slice(0, -1).join("\n")),
    slice + ": prose before the first body declares an it(), which breaks the verbatim scan")
  assert(header.at(-2).trimEnd().endsWith("{"),
    slice + ": the verbatim region must open directly inside the cases() header")
  assert.match(local, /^export function cases\(/m, slice + ": must export cases()")
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  execFileSync(process.execPath, ["--check", casesFile])
  checked += rows.length
  counts.push([slice, rows.length, "ok"])
}

for (const file of readdirSync(dir)) {
  if (!file.endsWith(".mjs") || file === "source-check.mjs" || file.endsWith("-cases.mjs")) continue
  execFileSync(process.execPath, ["--check", dir + file])
  counts.push([file, 0, "syntax ok"])
}

for (const file of readdirSync(dir).filter((f) => /-cases\.m(js|ts)$/.test(f))) {
  const slice = file.replace(/-cases\.m(js|ts)$/, "")
  assert(existsSync(dir + slice + ".ranges.json"), file + " has no " + slice + ".ranges.json")
}

for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + ranges.length + " slice(s) at " + commit)
