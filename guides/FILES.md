# Nested routes, uploads and browser sessions

Use Blood 0.0.29. All examples listen on loopback. The example routes deliberately accept public uploads or a simulated role for local measurement. Put an application verifier in front of real uploads.

## Compose a feature

```blood
let assets = bloodline.public_group("assets", "/assets")
    .post("/new").require(can_upload).multipart().file("photo")
    .accept(["image/png", "image/jpeg"]).max_pixels(4000000)
    .max_size(2097152).max_files(2).handle(save)
assets.limit_body(4259840)
let api = bloodline.guard("/api", member).mount("/v1", move assets)
api.limit_body(4259840)
```

Here `member` verifies access and returns `bloodline.Public`. For a custom context use matching typed features. The registered path is `/api/v1/assets/new`. Mounting flattens paths at registration. An unguarded child inherits its parent's context. A guarded child runs its own verifier after all outer checks and supplies the context for that branch. An outer refusal stops dispatch. Response hooks run from route through child, parent and app, including after denial. The inventory retains the outer owner.

Use `.mount(prefix, move child)` for an existing feature, `.scope(prefix, build)` to inherit a verifier, or `.group(prefix, verify, build)` to add one. A builder takes a borrowed feature and can start a chain with `g.clone().get(...)`. See [typed grouping tests](../bloodline/routing/group_tests.blood) and [depth fixture](../examples/sample/features/nested.blood).

The root defaults to 64 KiB. Explicit child and route limits can only narrow it. Set an appropriate server `http.Config.max_body` too. Budget for all files, fields and framing. A transport or route size rejection can precede authentication. Verifiers and checks run before multipart parsing.

## Buffered forms

[Example](../examples/sample/transport/files.blood) · [Parser](../bloodline/http/multipart.blood) · [Tests](../bloodline/http/uploads/upload_tests.blood)

```sh
blood run sample.files.main
```

In a second terminal, upload a file.

```sh
curl -fsS -F 'file=@README.md;type=application/octet-stream' http://127.0.0.1:18490/upload
```

A handler takes `(req: http.Request, ctx: C, form: bloodline.Form)` and returns `Result<http.Response, bloodline.Fault>`. Read `form.files` in order and borrow content with `file.bytes(req.body_bytes())`. Never persist client filenames as paths. Use `form.text("title")?` or `form.uint("count", 1, 10)?` for required unique scalar fields. Inspect `form.fields` for repetitions. Extra text fields are accepted by the route helper. For different file fields call `bloodline.multipart(req, limits)` inside a guarded handler and explicitly check each part.

Use separate names for text and files, for example `caption` and `photo`. A text part named `photo` alongside a file named `photo` returns 422 even when the text is empty. Repeated files named `photo` are still allowed within `.max_files()`.

The framework checks the fluent upload policy when routes register. Supply a nonempty field name, concrete lowercase media types, a positive byte limit and a file count from 1 to 64. An empty allowlist, wildcard type or overflowing total fails registration. The router applies the smallest of the upload budget, route limit and feature limit. The upload budget includes text, part headers and boundary framing. A request declaring a larger body receives 413 before the server waits for the body.

For image uploads enable `image-validation` and call `.max_pixels()` for the default 16 million pixel limit or supply a smaller positive limit. Registration rejects uninspected images and image formats other than PNG and JPEG. The generic `multipart` and streaming `decoder` APIs refuse declared `image/*` uploads.

For a single buffered image in a service, use the [uploads pack](../examples/extensions/packs/uploads/main.blood). The [quota example](../examples/extensions/mixed/main.blood) uses `image.len()` to charge attempted bytes before inspection. Pass the same request to `checked_bytes`. Only store the returned bytes.

```blood
let image = bloodline.image_part(req, bloodline.MultipartLimits {
    max_bytes: 8192, max_file_bytes: 4096, max_files: 1, max_fields: 0,
}, "avatar", "image/png")?
let bytes = image.checked_bytes(req, 65536)?
```

The fluent route requires at least one file, an allowed media type and the declared field name. Defaults are one file, 64 KiB per file, 16 million pixels per image and an empty allowlist. The parser defaults to 64 parts, 56 fields, 8 KiB per text field and 8 KiB of part headers. Framing uses CRLF, quoted names and simple filenames. Boundaries accept up to 70 ASCII letters, digits or `-_.+`. Extended filenames, nested forms, transfer encodings and arbitrary part headers are outside this subset. Invalid input maps to 422 and exceeded limits to 413.

Use canonical lowercase media types. PNG and JPEG checks inspect signatures, framing and dimensions, including PNG CRCs. Some valid files, including JPEG scans with subsets of components, may be rejected. There is no full decoding, malware scan or transcoding. Other types depend on client declarations. Validate them independently. Never serve untrusted content inline from an application origin.

## Incremental uploads and storage

[Count only](../examples/sample/transport/stream_files.blood) · [Private storage](../extensions/file-storage/example/main.in) · [Disconnect checks](../tests/integration/store.blood)

