# Test a protected project preview

Build a REST application that previews a draft without saving it. A successful test and a denied network request are both expected. The test supplies a member, while the running starter has no identity provider.

## Generate the application

Complete the [installation steps](start.md) first. From the Bloodline checkout, use a new directory and keep the shell open so `cli` stays defined.

```sh
cli="$PWD/bloodline-cli"
"$cli" new ../workshop --template rest
cd ../workshop
blood pkg fetch
blood test api
blood build api.main --release -o server
./server
```

## Check the network boundary

In a second terminal run both requests.

```sh
curl -i http://127.0.0.1:18486/health
curl -i http://127.0.0.1:18486/projects/7/preview \
  -H 'Content-Type: application/json' -d '{"name":"Example"}'
```

Health returns `200` and `ready`. Preview returns `403` with `{"error":"denied"}` and `Cache-Control: no-store`. Stop the server with Ctrl-C in the first terminal. Continue there.

## Inspect the mount

```sh
"$cli" inspect POST '/projects/{id}/preview'
"$cli" openapi > before.json
```

Look for owner `projects`, policy `guarded`, capture `id` and cap `4096`. Inspect the [registration](../../../tools/skills/bloodline/assets/starter/api/projects.blood).

```blood
bloodline.guard("/projects", guard)
    .post("/{id}/preview")
    .require(owns_project)
    .limit_body(4096)
    .contract(text_contract("name", 100))
    .handle(preview)
```

The body cap bounds the whole request payload. The field limit bounds the decoded name. The route declaration describes the input and output. The validator also rejects whitespace-only names. Keep the validator and documented bounds aligned.

## Add a regression test

Append this test to `api/tests.blood`. The existing file supplies `fixture` for project 7. ASCII makes the byte length unambiguous.

```blood
test "preview enforces the inclusive name limit" {
    provide { bloodline.Unconfigured, Live(site(fixture)) } {
        let ten = "abcdefghij"
        let fifty = "$ten$ten$ten$ten$ten"
        let name = "$fifty$fifty"
        let path = "/projects/7/preview"
        let valid = "{\"name\":\"$name\"}"
        let long = "{\"name\":\"${name}x\"}"
        assert http.call_req(http.TestReq.post(path).body_json(valid)).status == 200
        assert http.call_req(http.TestReq.post(path).body_json(long)).status == 422
    }
}
```

Run `blood test api`. Both assertions should pass. To see the regression it catches, temporarily change `draft.name.len() > 100` to `>= 100` in `api/projects.blood`. The first assertion should fail. Restore `> 100` and rerun the tests.

## Review the change

```sh
"$cli" test --contracts --execute --boundaries
"$cli" openapi diff before.json
blood build api.main --release -o server
```

The REST fixture runs generated requests in memory. A test-only edit leaves both operations unchanged. An OpenAPI diff cannot detect a stricter handwritten validator, which is why the boundary test matters.

Next, [trace a request](lifecycle.md) or [review all starter contracts](contracts.md).
