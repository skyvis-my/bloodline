# Minimal HTTP APIs

Start the [Core server](../sample/minimal.blood) from the repository root with Blood 0.0.29.

```sh
blood run sample.minimal.main
```

In a second terminal, call it.

```sh
curl -i http://127.0.0.1:18487/books/7
# {"id":7,"title":"Frankenstein","author":"Mary Shelley"}
```

Try `/books/42` for a missing book (404) or `/books/abc` for an invalid ID (422). Stop the server with Ctrl+C.

## Run an extension or pack

From the repository root, install the example dependencies once per checkout. Set a token first if you want to call protected routes.

```sh
export BLOODLINE_EXAMPLE_TOKEN=$(openssl rand -hex 32)
blood run examples/install.blood
```

Each directory is a Blood workspace. Edit its `main.blood` and run `blood run` there. For example, the [response-optimization pack](packs/response-optimization/main.blood) adds gzip, Brotli and conditional reads to a [JSON catalog](catalog.blood).

```sh
cd examples/extensions/packs/response-optimization
blood run
```

Request the catalog in the second terminal. Look for the gzip encoding and ETag. The Brotli request should return `Content-Encoding: br`. The final request should return 304.

```sh
base=http://127.0.0.1:18487
curl -i --compressed -H 'Accept-Encoding: gzip' "$base/books"
curl -sD - -o /dev/null -H 'Accept-Encoding: br' "$base/books"
tag=$(curl -sD - -o /dev/null "$base/books" | awk 'tolower($1)=="etag:" {print $2}' | tr -d '\r')
curl -i -H "If-None-Match: $tag" "$base/books"
```

## Try a protected route

From the repository root in the shell where you set the token, start the [weighted quota example](individual/weighted-quota/main.blood).

```sh
cd examples/extensions/individual/weighted-quota
blood run &
```

Wait for the server to start, then use the same terminal to spend the ten available units. An export costs seven and a preview costs three.

```sh
base=http://127.0.0.1:18487
auth="Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN"
curl -i -X POST "$base/exports"             # 403
curl -i -X POST -H "$auth" "$base/exports"  # 200, 3 left
curl -i -X POST -H "$auth" "$base/exports"  # 429
curl -i -X POST -H "$auth" "$base/previews" # 200, 0 left
```

Bring the server back to the foreground with `fg` and stop it with Ctrl+C.

## Local dependencies

The [installer](../install.blood) uses the Bloodline CLI to populate each workspace’s ignored `vendor/` directory and lockfile. Run it again from the repository root after changing Bloodline, the extensions, the shared helpers or the demo token. It leaves the example source, manifests and uploads in `objects/` alone.

The [guard](common.blood) uses a digest of the token set during installation. A missing token or one shorter than 32 bytes leaves protected routes closed. The examples represent one local member.

Initial package downloads may need network access. Supply the same token on reinstall to retain access.

### Startup settings

