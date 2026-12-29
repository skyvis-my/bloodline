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

## Load typed settings before listening

Use [EnvConfig](runtime/env.blood) inside a startup function. Keep the candidate
struct local until `finish` succeeds. Field readers collect failures and can
return placeholders while building it. Propagate the error before opening a
listener or handing settings to a service.

```blood
priv struct Config {
    port: u16,
    debug: bool,
    stage: str,
    secret: str,
}

priv fn config() -> Config needs { std.sys.Env } fails { std.sys.IoError } {
    let env = bloodline.EnvConfig.new()
    let settings = Config {
        port: env.port("PORT", .Some("8080")),
        debug: env.flag("DEBUG", .Some("false")),
        stage: env.one_of("STAGE", .None, ["dev", "prod"]),
        secret: env.text("API_SECRET", .None, 32, 128),
    }
    bloodline.EnvConfig.finish<Config>(move env, move settings)?
}
```

Call `let settings = config()?` once under `std.sys.Host`. Pass only the
needed fields to each layer, as in [webhooks](../examples/extensions/individual/webhooks/main.blood)
and [Redis](../examples/extensions/individual/redis-cache/main.blood).
The linear reader reports all failures in one invalid I/O error. Its path
contains field names and diagnostics. Keep names constant and never log the
settings struct. Secret fields are ordinary strings.

- `.None` requires a value. `.Some(default)` validates the default only when
  the variable is absent. Empty strings are present. Invalid UTF-8 fails.
- `optional` returns an optional string. `text` checks inclusive byte limits.
  `checked` takes a custom `fn(str) -> bool`.
- `flag` accepts exactly `true` or `false`. `uint` uses Blood's unsigned
  decimal parser with inclusive bounds. `port` requires 1 through 65535.
- `url` and `optional_url` require an allowed lowercase scheme followed by
  `://` and a parsed host. They return the original string. Check service
  connectivity and provider-specific URL restrictions separately.

### Regex validation

Add `Dep { name: "regex", source: .Blood }` to the application's dependencies
and run `blood pkg lock` and `blood pkg fetch`. Core has no regex dependency.
Supply this adapter and read a field with
`env.regex("TENANT", .None, "dev|org-[0-9]+", matches)`.

```blood
priv fn matches(pattern: str, value: str) -> Option<bool> {
    let matcher = regex.Matcher.compile(pattern, regex.CompileOptions {}) ?? return .None
    .Some(matcher.matches(value))
}
```

Use a trusted pattern. Core wraps it in `\A(?:…)\z` so every alternative
must match the entire value. The adapter compiles once per field read at
startup. A refused pattern and a mismatched value give distinct errors.
To exercise [the regex test](../tests/runtime/env_regex.in), copy it to
`api/env_tests.blood` in a generated minimal app with the dependency above
and run `blood test api/env_tests.blood`.

## Reuse the commerce patterns

- Use [service_operation](main.blood) when a backend needs stable operation IDs. Guards and preparation see the router slot. Only the backend receives the operation ID in `route_id`. Use `service_operations()` to check the IDs against your policy inventory before mounting. Ordinary `service_route` calls keep their slot.
- Use [decode](validation/checked_body.blood) for a byte slice that already passed the HTTP media and size checks. A Shape validates the input before model defaults apply. Text widths count Unicode code points. Check byte limits separately when storage requires them. For custom parsers, `exact_object` checks object type and member count only. The parser must check names and values.
- Use [count_body](validation/count_body.blood) for a body that names one member carrying an unsigned count. The name is compared after unescaping, only the plain decimal integer the wire spelled is taken, and a body that stops being JSON after the value is refused. The window and anything the number means stay the caller's checks.
- Use [batch_lanes](validation/batch.blood) to read a create, update and delete body. It checks the object, the three arrays and the total number of items against the caller's limit, and reports whether only the create lane arrived when that is allowed. The caller checks every item.
- Use [partial_batch](validation/batch.blood) on an already parsed document when a body may name only some lanes. A lane it does not name reads back as an empty array, `side_limit` bounds each lane that is written and `total_limit` the whole ask, and `allow_empty` says whether an ask of nothing at all counts. A body naming no lane is refused, so the caller decides what one means, and every item stays the caller's check.
- Use [JsonMap](validation/json_map.blood) for a JSON object whose members the caller chooses. `count` bounds the members, `bytes` bounds the text they encode to and `holds` adds an optional key and value rule. Duplicate members are refused, the values stay arbitrary without a rule, and a passed map returns the encoded text that was measured.
- Use [duplicate_index](validation/duplicate_index.blood) when a collection the caller sends has to stand for distinct members. It answers with the zero-based position of the first member that repeats an earlier one, so a caller can name the offending item, and with no position when every member stands alone. Equal members are gathered from a sorted copy, and the caller keeps the order it sent.
- The [identifier helpers](validation/identifiers.blood) accept lowercase ASCII letters, digits, hyphens and underscores up to a caller-supplied byte limit. `identifier` requires an alphanumeric first byte. `identifier_part` permits leading separators but rejects a single hyphen or underscore. `identifier_token` permits either alone. All three reject empty strings.
- Use [expect_text and expect_uint](testing/json_checks.blood) to compare a top-level member of an already parsed JSON value. Missing members and type mismatches return false. Use `Reply.expect_json` for nested paths in in-process tests.
