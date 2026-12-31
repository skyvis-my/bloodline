// Verify pinned upstream excerpts under native/pricing against a local Medusa clone.
//
//   node examples/commerce/upstream/native/pricing/source-check.mjs [slice ...] [/path/to/medusa]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it(" to the end of the file. Same contract as ../check.mjs, applied to this folder.
//
// Rows are read with git show, so a checkout that contains the pinned commit is required. It may be
// given as a trailing or leading directory argument, or through MEDUSA_REF. The default is
// /tmp/medusa-ref, the reference clone the parity guides use. Running without slice names checks
// every slice in this folder together, which also catches the same case pinned by two slices.
import { execFileSync } from "node:child_process"
import { readFileSync, readdirSync, existsSync, statSync } from "node:fs"
import assert from "node:assert/strict"

const dir = new URL(".", import.meta.url).pathname
const root = new URL("../../", import.meta.url).pathname
const args = process.argv.slice(2).filter((a) => !a.startsWith("-"))
const isDirectory = (path) => existsSync(path) && statSync(path).isDirectory()
const given = args.length > 0 && isDirectory(args[0]) ? args[0] : args.at(-1)
const medusa = given !== undefined && isDirectory(given) ? given : (process.env.MEDUSA_REF || "/tmp/medusa-ref")
const only = args.filter((a) => a !== medusa)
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

if (!existsSync(medusa + "/.git")) assert.fail("No Git checkout at " + medusa)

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
    assert.match(block[0], /^ +it(?:\("|\.each\()/, slice + ": block must open an it() " + key)
    const indent = block[0].match(/^ +/)[0]
    const multiline = block[0].trimStart().startsWith("it.each(") && block.at(-2).trim() === "}"
    assert.equal(block.at(-1), indent + (multiline ? ")" : "})"),
      slice + ": block must close an it() " + key)
    return block.join("\n") + "\n"
  }).join("")

  // A body carrying TypeScript-only syntax (a non-null assertion, an annotation) cannot load as
  // .mjs, so this folder mirrors ../check.mjs and accepts a <slice>-cases.mts twin instead. Node
  // strips types on the .mts extension on its own, so ../../run.sh needs no flag here: the same
  // shape ships in ../account (transfer-accept.test.mjs:23) and ../catalog-admin
  // (product-import-roundtrip.test.mjs:7), both run by the plain node --test at run.sh:284.
  const casesFile = ["-cases.mjs", "-cases.mts"].map((suffix) => dir + slice + suffix)
    .find((path) => existsSync(path))
  if (casesFile === undefined) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs|mts"])
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it\("/m)
  assert(at >= 0, slice + ': no indented it(" declaration found in ' + slice + "-cases.mjs")
  assert(!/^\s*it\./m.test(local.slice(0, at)),
    slice + ": prose before the first body declares an it(), which breaks the verbatim scan")
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  checked += rows.length
  counts.push([slice, rows.length, "ok"])
}

for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
