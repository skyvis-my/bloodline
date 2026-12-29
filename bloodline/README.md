# Framework source map

Start with [the application API](main.blood) and [the route contract](contract.blood). All directories below share the `bloodline` package and its visibility rules.

## Follow a request

| Task | Where to look |
| --- | --- |
| Register and match routes | [Routing](routing/) and [route chains](routing/chains/) |
| Decide who can call a route | [Identity and authorization](security/) and [access rules](security/access/) |
| Protect browser requests | [Sessions, cookies, origins and security policies](security/) |
| Parse a request and send a response | [HTTP](http/), [uploads](http/uploads/) and [responses](http/responses/) |
| Validate parameters and typed input | [Validation](validation/) |
| Describe endpoints and schemas | [Contracts](contracts/) |

## Run the application

| Task | Where to look |
| --- | --- |
| Manage listeners and shutdown | [Runtime](runtime/), [admission limits](runtime/limits/) and [concurrency](runtime/concurrency/) |
| Inspect metrics and traces | [Observability](observability/) |
| Exercise requests in process | [Testing](testing/) |
| Evaluate validators and negotiate encodings | [Conditional requests](http/conditional.blood) and [negotiation](http/negotiation.blood) |
| Handle mutations, revisions and workflows | [Commands](commands/) |
| Install storage, job queues or Redis | [Extensions](../extensions/) |

Keep tests beside the behavior they exercise. Around ten files, check whether a distinct responsibility has emerged. Split only when the new directory name helps someone find the code.

The starter generator copies Blood sources recursively. Use a separate package for an independent dependency or capability boundary. See the [application guide](../guides/DX_WORKFLOWS.md) for generated REST apps.
