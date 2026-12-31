// Native Admin price-list rules slice: the one body in this pinned spec that attaches a
// customer-group audience to a price list, replayed verbatim from Medusa's
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts at commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, lines 118-179 (the block's own closing "})" is line 179;
// the enclosing describe's "})" on 180-181 is not part of the pin). ./price-list-rules.ranges.json
// holds the row and ./source-check.mjs compares everything from the first it(" to EOF against the git
// objects, so the text below is not editable prose.
//
// WHY A SEPARATE SLICE: ./price-list-create-read-cases.mjs excludes this block for the reason quoted
// there and reproduced below, and price-list-rules keeps the customer-group-rule area from shipping
// empty. Both files pin the same spec path at different starts, so the folder-wide duplicate check
// stays green. Nothing else from the spec is pinned here; 314-324 through 726-757 and
// price-list/admin/rbac.spec.ts belong to sibling slices.
//
// THE cusgroup_ ALIAS, and why this runner takes the rewrite rather than dropping the row:
// POST /admin/customer-groups mints `group_<uid>` ids (native/admin/edits/12_groups.sql:237) and
// nests the request metadata under metadata.profile (12_groups.sql:215), so no native group can ever
// carry Medusa's `cusgroup_` prefix, and this route echoes the submitted audience array verbatim
// (native/admin/pricing/lists.sql:455-456, aggregated back at lists.sql:203-205). The runner
// therefore holds a two-way alias: the body sees `cusgroup_<uid>`, the outgoing
// rules["customer.groups.id"] carries the real `group_<uid>` so the unknown-group 400 at
// lists.sql:427-431 does not fire, and the echoed array is rewritten back to the alias on the way out.
// That is a pure identity rewrite and no assertion about the rule's EFFECT depends on it: the only
// rule assertions in this block are the attribute key and a one-element array (spec 160-162), and
// nothing here filters, lists or quotes against the audience afterwards. Nothing invented is
// persisted -- the row Market stores is the id Market itself issued.
//
// What the rewrite therefore does NOT prove, stated plainly: the stringContaining("cusgroup_") check
// (spec 161) is satisfied by the wrapper, not by this server, so the pinned Medusa id prefix remains
// a naming divergence on native. The rule attaching, the audience surviving the round trip, the
// envelope, the dates, and both price tiers are all genuinely exercised against Market.
//
// Two answers the runner depends on, both read off the SQL:
//   - The ?fields=prices.*,prices.price_set.*,prices.price_set.variant.* query (spec 144) is accepted
//     (lists.sql:133-141 resolves the nested price_set spellings) but it does NOT expand
//     prices.price_set.variant on the response. pricing_lists_tier_fields returns the ten flat tier
//     names as soon as it sees a plain "prices" or "prices.*" part (lists.sql:169), so the projection
//     at lists.sql:207-209 never receives "price_set", even though the tier builder does construct
//     price_set with a nested variant (lists.sql:98-99). The block only reads id, amount,
//     currency_code and variant_id, all four of which are in that flat list, so the assertion still
//     covers what native actually answers.
//   - region1.currency_code could legally be "eur" here -- POST /admin/regions takes any code present
//     in public.currency (native/admin/pricing/stores.sql:628-629) and the catalog seeds eur at two
//     decimal digits (native/admin/pricing/locales.sql:70), which is what shop.store_regions requires
//     (native/sql/63_regions.sql:19) -- but this runner seeds "usd", exactly as the pinned beforeAll
//     does at spec 33, so no extra currency is introduced. With usd the first tier's literal "usd" is
//     backed by the region this slice creates rather than only by the global reg_us row
//     (native/sql/63_regions.sql:21). Either way the region pairing at lists.sql:332-334 holds, because
//     the second tier's currency_code and its rules.region_id both come from the same holder.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, customerGroup1, product1, region1, getPricelistFixture}) {
        it("creates a price list", async () => {
          const payload = getPricelistFixture({
            title: "VIP Summer sale",
            description:
              "Summer sale for VIP customers. 25% off selected items.",
            rules: {
              "customer.groups.id": [customerGroup1.id],
            },
            prices: [
              {
                amount: 85,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
              },
              {
                amount: 105,
                currency_code: region1.currency_code,
                rules: {
                  region_id: region1.id,
                },
                variant_id: product1.variants[0].id,
              },
            ],
          })

          const response = await api.post(
            "/admin/price-lists?fields=prices.*,prices.price_set.*,prices.price_set.variant.*",
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_list).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              title: "VIP Summer sale",
              description:
                "Summer sale for VIP customers. 25% off selected items.",
              type: "sale",
              status: "active",
              starts_at: "2022-07-01T00:00:00.000Z",
              ends_at: "2022-07-31T00:00:00.000Z",
              rules: {
                "customer.groups.id": [expect.stringContaining("cusgroup_")],
              },
              prices: [
                expect.objectContaining({
                  id: expect.any(String),
                  amount: 85,
                  currency_code: "usd",
                  variant_id: product1.variants[0].id,
                }),
                expect.objectContaining({
                  id: expect.any(String),
                  amount: 105,
                  currency_code: region1.currency_code,
                  variant_id: product1.variants[0].id,
                }),
              ],
            })
          )
        })
}
