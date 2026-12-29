# Framework source layout

The workspace exposes one `bloodline` package. Source directories organize related implementation and tests without changing the namespace, grants, package lock or application imports. The package root contains the shared application types, facade, contract and OpenAPI implementation.

| Directory | Responsibility |
| --- | --- |
| [auth](auth/) | Identity, access decisions and response protection |
| [routing](routing/) | Route chains, feature composition, groups and dispatch |
| [http](http/) | Headers, downloads, multipart parsing and streaming |
| [validation](validation/) | Extraction, fields, strict registration and typed routes |
| [runtime](runtime/) | Connection limits, backpressure, timeouts and draining |
| [observability](observability/) | Metrics, timing, trace propagation and observation |

Keep feature-specific implementation and tests together. Use the shared types in the package root for cross-cutting contracts. Directories share package visibility. The compiler enforces dependencies between packages, so use a separate workspace member when a component needs an independent dependency or capability boundary.

The starter generator copies Blood sources recursively. Optional add-ons remain opt-in. The [application guide](../guides/DX_WORKFLOWS.md) shows the feature layout in a generated REST app.
