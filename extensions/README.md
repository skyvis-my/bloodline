# Bloodline extensions

Extensions include twelve optional source modules and two workspace packages. New applications start with none enabled. Run `bloodline-cli extensions list` in the application workspace to see its installed modules.

| Task | Extensions |
| --- | --- |
| Add PostgreSQL persistence | [Borm](borm/README.md) |
| Handle transactional commands and recovery | [Critical](critical/README.md) |
| Sign in and manage sessions | [Auth](auth/README.md) |
| Handle traffic from a trusted proxy | [Proxy](trusted-proxy/) |
| Automatically tag or compress responses | [Cache](response-cache/), [compression](compression/) |
| Measure requests and control usage | [Observability](instrumentation/), [weighted quota](weighted-quota/) |
| Cache application data | [Redis and tiered cache](redis-cache/) |
| Persist uploads or inspect images | [File storage](file-storage/) and [image validation](image-validation/) |
| Queue background work | [Jobs](jobs/) |
| Track delivery and retries | [Receipts](receipts/), [webhooks](webhooks/) |

Use `bloodline-cli new inventory --with borm` for a database starter or
`bloodline-cli new shop --with critical` for a command service. Critical includes
Borm, receipts and weighted quota. Both starters require the pinned Borm checkout.

In a standard API workspace, `bloodline-cli extensions enable critical` adds
the packages without rewriting routes. Run `blood pkg fetch` after changing
packages. The CLI checks the starter manifests and lockfile before replacing
them and refuses to remove edited packages. Disable Critical before removing
its dependencies. Dedicated database starters keep their profile packages.

Use `bloodline-cli extensions enable receipts webhooks` to install webhooks with its required receipts module. Remove references in your application before running `bloodline-cli extensions disable webhooks receipts`.

See the [installation and dependency guide](../guides/BUSINESS.md#optional-extensions) for starter flags, database setup and dependency requirements.
