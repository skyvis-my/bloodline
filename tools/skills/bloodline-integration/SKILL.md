---
name: bloodline-integration
description: Add, upgrade or troubleshoot Bloodline as a library in an existing Blood workspace. Use for vendored snapshots, package dependencies, capability grants, lockfiles, HTTP service wiring and migration from older APIs.
---

# Integrate Bloodline into an existing application

Keep the host application's workspace, package name, entry point and service ownership. Use `$bloodline` to scaffold a new project and `$bloodline-local` for framework development.

## Identify both sides

Work from the consumer root. Inspect its workspace.blood, application package.blood, package.lock, active toolchain and existing HTTP entry point. Run baseline tests when possible. Locate the intended Bloodline source via the project's existing dependency, a supplied checkout or the checkout containing this skill under tools/skills/. Verify the source contains bloodline/package.blood, examples/sample/package.blood and workspace.blood. Record its revision and local changes. Respect the project's chosen version.

## Check the host boundary

When adopting route limits, derive admission from the final mounted application. Reorder two routes in a test and confirm the capped operation still refuses excess work while its sibling succeeds. Verify audit delivery with the host sink. See [mounted policies](../../../guides/ROUTE_POLICIES.md).

For [cursor lists](../../../extensions/borm/WORKLOADS.md), share a dedicated random cursor key of at least 32 bytes across serving instances. Authorize every continuation. Verify that a token issued on one instance works on another with the same identity and query. Keep sensitive values out of readable sort keys.

## Wire the dependency

1. Follow the consumer's existing dependency convention. For the local snapshot layout, copy the source checkout's `bloodline/` tree recursively, including the nested source directories, into a free workspace member path and retain the MIT license and attribution. On upgrade, compare the existing snapshot with its baseline and merge local modifications deliberately. Never overwrite the host workspace with a starter.
   Keep `auth/`, `routing/`, `http/`, `validation/`, `runtime/` and `observability/` inside the same package. A top-level `*.blood` glob drops required definitions.
2. Add the library path to workspace members once. Merge the grants from the matching source workspace by dependency path, preserving unrelated grants. Review capability changes with the host's policy.
3. Merge the http and bloodline dependency declarations from the matching examples/sample/package.blood into the application manifest. For a snapshot, bloodline resolves locally and http uses the Blood registry. Keep the library's own transitive dependencies in its manifest.
4. Run `blood pkg lock` for changed manifests, review the lockfile diff, then run `blood pkg fetch`. Inspect `blood map --sig 'bloodline.*'` before adapting examples. For older APIs compare the source README migration section with the installed signatures.

## Reuse the application's Borm setup

Check the manifest and the active database adapter before copying an example. The PostgreSQL starter uses `bf_select`, `bloodline_borm.read` and `bf_transactions.transaction`. Extend its typed projection and bound filters inside the existing transaction scope. Critical services using `bf_pg_tx` have a different connection and transaction API. Keep one transaction owner and reuse the adapter already present.

For a comparison project, `bloodline-cli new inventory --starter borm --db postgres` fetches released packages through the generated lockfile. The separate `--with-borm` workflow copies local Borm sources. Preserve the consumer's chosen dependency model. Verify that the tenant comes from authenticated context and that two tenants with the same resource ID see only their own data.

## Connect and prove a route

Follow examples/sample/payload.blood for a single public group and examples/sample/main.blood for typed composition. Reuse the host listener. Put handlers, validation and registration with the owning feature. Provide the application's backend, or bloodline.Unconfigured when there are no service routes. For protected routes use a typed verifier and keep test identities out of live wiring.

Run `blood test`, `blood check`, `blood lint` and `blood build <application-entry>` from the consumer root. Exercise the normal host entry point and verify an existing route alongside the new one. Check allowed and denied requests for protected operations. If the app exports Bloodline inventory and contracts, run the source checkout's absolute bloodline-cli path from the consumer root with `routes`, `openapi` and `policy check`. Review any new public access explicitly.

Report the source revision, dependency and grant changes, runtime evidence and remaining migration work.
