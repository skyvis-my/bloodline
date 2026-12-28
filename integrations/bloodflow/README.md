# Streaming PostgreSQL exports over HTTP/1.1

Run from Bloodline with Blood 0.0.25 and PostgreSQL tools on PATH.
The script builds the export server and Blood probe in a temporary workspace
and starts a disposable database and an ephemeral loopback listener.

```sh
BLOODFLOW_ROOT=/path/to/bloodflow ./integrations/bloodflow/verify.sh --bench
```

Omit `--bench` to skip the full 4,096-row download. The timed run includes
opening a connection, serialization, loopback transfer and client JSON
validation. The failure probe reads two wide rows with a pause, disconnects,
then requires the next request to succeed. It also checks that an SQL error
after headers cannot look like normal completion.

## Host contract

- Provide `bloodline.DownloadHandler` and pass an accepted nonblocking socket
  and a request Budget to `bloodline.download_exchange`. Close the socket and
  release the budget on every exit. One GET per connection. The caller can
  record the returned payload byte count, elapsed time and cancellation cause.
- The handler must authenticate and authorize the resource before writing.
  The ordinary application middleware stack does not run here. The fixture
  maps a random test credential to one tenant under PostgreSQL RLS. Replace
  that mapping with application verification. Keep this fixture on loopback.
- Start a read-only transaction, install tenant settings and role, and cap
  statement time with the remaining budget. Call `flow_export.ndjson` with
  a trusted SELECT and binds or `flow_export.csv` with fixed COPY SQL. Use a
  UTF-8 connection. Roll back before returning the matching DownloadType.
  The fixture closes its dedicated connection on failure. A pooled application
  must roll back or retire the session before releasing it.
- The first write sends headers and a data chunk immediately. Later writes
  coalesce up to 16 KiB and check a 16 ms flush interval when data arrives.
  Call `Download.flush` before a pause. Writes wait for socket capacity under
  the budget. Cancellation is cooperative. A blocked database call can run
  until its statement timeout, and a failed CSV sink triggers a COPY drain.
- Empty success returns a complete empty response. Before headers an error
  gets an HTTP status when the budget permits. After headers a failure closes
  without a terminating chunk. Clients must check successful EOF and parse
  records across chunk boundaries. No SDK is required.

The reference listener is serial, with no TLS or automatic HTTP/2 support.
Use a bounded worker pool and a separate export connection limit before
serving concurrent traffic. Check proxy buffering on the deployment path.
