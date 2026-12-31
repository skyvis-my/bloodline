// Payment provider discovery: which providers the storefront and back office advertise.
// Derived from the native handlers, because there is no pinned cases module for listing.
//   shop.provider_list -> {payment_providers, count}  native/sql/63_regions.sql:114-120
//   rows are the reg_us links, aliased, whitelist offline/pp_system_default/pp_external
//                                                       native/sql/63_regions.sql:63-74
//   GET /admin/payments/payment-providers delegates to the same function
//                                            native/admin/orders/41_refunds.sql:186-190
//                                            native/sql/91_admin.sql:219
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {expect} from "expect"
import {nativePayments, refusalMessage} from "./fixture.mjs"

const fixture = await nativePayments()
const {api, storeHeaders, adminHeaders, regionWithoutProvider, createPaymentCollection} = fixture

const storeList = async headers => (await api.get("/store/payment-providers", headers)).data
const adminList = async () => (await api.get("/admin/payments/payment-providers", adminHeaders)).data
const ids = doc => doc.payment_providers.map(row => row.id)

describe("native payment provider discovery", () => {
  it("advertises the storefront alias for the default provider", async () => {
    const {data} = await api.get("/store/payment-providers", storeHeaders)
    assert.ok(Array.isArray(data.payment_providers))
    assert.equal(data.count, data.payment_providers.length)
    // reg_us links only pp_system_default (native/sql/63_regions.sql:11-12) and the
    // store listing rewrites it to the storefront alias (native/sql/63_regions.sql:67).
    expect(ids(data)).toEqual(["offline"])
    expect(data.payment_providers).toEqual([expect.objectContaining({id: "offline"})])
  })

  it("advertises the same installed set to the back office", async () => {
    const store = await storeList(storeHeaders)
    const admin = await adminList()
    assert.equal(admin.count, admin.payment_providers.length)
    // Route 542 is shop.provider_list by delegation, so both surfaces see one set.
    expect(ids(admin)).toEqual(ids(store))
    expect(admin.count).toEqual(store.count)
    // pp_pending-auth_pending-auth is seeded as a provider row (native/admin/pricing/stores.sql:257-259)
    // but sits outside the discovery whitelist (native/sql/63_regions.sql:72) and this profile links it
    // to no region, so neither listing can report it.
    expect(ids(admin)).not.toContain("pp_pending-auth_pending-auth")
  })

  it("keeps discovery available for a region that enables no provider", async () => {
    const before = await storeList(storeHeaders)
    // Quoted without a destination: a created region carries no country rows, so the storefront quote
    // would refuse it. Only the read half is exercised here; the session refusal for this region is
    // asserted in session-switch.test.mjs.
    const {paymentCollection} = await createPaymentCollection(regionWithoutProvider.id, {quote: false})
    assert.ok(paymentCollection?.id)
    const after = await storeList(storeHeaders)
    // shop.provider_list takes no region argument, so listing never depends on
    // enablement the way session creation does (native/sql/63_regions.sql:114-117).
    expect(after).toEqual(before)
  })

  it("separates storefront aliases from the canonical region provider IDs", async () => {
    const discovered = ids(await storeList(storeHeaders))
    // The region expansion passes aliases=false and reports the canonical ID
    // (native/sql/63_regions.sql:81, storefront check at native/http/discovery.blood:70-76).
    const expansion = "/store/regions/reg_us?fields=*payment_providers"
    const {region} = (await api.get(expansion, storeHeaders)).data
    expect(region.payment_providers.map(row => row.id)).toEqual(["pp_system_default"])
    expect(discovered).not.toContain("pp_system_default")
  })

  it("refuses discovery for anonymous and shopper identities", async () => {
    const anonymous = await api.get("/store/payment-providers").catch(error => error)
    // /store/payment-providers is not one of the credential-exempt patterns
    // (admin/server.blood:310-318), so a missing bearer is denied before the handler.
    assert.equal(anonymous.response?.status, 403)
    assert.equal(anonymous.response.data.message, refusalMessage(403))
    const stranger = await api.get("/store/payment-providers",
      {headers: {Authorization: "Bearer unknown"}}).catch(error => error)
    assert.equal(stranger.response?.status, 403)
    // A shopper token reaches the admin listing but fails the admin policy
    // (admin/admission.blood:38, asserted at native/admin/orders/refunds.blood:38).
    const shopper = await api.get("/admin/payments/payment-providers", storeHeaders).catch(error => error)
    assert.equal(shopper.response?.status, 403)
  })
})
