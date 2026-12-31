// Verify pinned upstream excerpts under native/promotion-admin against a local Medusa clone.
//
//   node examples/commerce/upstream/native/promotion-admin/source-check.mjs [/path/to/medusa] [slice ...]
//
// A slice is a pair of files in this directory: <slice>.ranges.json holds
// [path, startLine, endLine] rows pinned to the commit recorded in ../../sources.json and
// <slice>-cases.mjs holds those rows concatenated, unchanged, from the first indented
// it() block to the end of the file. Same contract as ../pricing/source-check.mjs.
//
// Rows are read with git show, so a checkout that contains the pinned commit is required.
// The default is /tmp/medusa-ref, the reference clone the parity guides use.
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

  const casesFile = ["mjs", "mts"].map((ext) => dir + slice + "-cases." + ext)
    .find((f) => existsSync(f))
  if (!casesFile) {
    counts.push([slice, rows.length, "MISSING " + slice + "-cases.mjs|mts"])
    continue
  }
  const local = readFileSync(casesFile, "utf8")
  const at = local.search(/^ +it(?:\("|\.each\()/m)
  assert(at >= 0, slice + ": no indented it() declaration found in " + slice + "-cases.mjs")
  assert(!/^\s*(it|test)(\.\w+)?\(/m.test(local.slice(0, at)),
    slice + ": prose before the first body declares a test hook, which breaks the verbatim scan")
  assert.equal(local.slice(at), original + "}\n",
    slice + ": " + slice + "-cases.mjs differs from the pinned upstream text")
  execFileSync(process.execPath, ["--check", casesFile])

  // The pinned bodies only run when the host hands over every name they read, so the declared
  // parameter list and the host's cases({...}) argument are compared name by name here.
  const declared = (local.match(/export function cases\(\{([\s\S]*?)\}\)\s*\{/) ?? [, ""])[1]
    .split(",").map((s) => s.trim()).filter(Boolean)
  const host = dir + slice + ".test.mjs"
  if (!existsSync(host)) {
    counts.push([slice, rows.length, "ok (no " + slice + ".test.mjs host yet)"])
    checked += rows.length
    continue
  }
  const hostText = readFileSync(host, "utf8")
  execFileSync(process.execPath, ["--check", host])
  // The host's call may spread a fixture object, so the argument list is cut by scanning for the
  // matching closing brace instead of a lazy regex.
  const open = hostText.indexOf("cases({")
  assert(open >= 0, slice + ".test.mjs never calls cases({...})")
  let depth = 0
  let end = -1
  for (let i = open + "cases(".length; i < hostText.length; i++) {
    if (hostText[i] === "{") depth++
    else if (hostText[i] === "}") {
      depth--
      if (!depth) { end = i; break }
    }
  }
  assert(end > 0, slice + ".test.mjs has an unterminated cases({...}) call")
  const arg = hostText.slice(open + "cases({".length, end)
  const given = new Set(arg.split(",").map((s) => s.trim()).filter(Boolean))
  const spread = arg.includes("...")
  const missing = declared.filter((p) => !given.has(p) && !spread &&
    !new RegExp("(^|,|\\s)" + p + "\\s*:").test(arg))
  assert(missing.length === 0,
    slice + ".test.mjs does not provide " + missing.join(", ") + " that the pinned bodies read")
  checked += rows.length
  counts.push([slice, rows.length, "ok + host"])
}

for (const [slice, n, status] of counts) console.log(slice + "\t" + n + "\t" + status)
console.log("verified " + checked + " pinned cases from " + counts.length + " slice(s) at " + commit)
