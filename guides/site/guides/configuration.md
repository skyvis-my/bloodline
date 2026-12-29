# Startup configuration

Read environment variables once, before opening a pool or listening for requests. Bloodline Core’s `EnvConfig` checks each field and collects errors. Your application chooses the struct and passes each service only the fields it needs.

## Change the listener port

From a [generated REST workspace](start.md), start the API on port 19080.

```sh
HP_PORT=19080 blood run api.main
```

In another terminal, run `curl -i http://127.0.0.1:19080/health`. Expect HTTP 200 and the body `ready`. Stop the server with Ctrl-C.

To test the same override with the CLI, use the launcher path saved in the quickstart. Each command below gets its own copy of the setting.

```sh
HP_PORT=19080 "$cli" doctor
HP_PORT=19080 "$cli" bench --smoke
```

The smoke check builds the current workspace, starts a release binary and stops it after the requests. Leave the port free. REST and minimal use `/health`. Managed uses `/health/ready`.

Omit `HP_PORT` for the [starter’s default](contracts.md#which-service-is-running). Try `HP_PORT=0 blood run api.main` to see startup fail with `HP_PORT must be between 1 and 65535`. An empty value also fails. Unset the variable to restore the default.

## Load a typed struct

The [generated port helper](../../../tools/skills/bloodline/assets/starter/api/settings.blood) lives in `api/settings.blood`. When several settings belong together, build a struct in one function. To try this without changing the server, save the following as `api/config_demo.blood`.

```blood
namespace api.config_demo

priv struct Settings {
    port: u16,
    debug: bool,
    stage: str,
}

priv fn load() -> Settings needs { std.sys.Env } fails { std.sys.IoError } {
    let env = bloodline.EnvConfig.new()
    let candidate = Settings {
        port: env.port("HP_PORT", .Some("18486")),
        debug: env.flag("DEBUG", .Some("false")),
        stage: env.one_of("STAGE", .None, ["dev", "prod"]),
    }
    bloodline.EnvConfig.finish<Settings>(move env, move candidate)?
}

pub fn main() -> u8 {
    provide { std.sys.Host } {
        let settings = load() catch {
            std.sys.IoError { path, .. } => {
                std.sys.Stdio.eprintln(path)
                return 1
            },
        }
        std.sys.Stdio.eprintln("Validated port ${settings.port}")
        0
    }
}
```

Run both commands from the generated workspace.

```sh
STAGE=dev DEBUG=false HP_PORT=19080 blood run api.config_demo.main
STAGE=test DEBUG=yes HP_PORT=0 blood run api.config_demo.main
```

The first prints `Validated port 19080`. The second exits with status 1 and reports all three errors.

```text
HP_PORT must be between 1 and 65535
DEBUG must be true or false
STAGE is not an allowed choice
```

Keep the candidate private until `finish` succeeds. Readers may return placeholders while collecting errors. The linear reader is consumed by `finish`, which returns the checked value or an invalid I/O error. Its `path` contains field names and diagnostics. Use constant field names. Never log the candidate, a secret or a connection URL.

In a server, call the loader under `std.sys.Host` and pass the validated port to the listener. The [webhook example](../../../examples/extensions/individual/webhooks/main.blood) passes a signing secret to its verifier. The [Redis example](../../../examples/extensions/individual/redis-cache/main.blood) passes the optional URL to its backend. Neither handler needs to read the environment.

## Choose a validator

For readers with a fallback, `.None` requires the variable. `.Some("value")` supplies a default only when the variable is absent. Defaults go through the same validation. Invalid UTF-8 always fails.

| Reader | What it checks |
|---|---|
| `optional` | Returns `Option<str>`. A present empty string stays present. |
| `text` | Inclusive minimum and maximum lengths in bytes. Use a positive minimum to reject empty input. |
| `port` | A `u16` from 1 through 65535. |
| `uint` | An unsigned decimal `u64` within inclusive bounds. |
| `flag` | Exactly `true` or `false`. |
| `one_of` | Exact membership in a list of strings. |
| `url`, `optional_url` | An allowed lowercase scheme, `://` and a parsed host. The original string is returned. Connectivity is a separate check. |
| `checked` | An application predicate of type `fn(str) -> bool`. |
| `regex` | A full match using an application-supplied adapter. |

## Validate a pattern

For a finite list such as `dev` and `prod`, use `one_of`. For a tenant name like `org-17`, add `Dep { name: "regex", source: .Blood }` to `deps` in `api/package.blood`. Run `blood pkg lock` and `blood pkg fetch`. Only apps that use this adapter need the regex package.

Add the adapter to the same namespace as the loader.

```blood
priv fn matches(pattern: str, value: str) -> Option<bool> {
    let matcher = regex.Matcher.compile(pattern, regex.CompileOptions {}) ?? return .None
    .Some(matcher.matches(value))
}
```

Add `tenant: str,` to `Settings` and this field to the candidate.

```blood
tenant: env.regex("TENANT", .None, "dev|org-[0-9]+", matches),
```

Use a trusted pattern. Core groups the alternatives and anchors them with `\A` and `\z`. The adapter compiles once per field read. With `STAGE=dev`, try `TENANT=org-17` and then `TENANT=org-17x`. The second fails. A refused pattern produces a separate diagnostic. See the [executable regex test](../../../tests/runtime/env_regex.in).

## Configure database services

- The [Borm starter](../../../extensions/borm/starter/README.md) validates `HP_DATABASE_URL`, worker count, pool size, checkout wait and port before opening the pool. Use a PostgreSQL URL with a host. The cached starter reads the cache prefix and mode only when a Redis URL is configured.
- The [Critical command example](../../../examples/critical/README.md) also checks quota mode and requires the request timeout to exceed the pool wait. Its offline configuration check does not require database credentials. The server requires them.

Existing generated workspaces keep their library snapshot. Check for `bloodline/runtime/env.blood` before using this API. To compare an older app, generate the same starter in a fresh directory and review the library, settings and entry point changes together.
