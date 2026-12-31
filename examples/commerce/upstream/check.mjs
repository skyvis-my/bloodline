import {countries} from "./currency/country-source.mjs"
import {currencies} from "./currency/currency-source.mjs"
import { fileURLToPath } from "node:url"
import { execFileSync } from "node:child_process"
import { readFileSync, readdirSync, existsSync } from "node:fs"
import assert from "node:assert/strict"
const read = path => readFileSync(new URL(path, import.meta.url), "utf8")
const manifest = JSON.parse(read("sources.json"))
const git = path => execFileSync("git", ["-C",process.argv[2],"show",manifest.commit+":"+path], {encoding:"utf8"})
const sources = new Map()
const used = new Set()
function verify(file, cases, seen = used) {
  const original = cases.map(([path,start,end]) => {
    const key = path+"#"+start
    assert(!seen.has(key), "Duplicate case "+key)
    seen.add(key)
    if (!sources.has(path)) sources.set(path, git(path).split("\n"))
    const block = sources.get(path).slice(start-1,end)
    assert.equal(block.length, end-start+1)
    assert.match(block[0], /^ +it(?:\("|\.each\()/)
    const indent = block[0].match(/^ +/)[0]
    const multiline = block[0].trimStart().startsWith("it.each(") && block.at(-2).trim() === "}"
    assert.equal(block.at(-1), indent + (multiline ? ")" : "})"))
    return block.join("\n")+"\n"
  }).join("")
  const local = read(file)
  assert.equal(local.slice(local.search(/^ +it\("/m)),original+"}\n", file)
}
verify("cases.mjs",manifest.cases)
verify("catalog/collection-writes.mjs",manifest.collectionWrites)
for (const [file,cases] of Object.entries(manifest.visibility)) verify("visibility/"+file,cases)
verify("regions/region.mjs",manifest.regions)
assert.equal(read("cart/middlewares.ts"),git(manifest.middleware))
verify("cart/cart-fields.mjs",manifest.cartFields)
verify("cart/line-ownership.mjs",manifest.lineOwnership)
verify("cart/cart-metadata.mjs",manifest.cartMetadata)
verify("locations/shared-inventory.mjs",manifest.sharedInventory)
verify("cart/availability.mjs",manifest.fractions.slice(0,1))
verify("cart/fractional-checkout.mjs",manifest.fractions.slice(1))
verify("cart/backorders.mjs",manifest.backorders)
verify("catalog/variant-discovery.mjs",manifest.variantDiscovery)
verify("catalog/product-scope.mjs",manifest.productScope)
verify("cart/cart-scope.mjs",manifest.cartScope)
verify("visibility/channel-errors.mjs",manifest.channelErrors)
verify("store/store-locales.mjs",manifest.locales)
verify("pricing/sale-prices.mjs",manifest.quantityPrices.slice(0,2))
verify("pricing/tax-prices.mjs",manifest.quantityPrices.slice(2))
verify("pricing/group-prices.mjs",manifest.groupPrices)
verify("customers/customer-groups.mjs",manifest.customerGroups)
verify("customers/customers.mjs",manifest.customers)
verify("store/store-customers.mjs",manifest.storeCustomers)
verify("payments/payment-session-region.mjs",manifest.sessionRegions)
verify("payments/update-payment-session.mjs",manifest.sessionUpdates)
verify("payments/pending-orders.mjs",manifest.pendingOrders)
verify("payments/replace-sessions.mjs",manifest.replaceSessions)
verify("currency/admin-currencies.mjs",manifest.adminCurrencies)
const catalog=read("../admin/migrations/97-98/97_currency_catalog.sql").split("$catalog$")[1]
assert.deepEqual(JSON.parse(catalog),currencies(git("packages/core/utils/src/defaults/currencies.ts")))
verify("regions/admin-regions.mjs",manifest.adminRegions)
verify("locations/location-create.mjs",manifest.stockLocationCreate)
verify("locations/location-update.mjs",manifest.stockLocationUpdate)
verify("locations/location-address.mts",manifest.stockLocationAddress)
console.log(manifest.stockLocationCreate.length+manifest.stockLocationUpdate.length+manifest.stockLocationAddress.length,"original stock location module bodies verified")
verify("currency/currency-module.mjs",manifest.currencyModule)
console.log(manifest.currencyModule.length,"original currency module bodies verified")
verify("regions/region-module.mjs",manifest.regionModule)
const countryCatalog=read("../admin/migrations/99/99_country_catalog.sql").split("$catalog$")[1]
assert.deepEqual(JSON.parse(countryCatalog),countries(git("packages/core/utils/src/defaults/countries.ts")))
console.log(manifest.regionModule.length,"original region module bodies and",JSON.parse(countryCatalog).length,"country records verified")
verify("locations/admin-locations.mjs",manifest.adminLocations)
verify("fulfillment/admin-fulfillment-providers.mjs",manifest.adminFulfillmentProviders)
verify("fulfillment/admin-stock-location-providers.mjs",manifest.adminStockLocationProviders)
console.log(manifest.adminFulfillmentProviders.length+manifest.adminStockLocationProviders.length,"original admin fulfillment provider bodies verified")
verify("locations/inventory-levels.mjs",manifest.inventoryLevels)
const allCases = [...manifest.inventoryLevels,...manifest.adminLocations,...manifest.adminFulfillmentProviders,...manifest.adminStockLocationProviders,...manifest.adminRegions,...manifest.adminCurrencies,...manifest.replaceSessions,...manifest.pendingOrders,...manifest.sessionRegions,...manifest.sessionUpdates,...manifest.storeCustomers,...manifest.customers,...manifest.customerGroups,...manifest.groupPrices,...manifest.quantityPrices,...manifest.locales,...manifest.channelErrors,...manifest.productScope,...manifest.cartScope,...manifest.variantDiscovery,...manifest.backorders,...manifest.fractions,...manifest.sharedInventory,...manifest.cartMetadata,...manifest.lineOwnership,...manifest.cartFields,...manifest.regions,...manifest.cases,...manifest.collectionWrites,...Object.values(manifest.visibility).flat()]
// Candidate suites stay separate from confirmed coverage until both servers pass.
const nativePins = new Map()
const nativeRunners = new Map([
  ["store-coupons","promotions-store/coupons"],
  ["store-promotion-lifecycle","promotions-store/promotion-lifecycle"],
  ["store-promotions","promotions-store/promotions"],
  ["store-cart-customer","account/cart-customer"],
  ["store-carts","carts-store/carts"],
  ["store-cart-translation","carts-store/translation"],
  ["store-lines","carts-store/lines"],
  ["store-products","catalog-store/products"],
  ["store-product-inventory","catalog-store/inventory"],
  ["store-product-taxes","catalog-store/taxes"],
  ["store-returns","orders-store/returns"],
  ["store-shipping","shipping-store/options"],
  ["store-shipping-translation","medusa-contracts/store-shipping-translation"],
  ["shipping-option","medusa-contracts/shipping-option"],
  ["columns","medusa-contracts/columns"],
  ["manage","medusa-contracts/manage"],
  ["notification","medusa-contracts/notification"],
  ["order-read","medusa-contracts/order-read"],
  // Native order suites that pass. The conditional shipping tax translation
  // cases carry no tax lines, so their pin count reflects upstream source
  // inventory only and does NOT imply native execution of taxed shipping.
  ["order-shipping","medusa-contracts/order-shipping"],
  ["order-update","medusa-contracts/order-update"],
  ["order-translation","medusa-contracts/order-translation"],
  ["order-cancel-completed","medusa-contracts/order-cancel-completed"],
  ["transfer-flow","medusa-contracts/transfer-flow"],
])
const names = read("confirmed.txt").trimEnd().split("\n")
const confirmed = new Set(names)
assert.equal(confirmed.size, names.length, "Repeated confirmed suite")
for (const suite of readdirSync(new URL("./parity/", import.meta.url)).sort()) {
  if (!/^[a-z0-9-]+$/.test(suite)) continue
  const dir = "parity/"+suite+"/"
  const bodies = existsSync(new URL(dir+"cases.mjs", import.meta.url)) ? "cases.mjs" : "cases.mts"
  const missing = ["ranges.json",bodies,"run.test.mjs"].filter(file =>
    !existsSync(new URL(dir+file, import.meta.url)))
  if (missing.length) {
    console.error(suite, "missing", missing.join(", "))
    process.exitCode = 1
    continue
  }
  const ranges = JSON.parse(read(dir+"ranges.json"))
  assert(ranges.length > 0, suite)
  // Standalone candidates reuse paired fixtures. Only confirmed suites share
  // the coverage counter. Each candidate must still be internally unique.
  const seen = confirmed.has(suite) ? used : new Set()
  const files = suite === "store-shipping"
    ? [[bodies, ranges.slice(0, 3)], ["pickup.mjs", ranges.slice(3)]]
    : [[bodies, ranges]]
  for (const [file, cases] of files) verify(dir+file,cases,seen)
  assert(read(dir+"run.test.mjs").includes("directories("),suite)
  for (const file of [...files.map(([file]) => file),"run.test.mjs"]) {
    execFileSync(process.execPath, ["--check", new URL(dir+file, import.meta.url).pathname])
  }
  // Native suites import the same verified cases and fixture runner.
  const nativeRunner = nativeRunners.get(suite)
  if (nativeRunner) {
    const runner = read("native/"+nativeRunner+".test.mjs")
    if (suite === "store-cart-customer") {
      // The account runner supplies its own identity and fresh cart per case.
      assert(runner.split("\n").includes('import {cases as cartCustomer} from "../../parity/store-cart-customer/cases.mjs"'))
      assert.match(runner, /^  cartCustomer\(\{api, cart, customer, storeHeaders, storeHeadersWithCustomer\}\)$/m)
    } else {
      assert(runner.split("\n").includes('import "../../parity/'+suite+'/run.test.mjs"'),suite)
    }
    for (const [path,line] of ranges) nativePins.set(path+"#"+line,path)
  }
  if (confirmed.delete(suite)) allCases.push(...ranges)
  else console.log(suite, ranges.length, "candidate bodies verified")
}

assert.equal(confirmed.size, 0, "Missing confirmed suites: "+[...confirmed].join(", "))
assert.equal(read("LICENSE"),git("LICENSE"))
console.log(allCases.length,"original test bodies and license verified",manifest.commit)

const files = execFileSync("git",["-C",process.argv[2],"ls-tree","-r","--name-only",
  manifest.commit,"integration-tests/http/__tests__"],{encoding:"utf8"}).split("\n")
const universe = new Map()
for (const row of read("universe.tsv").trimEnd().split("\n").slice(1)) {
  const [lane, spec, scope, count] = row.split("\t")
  const path = "integration-tests/http/__tests__/"+spec
  assert(!universe.has(path), "Duplicate spec "+path)
  universe.set(path, {lane, scope, count: Number(count)})
}
const lanes = new Map()
// Count source-verified native declarations separately from confirmed paired runs.
// A case can occur in several suites. Its upstream location is the stable identity.
const nativeDir = new URL("./native/", import.meta.url)
for (const entry of readdirSync(nativeDir, {withFileTypes:true})) {
  if (!entry.isDirectory()) continue
  const dir = new URL(entry.name + "/", nativeDir)
  const ranges = readdirSync(dir).filter(name => name.endsWith(".ranges.json"))
  if (!ranges.length) continue
  execFileSync(process.execPath, [fileURLToPath(new URL("source-check.mjs", dir)), process.argv[2]])
  for (const name of ranges) {
    for (const [path, line] of JSON.parse(readFileSync(new URL(name, dir), "utf8"))) {
      nativePins.set(path+"#"+line, path)
    }
  }
}
const represented = new Set(allCases.map(([path]) => path))
for (const scope of ["store","admin"]) {
  const specs = files.filter(path => path.split("/")[4] === scope && path.endsWith(".spec.ts"))
  const included = specs.filter(path => represented.has(path))
  console.log(scope, included.length, "of", specs.length, "spec files have selected cases")
  const matches = execFileSync("git",["-C",process.argv[2],"grep","-nE",
    "^[[:space:]]*(it|test)([(]|[.]each[(])",manifest.commit,"--",...specs],
    {encoding:"utf8",maxBuffer:8*1024*1024})
  const declarations = new Set(matches.trimEnd().split("\n").map(line => {
    const [,path,n] = line.split(":",3)
    return path+"#"+n
  }))
  const selected = allCases.filter(([path]) => specs.includes(path))
  const paired = new Set(selected.map(([path,line]) => path+"#"+line))
  const native = [...nativePins].filter(([,path]) => specs.includes(path)).map(([key]) => key)
  for (const key of native) assert(declarations.has(key), "Unknown native declaration "+key)
  const union = new Set([...paired, ...native])
  if (process.argv.includes("--gaps")) {
    for (const key of declarations) {
      if (!union.has(key)) console.log("gap",key)
    }
  }
  console.log(scope, native.length, "distinct native pins,", union.size, "of", declarations.size,
    "unique declarations across paired and native sources (execution not implied)")
  for (const [path,n] of selected) assert(declarations.has(path+"#"+n),path+"#"+n)
  for (const path of specs) {
    const entry = universe.get(path)
    assert(entry, "Unassigned spec "+path)
    assert.equal(entry.scope, scope, path)
    const count = [...declarations].filter(key => key.startsWith(path+"#")).length
    assert.equal(entry.count, count, path)
    if (path.endsWith("/cart/store/cart-translation.spec.ts") || path.endsWith("/product/store/product.spec.ts") || path.endsWith("/order/store/returns.spec.ts")) {
      const missing = [...declarations].filter(key => key.startsWith(path+"#") && !union.has(key))
      assert.deepEqual(missing, [], "Missing Store source cases in "+path)
      console.log(path,count,"declarations represented across both selections")
    }
    const totals = lanes.get(entry.lane) ?? {selected: 0, count: 0}
    totals.count += count
    totals.selected += selected.filter(([file]) => file === path).length
    lanes.set(entry.lane, totals)
    universe.delete(path)
  }
  console.log(scope,selected.length,"of",declarations.size,"literal test declarations selected")

}

assert.equal(universe.size, 0, "Unknown specs: "+[...universe.keys()].join(", "))
for (const [lane, {selected, count}] of [...lanes].sort()) {
  console.log(lane, selected, "of", count, "confirmed declarations")
  if (process.argv.includes("--require-full") && selected !== count) process.exitCode = 1
}

for (const spec of ["payment-collection/store/payment-session-region","fulfillment/admin/fulfillment-provider","stock-location/admin/fulfillment-provider","customer-group/admin/customer-group","store/store/locale","product-variant/store/product-variant","cart/store/delete-line-item-ownership","cart/store/cart-allowed-fields","region/store/region","collection/admin/collection", "collection/store/collection",
  "product-tag/store/product-tag", "product-type/store/product-type",
  "product-category/store/product-category"]) {
  const file = "integration-tests/http/__tests__/"+spec+".spec.ts"
  const expected = sources.get(file).flatMap((line,i) =>
    /^\s*it[.(]/.test(line) ? [i+1] : [])
  const covered = allCases.filter(([path]) => path === file)
    .map(([,line]) => line).sort((a,b) => a-b)
  assert.deepEqual(covered,expected,spec)
  console.log(spec,"verified",covered.length,"test bodies")
}

for (const file of ["index.ts","provider.ts"]) {
  assert.equal(read("pending-auth/"+file),git("integration-tests/http/src/utils/providers/payment-pending-authorization/"+file))
}
for (const file of ["index.ts", "services/manual-fulfillment.ts"]) {
  const path = "fulfillment-manual-calculated/" + file
  assert.equal(read("fulfillment/" + path), git("integration-tests/http/src/utils/providers/" + path))
}

const defaults = git("packages/modules/translation/src/loaders/defaults.ts")
const tags = Array.from(defaults.matchAll(/\{ code: "([^"]+)", name: "([^"]+)" \}/g),
  ([,code,name]) => ({code,name}))
const localeCatalog = read("../admin/migrations/97-98/97_locale_catalog.sql").split("$catalog$")[1]
assert.equal(tags.length,52)
assert.deepEqual(JSON.parse(localeCatalog),tags)
console.log(tags.length,"default locales verified")
