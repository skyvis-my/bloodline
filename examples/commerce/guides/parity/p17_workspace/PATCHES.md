# p17 Consolidated Patches

Ordered, deduplicated proposals for shared-file edits. A serial integrator applies these.
Each patch cites the live code path (market.* functions and Blood handlers), not the
parallel shop.api_* layer in 12_views.sql which is not wired to HTTP routes.

## Patch 1: Exclude 'link' from module listing

**File**: `examples/commerce/native/migration/fixture/migrations/60-69/64_featureinfo.sql`
**Anchor line**: 131-132 (INSERT into market.capabilities for 'link' module)
**Change**: Remove or comment out the 'link' module registration row:

```sql
-- Remove this row from the INSERT at line 131-132:
    ('module','link','Membership and association tables',
        '{market.catalog_links,market.channel_products,market.group_members,market.campaign_promotions}');
```

**Also update**: `examples/commerce/native/admin/ops/features.blood` line 16-18
**Change**: Remove "link" from the expected module list:

```blood
let expected = ["audit","cart","customer","event-bus","file","fulfillment","inventory",
    "notification","order","payment","pricing","product","promotion","region","sales-channel",
    "store","tax","translation","user"]
```

**Reason**: Medusa modules.spec.ts:26 explicitly checks that link modules are NOT listed.
Native includes 'link' which diverges from upstream. The existing test in ops/features.blood
expects 'link' so both the capability registration and the test must change together.

## Patch 2: Allow non-admin personal layout writes

**File**: `examples/commerce/admin/configuration/layoutconfig.blood`
**Anchor line**: 30 (`if !actor.admin { fail admin.db.Error.Denied }`)
**Change**: Relax the admin check to allow any authenticated user for personal (non-default) layout operations:

```blood
// Replace line 30 with:
// Personal layout operations (view, set, clear) are allowed for any authenticated user.
// Default layout writes require admin. The save() function checks is_default in the body.
// For now, allow all authenticated users; the save() function at line 152 handles the
// is_default distinction by writing to different rows.
```

Remove the `if !actor.admin { fail admin.db.Error.Denied }` guard entirely, or move it
inside the save() function to check only when `body->is_default = true`.

**Reason**: Medusa layout-configuration-rbac.spec.ts:58 shows any authenticated user can
write their own personal layout. Native restricts ALL layout operations to admin users,
which is more restrictive than upstream. Declarations #37, #38 are PARTIAL because of this.

## Patch 3: Add ownership check to view configuration show

**File**: `examples/commerce/native/migration/fixture/migrations/60-69/60_viewconfig.sql`
**Anchor line**: 181-193 (market.view_show function)
**Change**: Add actor parameter and ownership check:

```sql
-- Replace the function signature and body:
CREATE FUNCTION market.view_show(t text, actor text, raw text, handle text) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
    named text;
    body jsonb;
    owner text;
BEGIN
    named := market.view_entity(raw);
    IF named IS NULL THEN RETURN 'invalid'; END IF;
    SELECT market.view_record(c), c.actor_id INTO body, owner
        FROM market.view_configurations c
        WHERE c.tenant = t AND c.entity = named AND c.id = handle;
    IF body IS NULL THEN RETURN 'missing'; END IF;
    -- System defaults (actor_id IS NULL) are visible to all tenant users.
    -- Personal views are visible only to their owner.
    IF owner IS NOT NULL AND owner <> actor THEN RETURN 'denied'; END IF;
    RETURN json_build_object('view_configuration', body)::text;
END $$;
```

**Also update**: `examples/commerce/admin/configuration/viewconfig.blood`
**Anchor line**: 128-129 (show function calling market.view_show)
**Change**: Pass actor.subject to market.view_show:

```blood
// Replace lines 128-129:
    let answer = critical.call_result(mut db, actor.tenant, "market", "view_show",
        [borm_db.Value.text(actor.subject), borm_db.Value.text(raw), borm_db.Value.text(handle)])?
```

**Reason**: Medusa view-configurations.spec.ts:213 expects 400 when accessing another
user's view. Native market.view_show has no ownership check -- any tenant user can see
any view configuration. Declaration #14 is PARTIAL because the denial works for non-admin
(via handler-level admin check) but not for cross-user access among admins.

## Patch 4: Wire p17 check functions into study.blood

**File**: `examples/commerce/native/admin/p17_workspace/study.blood`
**Anchor line**: 3-7 (p17_study function body)
**Change**: Add the three check entry functions:

```blood
priv fn p17_study() needs { http.Client } fails { Failure } {
    p17_smoke()?
    p17_sql_policy_study()?
    p17_sql_validate()?
    p17_read_checks()?
    p17_write_checks()?
    p17_deny_checks()?
}
```

**Reason**: The check functions in p17_read_checks.blood, p17_write_checks.blood, and
p17_deny_checks.blood are authored but not called from the study entry point. Wiring them
in exercises the 40+ check functions that verify the COVERED and PARTIAL declarations.

## Summary

| Patch | File | Declarations affected | Priority |
|-------|------|----------------------|----------|
| 1 | 64_featureinfo.sql + ops/features.blood | #53 (link module) | Low -- cosmetic |
| 2 | layoutconfig.blood | #37, #38 (layout auth) | Medium -- auth model |
| 3 | 60_viewconfig.sql + viewconfig.blood | #14 (cross-user view) | Medium -- auth model |
| 4 | study.blood | All (test coverage) | High -- wiring |

Patches 2 and 3 change authorization behavior and may affect other lanes' tests.
Patch 1 changes the module list which ops/features.blood validates.
Patch 4 is lane-local and has no cross-lane impact.
