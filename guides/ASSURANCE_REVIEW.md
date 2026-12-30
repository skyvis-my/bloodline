# Review a signed release

An API owner can start with an application and an empty review. No sample
decisions carry over. Use a trusted checkout, Blood 0.0.26, OpenSSL and keys
for the intended environment. Keep the private key in the trusted build job.
The reviewer only needs the public key from an independent trusted source.

## Build job

Run at the root of a generated application. Set `cli` to the absolute path of
`bloodline-cli`. Create the candidate outside the source tree or in the ignored
`bin` directory. Use a build job trusted to execute the application and runners.

```sh
blood pkg fetch
mkdir -p bin
blood build api.main --release -o bin/api
"$cli" evidence collect --artifact bin/api --sign-key "$signing_key"
```

Collecting preserves failures and missing results. An unconfigured starter
has no real authorization runner. Keep it blocked until its identities, cases
and side effects are verified. See [authorization tests](ASSURANCE_AUTHORIZATION.md)
and the [release gate](ASSURANCE.md#release-gate).

## Reviewer

Use the matching source, compiler, candidate, public key and complete
`.bloodline-evidence` package. Verification defaults to a 24-hour lifetime.
The directory for a new review must be unused, with an existing parent,
inside `.bloodline-evidence` or outside the workspace.

```sh
"$cli" evidence export --artifact bin/api --public-key "$trusted_key" \
  --init-review .bloodline-evidence/team-review
"$cli" evidence export --artifact bin/api --public-key "$trusted_key" \
  --review-dir .bloodline-evidence/team-review
```

The first command writes a questionnaire, a scope file and ten editable JSON
files. The second prints the current assessment. All 22 items start pending.
Running initialization again will leave existing work intact.

1. Read `questionnaire.md`. Identify the release, environment, review period,
   material data and accountable owners. Check the relevant signed attachments.
2. Enter the actual reviewer in `scope.json` under `reviewer` and the assessment
   date under `assessed_on`. Keep both SHA-256 values unchanged.
3. In the relevant profile file, keep the ID, prompt and row order. Fill in
   `assessment` with observations and rationale, `remaining` with limits or
   outstanding work, and `evidence` with the filenames listed in the signed
   manifest. A reference to a nearby check can explain why a claim is
   unverified. Keep personal data and credentials out of notes.
4. Choose a finding. Use `supported` only for the precise scope demonstrated,
   `partial` for a measured subset and `unverified` when the evidence does
   not establish the claim. Leave unexamined rows `pending` with empty fields.
5. Export again. Save the Markdown and JSON together in the controlled review
   record. Record any external evidence references, named owners, due dates,
   exclusions, approvals and signatures through the organization's approval
   process. A reviewer note cannot override a failed technical check.

For example, an assessor might record this finding for a run where the
deployment target was a disposable local server. Keep the generated prompt.

```json
{
  "id": "iso27001.2",
  "prompt": "**Change management** (Change manager) — Reconcile the deployed version with the approved change and rollback record.",
  "finding": "partial",
  "evidence": ["deployment.json", "identity.json"],
  "assessment": "The staged binary matched the candidate. The local rollback restored the recorded baseline.",
  "remaining": "The change manager still needs to reconcile the production target with the approved change."
}
```

The CLI checks the signed manifest, attachments, artifact and source identity
before rendering. It rejects a changed questionnaire, stale scope, duplicate
or missing decision, unknown attachment and unsupported finding. Findings are
reviewer-authored. The release signature does not authenticate review notes.
If the candidate changes, archive the prior review and initialize a new one.

## Before release

Run `evidence verify` with the release job's required checks and inspect its exit
code. A successful export means the review could be rendered. It does not
establish that all requirements passed or that an independent authority
approved the release. Keep unresolved risks with the appropriate decision maker.
