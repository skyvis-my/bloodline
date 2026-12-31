// Walk a market Admin list to its last row.
//
// The market pages GET /admin/inventory-items and GET /admin/reservations at 50 rows and rejects a
// page larger than 100 (native/admin/catalog/inventory.sql:97-99, :431-433), so a reset that reads
// one page silently leaves row 51 behind. All six runners share the database, so a surviving row
// lands in the next case's exact-count assertion.
export async function listAll(api, adminHeaders, path, key, size = 100) {
  const rows = []
  for (let offset = 0; offset < 1000; offset += size) {
    const join = path.includes("?") ? "&" : "?"
    const {data} = await api.get(path + join + "limit=" + size + "&offset=" + offset, adminHeaders)
    const page = data?.[key] ?? []
    rows.push(...page)
    if (page.length < size) return rows
  }
  return rows
}
