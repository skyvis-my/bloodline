# Sample qualification scope

Run [the qualification script](../guides/ASSURANCE.md#qualify-the-repository-sample)
from the framework checkout. The script targets the locked sample. It never
enables the demo verifier on the release listener.

| Check | What runs | Limit |
| --- | --- | --- |
| Authorization | The [order fixture](../examples/sample/assurance.blood) dispatches five requests through the shared order route. The owner receives the expected order. Anonymous, wrong permission, wrong resource and permission service failure requests must receive denial responses without protected fields. | The fixture injects identities. The release listener denies access by default. No external identity service is qualified. |
| Privacy | The candidate receives a marked draft with an extra field, two follow-up reads, a denied request, a missing route and an invalid draft. Access records must correlate with responses and omit the marker. | Only observable nonretention in a stateless API. This cannot establish erasure from memory, backups or a persistent store. |
| Quality | Three rounds of 40 sequential loopback requests alternate between the home and public user routes. The slowest round's nearest-rank p95 must be at most 50 ms. Four additional cases check public responses and guarded denials. | This local smoke threshold is a test assumption. Establish a production service objective and workload separately. |
| Deployment | An isolated local switch stages a distinct development baseline, the actual candidate and the restored baseline. The runner checks executable digests, listener ownership and HTTP behavior. | No shared environment is modified. Use the actual prior release and production routing for a live rollback assessment. |
| Tenant isolation | The [Process fixture](../examples/sample/isolation_assurance.blood) exercises both tenant directions and checks values and revisions after denied writes. | In-memory component. No HTTP identity or database isolation claim. |
| Controls | A disposable PostgreSQL server runs transfer binding, roles, limits, expiry, rollback and concurrent consumption scenarios. | Independent database controls. The sample API does not implement these transfers. |
| Recovery | A disposable PostgreSQL ledger runs concurrent posting, crash restart, synchronous promotion and backup restore. The maximum recovery phase must meet the local five-minute budget with zero lost acknowledged entries. | Single host. Host loss, network partition, post-backup writes and application HTTP recovery are untested. |

The remaining checks cover the reviewed public operations, strict contracts,
uncached workspace tests, declared Blood dependencies, candidate hash and
detached signature. The manifest binds the observed inputs. Independent review
is still required for release authority, operational scope and the completeness
of each standards mapping.

## Scope-sensitive verification

Use the same artifact and independently trusted public key. This example
requires all configured sample checks and rejects missing authorizations.

```sh
./bloodline-cli evidence verify --artifact bin/assurance-sample \
  --public-key "$trusted_public_key" \
  --require artifact,signature,policy,contracts,tests,sbom,authorization,privacy,quality,deployment,component.isolation,component.controls,component.recovery
```

The component prefixes matter. Requiring `isolation` instead of
`component.isolation` rejects the component evidence. Use an application runner
that exercises your own storage and identity boundary before requiring
application-level isolation.
