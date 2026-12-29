## Critical identity integration

The application supplies `verify` in hp/main.blood. It returns a VerifiedPrincipal containing the issuer, opaque subject, an authorized tenant and the posting permission. Use the institution’s verified identity context. Do not copy these values from incoming identity headers, accept a caller-selected role, or pass the original credential to SQL. The generated guard refuses every protected request until configured.

A privileged provisioning process links (tenant, issuer, subject) in hp.identity_bindings to an existing hp.members actor and its canonical principal. Use the exact issuer and subject. Binding rows can expire or be deactivated. PostgreSQL locks the binding and membership in the same transaction as each posting, replay or status read. An actor reassigned to another principal cannot use the stale binding. The HTTP application remains responsible for authenticating the provider claims.

For an upgrade from migrations 1–32, provision the additional NOLOGIN role hp_api before applying migration 33. Create a separate runtime login that inherits hp_api alone, populate the mappings and verify `SELECT hp.api_ready() AND hp.quorum_ready()` after migration 34 as that login before switching traffic. The function checks the new entrypoints and refuses access to the old actor-based posting functions. Keep hp_maker, hp_checker, hp_worker, hp_auditor and schema ownership separate from the API login. Existing receipts remain keyed by tenant, local actor and request key.

## Critical approval policy

Migration 34 keeps one checker and a 24-hour lifetime when no rule exists. The highest version for each tenant and currency controls new approvals. An administrator can install a rule in a disposable database using the following synthetic example.

```sql
INSERT INTO hp.approval_policies
  (tenant, currency, version, threshold, quorum, lifetime_seconds)
VALUES ('example', 'MYR', 1, 100000, 2, 900);
```

Here a transfer at or above 100000 minor units requires two distinct checker principals. Smaller transfers require one. The 900-second lifetime applies to both. Set thresholds and lifetimes through institution-specific review. Policy installation waits for concurrent voting and posting transactions to finish. Keep administrative transactions short.

The separate checker service calls hp.approve through its trusted database role with an authenticated local actor. Never expose an actor argument directly as a public request field. The first valid vote returns pending when another checker is needed. Only approved finalizes the decision. A maker alias or a second vote from the same principal returns denied. Read hp.pending_review for policy_version, required_votes, live_votes and state. The view is informational. Posting rechecks the selected checkers under lock.

Each principal gets one vote per instruction and version. The first expiring selected vote limits the decision lifetime. Expired votes cannot be refreshed in place. A pending instruction can collect votes from other eligible principals or start a fresh round under a higher policy version. A finalized decision is immutable. If it expires or is superseded, reconcile the original instruction and confirm it has not posted before creating any replacement. A changed policy may deny a POST replay. Use the authorized GET status route to reconcile an existing receipt.

The API role cannot install policy or vote. The generated HTTP server exposes posting and status only. No policy is installed by the generator.

