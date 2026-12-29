# Critical framework primitives

[Current enforcement criteria](CRITICAL_NEXT.md) · [Baseline implementation](CRITICAL_IMPLEMENTATION.md)

This is a design review of ten established API frameworks selected for overlapping capabilities across JVM, .NET, Python, Node, PHP and Ruby. “Top ten” here means a shortlist for design relevance. No usage ranking, performance benchmark or security certification is implied. The links describe supported mechanisms. Several require configuration.

## Second review against the generated package

The [registry](../../critical/service/policy/registry.in) now binds the action, grant, receipt namespace and admission lane to the matched operation. A second POST and its status route exercise this design in the [HTTP tests](../../critical/service/tests/http_tests.in) without expanding the public API.

The original C1–C6 design now has an implementation. The table below maps additional documented mechanisms to [the C7–C14 criteria](CRITICAL_NEXT.md). The comparison examines available features, including opt-in features. It does not score vendor defaults.

| Framework and primary source | Additional evidence | Bloodline decision |
|---|---|---|
| [Spring Security method authorization](https://docs.spring.io/spring-security/reference/servlet/authorization/method-security.html) | A service method can have a pre-invocation permission check. | C7 requires an authorized operation at the coordinator boundary. A route label alone cannot permit a write. |
| [ASP.NET Core resource authorization](https://learn.microsoft.com/en-us/aspnet/core/security/authorization/resource-based) | An imperative policy can evaluate an actual resource after loading it. | C8 separates verified claims from current resource state. Apply the latter to receipt disclosure too. |
| [Quarkus permission checks](https://quarkus.io/guides/security-authorize-web-endpoints-reference/) | Inclusive permission checks can require every named permission. | C8 composes tenant membership, action and object scope with AND. Missing policy fails closed. |
| [NestJS validation](https://docs.nestjs.com/application/validation) | A whitelist can be paired with rejection of extra fields. | C12 rejects undeclared fields before binding. Do not silently discard a field that might change command meaning. |
| [Laravel Eloquent](https://laravel.com/php/docs/master/eloquent) | Mass assignment has its own allowed attributes and can silently discard unfillable values. | C12 maintains a separate Borm write allowlist even after request validation. |
| [Ktor request validation](https://ktor.io/docs/server-request-validation.html) | Validation can run for specific received types. | C12 validates every supported decoded type and keeps a separate transport byte limit before decoding. |
| [FastAPI response models](https://fastapi.tiangolo.com/tutorial/response-model/) | The declared output type controls filtering and documentation. | C10 generates public result schemas and wire responses from the same closed variants. |
| [Fastify logging](https://fastify.dev/docs/latest/Reference/Logging/) | Logging can redact sensitive fields independently of serialization. | C10 tests telemetry separately from responses, including framework refusals. |
| [Django REST Framework throttling](https://www.django-rest-framework.org/api-guide/throttling/) | Its documentation describes concurrency limits of non-atomic throttling and the scope of application throttling. | C11 preserves process-local synchronization, adds tenant bounds and specifies behavior when shared quota is unavailable. |
| [Rails optimistic locking](https://guides.rubyonrails.org/active_record_querying.html#optimistic-locking) | A version mismatch signals a stale update. | C9 keeps the Borm version predicate distinct from replay identity and transport validators. |

### What the generator enforces

* [Authorization](../../critical/service/commands/command.in) rejects cookies and ambiguous authorization headers before calling the identity provider. The default hooks deny access. The state pair additionally checks live grants.
* The [coordinator](../../critical/service/commands/atomic.in) owns the Borm transaction. It distinguishes failure to start from loss of a commit acknowledgement. [Receipts](../../critical/service/commands/records.in) compare resource and version under tenant, subject, operation and key. State receipts also compare the versioned boolean descriptor.
* [OpenAPI](../../../examples/critical/profile_contract.in) derives result schemas from the allowed decisions for each action. [Verification](../../critical/contract_check/verify_contract.blood) uses independent fixtures and explicit checks that run in release builds.
* [Admission](../../critical/service/admission.in) checks tenant and principal budgets together. Writes and probes leave capacity for status reads. Limits apply to one process.
* [Delivery](../../critical/service/delivery/delivery.in) checks the remaining lease after claiming a row and fences acknowledgement by generation. Publishers must respect the supplied timeout. Consumers still need deduplication. See [AWS transactional outbox guidance](https://docs.aws.amazon.com/prescriptive-guidance/latest/cloud-design-patterns/transactional-outbox.html).
* [Startup](../../../examples/critical/main.in) checks the [version marker](../../../examples/critical/sql/03_capabilities.sql) and project and receipt reads. The API role needs no audit or outbox read grant.

## Original comparison and C1–C6 rationale

| Framework and primary source | Mechanism worth borrowing | Decision for Critical |
|---|---|---|
| [Spring Security](https://docs.spring.io/spring-security/reference/servlet/authorization/authorize-http-requests.html) | An explicit final deny rule covers unmatched requests in a security chain. | C1 rejects unclassified routes before serving. The entire mounted application must be covered. |
| [ASP.NET Core](https://learn.microsoft.com/en-us/aspnet/core/security/authorization/secure-data?view=aspnetcore-10.0) | A fallback policy protects endpoints without explicit authorization metadata. | C1 always composes the baseline with local policy. Adding a local rule cannot remove the baseline. |
| [Quarkus](https://quarkus.io/guides/security-authorize-web-endpoints-reference/) | Jakarta REST can deny unannotated endpoints by configuration. | C1 makes protection mandatory in the Critical profile. Only an exact reviewed health route may be public initially. |
| [NestJS](https://docs.nestjs.com/recipes/passport) | A global authentication guard can recognize explicit public metadata. | C2 installs one verifier at composition. Do not generate a verifier per handler. |
| [FastAPI](https://fastapi.tiangolo.com/tutorial/dependencies/global-dependencies/) | Application dependencies apply across path operations. | C2 shares a verified request context with the authorizer, quota and persistence layers. |
| [Django REST Framework](https://www.django-rest-framework.org/api-guide/permissions/) | Detail checks do not automatically filter lists or authorize creation. | C2/C3 separate action grants, object scope, collection filtering and create ownership. Never infer access to status from write access. |
| [Laravel](https://laravel.com/php/docs/controllers) | Scoped nested bindings constrain children to their parent. | C3 requires tenant and parent constraints in the Borm operation, including reads. |
| [Rails](https://guides.rubyonrails.org/action_controller_overview.html#strong-parameters) | Strong parameters let applications name permitted inputs before assignment. | C4 keeps server-owned fields outside input types and rejects unknown fields explicitly. |
| [Fastify](https://fastify.dev/docs/latest/Reference/Validation-and-Serialization/) | Response schemas constrain serialized fields. | C4 projects safe successes and faults from declared variants. Keep internal records out of responses. |
| [Ktor](https://api.ktor.io/ktor-server-rate-limit/io.ktor.server.plugins.ratelimit/-rate-limit-provider-config/index.html) | Rate limiting supports request keys and weights. | C5 applies bounded admission before verification and weighted limits after identity is known. |

Three recurring decisions matter most. Route coverage needs a default that survives new mounts. Verified identity needs a separate decision for each action and resource. Any policy visible in documentation needs a corresponding runtime check. These address the object, property, function, resource and inventory risks in the [OWASP API Security Top 10](https://owasp.org/API-Security/editions/2023/en/0x11-t10/). The comparison does not establish that any framework supplies all three automatically.

## Preserve the stronger existing behavior

[Spring transaction management](https://docs.spring.io/spring-framework/reference/data-access/transaction/declarative/annotations.html) makes rollback policy configurable. [Laravel queues](https://laravel.com/docs/12.x/queues#jobs-and-database-transactions) can delay dispatch until commit. Keep Critical's existing single Borm transaction for reservation, change, audit and outbox. An after-commit callback alone leaves a window between commit and durable scheduling. An outbox row proves intent, not delivery. Maintain a separate worker contract with recovery and consumer deduplication.

The current status route takes the original project version in If-Match. [RFC 9110 §13.1.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1) defines that header against the selected representation. For a new API version, use a dedicated command version field when correlating receipts. Reserve If-Match for a resource whose strong validator the client can actually obtain. Preserve existing clients until a documented migration. Apply [no-store](https://www.rfc-editor.org/rfc/rfc9111.html#section-5.2.2.5) to protected results, including failures, and test the wire response separately from logging policy.

## Scope

Minimal retains its HTTP-only dependency graph. The Borm starter retains its existing performance features. Critical remains opt-in and Borm-first. Keep identity provider choice, business permissions, legal retention periods and event destinations application-owned. Keep direct driver access inside the existing Borm runtime boundary. A framework cannot guarantee isolation for arbitrary application code with independent database credentials.
