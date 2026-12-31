# Collaboration API

Run this Bloodline example with Blood 0.0.28 and OpenSSL. It listens on
`127.0.0.1` only. The runner builds a temporary workspace from the current
Bloodline source.

```sh
export COLLAB_MEMBER_TOKEN=$(openssl rand -hex 32)
export COLLAB_MODERATOR_TOKEN=$(openssl rand -hex 32)
sh examples/collaboration/run.sh serve
```

The default port is 18496. Set `COLLAB_PORT` to override it. Keep the server
running and use the same token values in the client shell.

```sh
base="http://127.0.0.1:${COLLAB_PORT:-18496}/channels/team"
member="Authorization: Bearer $COLLAB_MEMBER_TOKEN"
moderator="Authorization: Bearer $COLLAB_MODERATOR_TOKEN"

curl -i "$base/posts" -H "$member"
curl -i "$base/posts" -H "$member" \
  -H 'Content-Type: application/json' -H 'Idempotency-Key: first-post' \
  -d '{"text":"Ready for review"}'
curl -i -X PATCH "$base/posts/1" -H "$member" \
  -H 'Content-Type: application/json' -H 'If-Match: "1"' \
  -d '{"text":"Review complete"}'
curl -i "$base/search?q=Review&limit=10" -H "$member"
curl -N "$base/events?after=0" -H "$member"
curl -i "$base/uploads" -H "$member" \
  -H 'Content-Type: application/octet-stream' --data-binary 'attachment'
curl -i -X DELETE "$base/posts/1" -H "$moderator" -H 'If-Match: "2"'
```

All routes require a Bearer token. The member can write in `team` and edit
their own posts. The moderator can also use `staff`, edit other posts and
delete posts. Each operation checks the actor and channel before accessing
state.

| Operation | Behavior |
| --- | --- |
| List | Send the list ETag as `If-None-Match` for a bodyless 304. The server checks access and the current channel revision before producing JSON. |
| Create | Repeat the same key and text as the same actor in the same channel to replay the 201. Changed text returns 409. Once the post is removed, an exact replay returns 410. |
| Edit and moderate | Supply the post's strong ETag as `If-Match`. A missing precondition returns 428 and a stale one returns 412. |
| Search | Supply `q` with 1–64 bytes and `limit` from 1 to 20. Matching is case-sensitive. |
| Events | The chunked event stream returns outbox entries after the specified sequence and follows new entries for up to five seconds. Reconnect with the last event ID in `after`. Two streams may be open at once. A third returns 503 with `Retry-After: 1`. |
| Upload | Send 1–65,536 raw bytes as `application/octet-stream`. The route buffers and counts the bytes, then discards them. |

Post changes, create receipts and outbox entries share one process-local
mutex. Each channel holds up to 128 posts including tombstones and 512 outbox
entries. Writes return 503 at capacity. The example has no persistent files
or database and all records reset when the server exits. It writes operation
names and statuses for create, edit and moderation to stderr.

The request admission pool caps handler work at eight requests, with two
running requests each for upload and search. It never queues requests. The
event stream limit covers the lifetime of the response and is held separately
from the request admission pool. The live server uses a single reactor.

## Verify

```sh
sh examples/collaboration/run.sh test
sh examples/collaboration/verify.sh
```

The Blood test saturates both upload and search, verifies that an
authenticated list still works, and checks that releasing permits restores
processing and still rejects anonymous uploads. The wire check runs the
normal HTTP listener with fresh local credentials.