```sh
./bloodline-cli new ../storage-demo --starter minimal --with file-storage
cp extensions/file-storage/example/main.in ../storage-demo/api/worker.blood
(cd ../storage-demo && blood build api.worker.main -o store-files)
cp ../storage-demo/store-files bin/store-files
(cd tests/integration && blood run integration.store.main -- "$OLDPWD/bin/store-files")
```

Blood 0.0.29 buffers ordinary application bodies. The separate `serve_uploads` listener accepts fixed-length POST /upload, one client and one file at a time. It uses first-party HTTP head parsing, a 16 KiB head cap, 64 KiB reads, a 10 second idle read timeout and a 120 second read deadline. It closes each connection. No TLS, chunked transfer, Expect handshake or automatic application middleware. A slow client can occupy this listener. Do not expose it directly.

The [concurrent example](../examples/sample/transport/concurrent.blood) uses `serve_uploads_pool` with four worker tasks and four queued connections. Each worker handles one connection until completion or disconnect. A full queue stops the accept loop from taking more work until a worker frees space. The kernel may queue additional connections. The example counts bytes and stores no file. Use a shareable `PooledUploadHandler` with its own authorization and request-local decoder for concurrent receivers. The private storage example uses the single-connection listener with [router admission](../bloodline/http/ingress.blood).

Authorize the head in `UploadHandler.receive` before starting storage. Supply a valid field name, concrete lowercase non-image media type and positive byte limit. The decoder retains only incomplete headers or a possible delimiter across feeds. A failed feed clears that call's output and closes the decoder. Call `finish()` exactly once. It closes the decoder on success or failure. Discard earlier chunks on any failure.

Synchronous writes apply backpressure. The default append limit allows 64 KiB plus delimiter carry. `Storage.receive` commits only after a complete body. A parse, read or write failure aborts the temporary file. A dropped response after commit does not roll back the object.

Configure a trusted, private directory outside the web root. Keep its ancestors and contents under the service account's control. Generated keys use 16 random bytes. Writes use exclusive 0600 scratch files, file sync and same-directory rename. Directory sync and cleanup are best effort. Supply disk quotas, orphan cleanup after crashes, retention, content review and access control separately. The storage example writes under its working directory. The test runs it in a private temporary directory.

## Cookies, sessions and CSRF

[Cookie helpers](../bloodline/security/cookies.blood) · [Session API](../bloodline/security/session.blood) · [Executable examples](../bloodline/security/session_tests.blood)

```blood
let theme = bloodline.cookie(req, "theme")
bloodline.set_cookie(mut reply, "theme", "dark")?
```

Default cookies are host-only, Secure, HttpOnly, SameSite=Lax and Path=/. Use HTTPS. Names are case-sensitive. Lookup ignores only spaces and tabs around the name and refuses repeated matches or duplicate Cookie lines. Expire a root cookie with `delete_cookie`.

Bloodline checks reserved prefixes in any ASCII letter case. All four require Secure. The `__Host-` prefix also requires a host-only cookie with Path=/. The `__Http-` prefix requires HttpOnly. The combined `__Host-Http-` prefix requires both sets of protections. Use `__Secure-` when you need only the Secure requirement.

The name and final value together can use at most 4,096 bytes. For integrity use `set_signed_cookie` and `signed_cookie` with a dedicated random secret of at least 32 bytes. The signature binds the name and counts toward the limit. Contents remain readable.

Choose a path starting with `/` of at most 1,024 printable ASCII bytes. Semicolons and trailing spaces are invalid. Cookie helpers refuse an invalid write before changing the response. `Sessions.new` rejects an invalid path during setup.

1. Load a separate session key from application configuration. Set `policy.origin` on `CookiePolicy.default()` to the exact browser origin and construct `Sessions.new(move secret, move policy)?`.
2. After login, call `sessions.issue(actor)?`, then `sessions.attach(mut reply, session, sessions.now_secs())?`. Pass the fresh `session.csrf` to the same-origin client in a private response. Keep tokens, cookie values and credentials out of logs and traces. `Session` is sealed: only `issue`, `issue_at` and `decode` on a configured `Sessions` can build one, so an application cannot assemble a session with an unset expiry or CSRF token.
3. Wrap the inner HTTP app with `Guarded(Guard { sessions, open: [] })`. Open paths exempt **every method** on those exact paths. Protect login separately. For a typed actor call `sessions.authorize(req)?` in a layer with the clock capability. The guard enforces access without injecting an actor into feature context.
4. Unsafe requests require both the exact Origin and X-CSRF-Token. Missing origin configuration fails closed. GET and HEAD must be read-only. Handle browser preflight in an outer CORS layer. The default __Host-sid expires after 900 seconds. Clear it with `sessions.detach(mut reply)?` on logout. Stateless cookies remain replayable until expiry if copied. Use a server-side revocation check when immediate invalidation is required.

Additional guidance from OWASP covers [file uploads](https://cheatsheetseries.owasp.org/cheatsheets/File_Upload_Cheat_Sheet.html), [session management](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html) and [CSRF prevention](https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html).
