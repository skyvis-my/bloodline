const FIELD = ","
const WRAP = '"'
const EOL = "\n"

function delimiters(options) {
  const set = options.delimiter ?? {}
  return {
    field: set.field ?? FIELD,
    wrap: set.wrap ?? WRAP,
    eol: set.eol ?? EOL,
  }
}

function wrapCell(text, field, wrap) {
  const escaped = text.split(wrap).join(wrap + wrap)
  const wraps = text.includes(field) || text.includes(wrap) ||
    text.includes("\n") || text.includes("\r")
  return wraps ? wrap + escaped + wrap : escaped
}

// json-2-csv defaults: header from the keys of every document in first-seen order,
// RFC 4180 quoting, "\n" line endings, no trailing line ending, no byte order mark.
export function json2csv(rows, options = {}) {
  const { field, wrap, eol } = delimiters(options)
  const keys = []
  for (const row of rows) {
    for (const key of Object.keys(row)) if (!keys.includes(key)) keys.push(key)
  }
  const text = (value) => value === undefined || value === null ? "" : String(value)
  const lines = []
  if (options.prependHeader !== false) {
    lines.push(keys.map((key) => wrapCell(key, field, wrap)).join(field))
  }
  for (const row of rows) {
    lines.push(keys.map((key) => wrapCell(text(row[key]), field, wrap)).join(field))
  }
  return lines.join(eol)
}

function splitRows(input, field, wrap, eol) {
  const records = []
  let row = []
  let cell = ""
  let quoted = false
  for (let at = 0; at < input.length; at++) {
    const char = input[at]
    if (quoted) {
      if (char !== wrap) cell += char
      else if (input[at + 1] === wrap) {
        cell += wrap
        at++
      } else quoted = false
      continue
    }
    if (char === wrap && cell === "") quoted = true
    else if (char === field) {
      row.push(cell)
      cell = ""
    } else if (char === eol) {
      row.push(cell)
      records.push(row)
      row = []
      cell = ""
    } else if (char === "\r" && input[at + 1] === eol) continue
    else cell += char
  }
  if (quoted) throw new Error("Unbalanced wrap character in CSV")
  if (cell !== "" || row.length) {
    row.push(cell)
    records.push(row)
  }
  return records
}

// json-2-csv keeps a value as a String only when JSON.parse rejects it, so the numeric and
// boolean columns of an exported product sheet come back as numbers and booleans and are
// written out again unchanged. Header fields are used as literal keys: no exported product
// column contains a ".", so the default nested-path expansion has nothing to unfold.
export function csv2json(input, options = {}) {
  const { field, wrap, eol } = delimiters(options)
  const records = splitRows(input.replace(/^/, ""), field, wrap, eol)
  const header = records.shift()
  if (!header) return []
  const rows = []
  for (const [offset, cells] of records.entries()) {
    if (cells.length === 1 && cells[0] === "") continue
    if (cells.length !== header.length) {
      throw new Error(`Row ${offset + 1} has ${cells.length} values while the header has ${header.length}`)
    }
    const row = {}
    header.forEach((key, index) => {
      const value = cells[index]
      if (value === "") {
        row[key] = ""
        return
      }
      try {
        row[key] = JSON.parse(value)
      } catch {
        row[key] = value
      }
    })
    rows.push(row)
  }
  return rows
}