The examples use [EnvConfig](../../bloodline/README.md#load-typed-settings-before-listening) before listening. Only the settings used by the selected example are read. A missing `BLOODLINE_EXAMPLE_PORT` selects 18487. An empty value or a port outside 1 through 65535 stops startup.

Auth requires a positive subject and Unix timestamp. The webhook example requires a secret of 32 through 128 bytes. The PostgreSQL examples accept `postgres://` and `postgresql://` URLs in `EXAMPLE_DATABASE_URL`. The cache accepts `redis://` and `rediss://` URLs in `EXAMPLE_REDIS_URL`. Omit the corresponding URL to exercise the unavailable service response. A supplied URL must include a host.

To see all three auth errors together, run this in the [auth workspace](individual/auth/).

```sh
BLOODLINE_EXAMPLE_PORT=0 BLOODLINE_AUTH_SUBJECT=0 BLOODLINE_AUTH_SIGNED_AT=0 blood run
```

## Choose a server

Run `blood run` in the directory containing the linked `main.blood`. Routes require the bearer token unless marked public or signed.

| Name | HTTP request | Behavior |
| --- | --- | --- |
| [auth](individual/auth/main.blood) | `POST /payout/verify` | Require sign-in within five minutes. Set `BLOODLINE_AUTH_SUBJECT=7` and `BLOODLINE_AUTH_SIGNED_AT=$(date +%s)` in the server environment. |
| [borm](individual/borm/main.blood) | `GET /projects/7` | Read the member's project from PostgreSQL. |
| [compression](individual/compression/main.blood) | Public `GET /books` | Negotiate gzip or Brotli. |
| [critical](individual/critical/main.blood) | `GET /projects/7/state/status` | Reconcile a PostgreSQL command receipt. |
| [file-storage](individual/file-storage/main.blood) | `POST /files` | Store a multipart `file` of type `application/octet-stream` under a generated key. |
| [image-validation](individual/image-validation/main.blood) | `POST /images` | Validate a multipart PNG named `image` and return 204. |
| [instrumentation](individual/instrumentation/main.blood) | Public `GET /books`, protected `GET /metrics` | Inspect live request counters. |
| [jobs](individual/jobs/main.blood) | `POST /digests` | Reserve job capacity, hash the request body and release the byte budget. |
| [operations](individual/operations/main.blood) | `POST /books/7/reserve` | Share a guarded reservation with a direct caller. Repeats return unchanged. |
| [receipts](individual/receipts/main.blood) | `POST /publish`, `GET /publish` | Submit a version with an idempotency key and inspect the latest version. |
| [redis-cache](individual/redis-cache/main.blood) | `GET /books/7/price` | Read through Redis. Set `EXAMPLE_REDIS_URL` to a dedicated local Redis URL. Repeat the request to see `X-Cache: hit`. |
| [response-cache](individual/response-cache/main.blood) | Public `GET /books` | Revalidate with `If-None-Match`. |
| [trusted-proxy](individual/trusted-proxy/main.blood) | `GET /proxy/trust/10.20.1.4:443` | Check a proposed gateway address against the trusted subnet. This does not infer the caller from forwarded headers. |
| [webhooks](individual/webhooks/main.blood) | Signed `POST /events` | Authenticate the event ID, timestamp and exact body before replay. |
| [weighted-quota](individual/weighted-quota/main.blood) | `POST /exports`, `POST /previews` | Spend seven or three units from a ten-unit budget. |
| [uploads](packs/uploads/main.blood) | `POST /avatars` | Validate a multipart PNG named `avatar` before committing the file. |
| [response-optimization](packs/response-optimization/main.blood) | Public `GET /books` | Combine gzip or Brotli and representation-specific validators. |
| [critical-service](packs/critical-service/main.blood) | `POST /projects/7/state`, `GET /projects/7/state/status` | Authorize a versioned write and recover its result. |
| [mixed](mixed/main.blood) | `POST /avatars` | Combine the uploads pack with a 100-byte weighted quota. |

The [PostgreSQL walkthrough](POSTGRES.md) sets up all three database APIs with a disposable database and shows the required headers. Database and Redis handlers return 503 on authorized requests when their backing service is unconfigured. The standalone Critical runtime and the command service run in separate projects.

## More requests

Use the token that was set during installation. Run these against the corresponding server.

```sh
base=http://127.0.0.1:18487
auth="Authorization: Bearer $BLOODLINE_EXAMPLE_TOKEN"
curl -i -H "$auth" -d abc "$base/digests"
curl -i -H "$auth" -X POST "$base/books/7/reserve"
curl -i -H "$auth" -F 'avatar=@avatar.png;type=image/png' "$base/avatars"
curl -i -H "$auth" -H 'Idempotency-Key: attempt1' -H 'Content-Type: application/json' \
  -d '{"version":7}' "$base/publish"
curl -i -H "$auth" "$base/publish"
```

For uploads use a PNG up to 4096 bytes and 65,536 pixels. The mixed example charges attempted bytes before validation. The receipts example replays the same publication for 60 seconds. Changing the version under the same key returns 409. Restarting clears local receipts and quotas.

For webhooks generate a fresh secret with `export BLOODLINE_WEBHOOK_SECRET=$(openssl rand -hex 32)` before starting the server. Use the same secret in the sending shell.

```sh
stamp=$(date +%s)
body='{"book":7}'
sig=$(printf '%s' "event7.$stamp.$body" | openssl dgst -sha256 -hmac "$BLOODLINE_WEBHOOK_SECRET" | awk '{print $NF}')
curl -i -H 'Content-Type: application/json' -H 'X-Event-Id: event7' \
  -H "X-Signed-At: $stamp" -H "X-Signature: $sig" -d "$body" http://127.0.0.1:18487/events
```

To check every listener locally, run `sh tests/runtime/extension_examples.sh`. It builds the apps, sends real HTTP requests on temporary ports and stops the servers. It checks unavailable database and Redis responses without connecting to any configured service.
