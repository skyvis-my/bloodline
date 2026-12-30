# Collect evidence for an application review

Use Blood 0.0.26 and a trusted Bloodline checkout. Run from a generated
application or the framework workspace. This CLI adds no server dependency.
Collection runs application code, including tests and any configured runners.
Use isolated test targets. Keep release signing keys out of untrusted jobs.

## Qualify the repository sample

From the framework root, use a matching OpenSSL signing key and independently
trusted public key. Supply absolute paths outside the checkout. The script
builds the locked release, collects fresh results, signs and verifies the
manifest, enforces all thirteen checks, and prints the combined review.
It needs Blood 0.0.26, OpenSSL, Git, lsof, the local PostgreSQL server and
client tools on PATH, and port 18481 free on loopback. Run as a non-root user.
Use a separate local test key for a rehearsal. A test key establishes no
organizational approval.

```sh
sh tests/assurance/qualify.sh "$private_key" "$trusted_public_key" > "$review_dir/review.md"
```

The [sample measurements](../assurance/README.md) distinguish an application
fixture, a release binary, and three components. Keep a copy of the review
with the matching package. A change in the checkout, including other edits
during collection, invalidates qualification. Run from an isolated checkout
when several people are working on the same tree.

## First run

Set `cli` to the absolute path of the checkout's `bloodline-cli`.

```sh
blood pkg fetch
"$cli" evidence init
"$cli" evidence collect
"$cli" evidence verify
"$cli" evidence export --profile asvs
```

`init` prints a JSON test plan to stdout without changing the reviewed
public routes. Put your reviewed method and path pairs in
`assurance/public.txt` when the default allowlist does not fit. Review the
[policy rules](../tools/policy.blood) and keep approvals in source control.
The default starter permits only `GET /health` publicly. The sample uses
[its own reviewed list](../tests/public-allowlist.txt). A plan needs at least
one guarded operation. Review applications with only public operations separately.
The sample CLI automatically supplies its reviewed list to strict checking.
Use `check --strict --allowlist FILE` to check another explicit list.
Each approval must match an operation marked public, including health routes.
An unlisted public operation, missing marker or stale approval fails review.

`collect` replaces the previous local package in `.bloodline-evidence/`.
Reserve that directory for the CLI, ignore it in Git, and archive each package
before collecting again. Keep generated exports outside the measured source
tree. A successful collection can contain failed checks. Inspect
`report.json` or use `check` to enforce a gate. Workspace tests run without
the verdict cache. A failed, skipped, cached, refused, omitted, empty or
inconsistent test run cannot pass. Contract warnings count as failures under
strict review, even when all public routes were reviewed.

The [authorization plan](ASSURANCE_AUTHORIZATION.md) exercises five scenarios
per guarded operation. Supply `assurance/authorization.blood`, or use
`api/authorization.blood` with entry point `api.authorization.main` for code
that must import the application. The standalone file takes precedence. The
[REST starter example](../examples/assurance/README.md) demonstrates how to
report missing scenarios honestly. Each [optional runner](ASSURANCE_RUNNERS.md)
is invoked when its file exists. Only supply runners that can safely execute
every time the package is collected.

## Release gate

Build the candidate once. This example uses a generated API, independently
provisioned keys and a release job trusted to run all application code.
Supply keys by path from outside the workspace. OpenSSL must be on PATH.
Use the same artifact for all three commands.

```sh
blood build api.main --release -o "$candidate"
"$cli" evidence check --artifact "$candidate" --sign-key "$private_key" \
  --require artifact,signature,isolation,privacy
"$cli" evidence verify --artifact "$candidate" --public-key "$trusted_public_key" --max-age 3600
"$cli" evidence export --artifact "$candidate" --public-key "$trusted_public_key" \
  --profile all > "$review_dir/review.md"
```

`check` collects fresh evidence. Exit 1 means a failed check, missing
authorization coverage, or a missing required check. Policy, contracts, SBOM
and tests always run. Add optional check IDs to `--require` according to the
release policy. Valid optional IDs are `artifact`, `signature`, `controls`,
`privacy`, `isolation`, `recovery`, `quality` and `deployment`.
A configured runner that fails always blocks the check. Exit 2 indicates
usage, collection, integrity or verification errors. Never promote based on
the presence of a file or signature. A signature can cover a failed report.

Use the same `--require` list on `verify` to reapply the gate to the saved
results. Plain `verify` checks integrity and freshness only. A component-only
check requires the explicit `component.` prefix. For example,
`component.recovery` cannot satisfy an application-level `recovery` requirement.

## What verification establishes

The `bloodline-evidence/1` manifest contains a Unix collection time, named
check results, and SHA-256 digests of its JSON attachments. Optional
`report.sig` authenticates the exact manifest bytes using OpenSSL SHA-256
detached signatures. Always supply an independently trusted public key when
a signature is required. Unsigned local integrity checks cannot authenticate
the producer. An unsigned package and its manifest could be replaced together.

`verify` and `export` check the local source, toolchain version, artifact,
attachment digests, report structure and age (24 hours by default). They do
not rerun the workload. Verify against the same inputs in a trusted checkout.
The identity includes Git revision, dirty state, tracked and unignored files
or a non-Git file walk. Git-less workspaces report unknown revision and dirty
state. Build/cache directories, evidence output and the supplied artifact are
excluded from the source digest. Symlinks contribute link text. Account for
external inputs and ignored configuration separately. The artifact digest
binds the supplied file to the report. Establish the build process and live
deployment independently. The CycloneDX inventory covers Blood workspace
members and lockfile dependencies. It records declared hashes and excludes
OS packages, compilers, external services and non-Blood dependencies.

Archive the manifest, listed attachments and signature together. Restrict
access because route names, local paths, dependency metadata and operational
metrics can be sensitive. Review runner implementations, fixtures, workload
budgets, environment identity and log retention. The collector trusts the
application's measurements and cannot prove their truth from JSON.

## Choose a review

[Start a blank review for a signed release](ASSURANCE_REVIEW.md). The reviewer can record findings incrementally without changing the signed evidence.

`export --profile` accepts `asvs`, `ssdf`, `iso27001`, `soc2`, `financial`,
`payments`, `healthcare`, `quality`, `privacy`, `continuity` or `all`.
These are selected review prompts with suggested owners. Each row links one
technical result to a question for the reviewer. A passing check covers only
the stated measurement. Profiles do not implement a complete standard or
issue a certification. Record manual decisions, scope exclusions and
organizational evidence in the audit record. A profile selection does not
change the release gate.

For the local banking example, `sh tests/financial.sh` also checks the
[recovery report](../tools/assurance/recovery.blood) for fencing, recovery
durations and acknowledged entries. Use `--max-restore-ms` and
`--max-promotion-ms` to tighten the local limits. This single-host exercise
does not establish recovery of a production deployment.
