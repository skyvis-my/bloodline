# Quickstart

Run the sample, inspect a protected response, then generate a standalone API. Bloodline is an experimental MIT library built on Blood’s first-party HTTP package.

[Compare Core and Critical and install their Codex skills](levels.md).

## Install the toolchain

Install [Blood 0.0.27](https://github.com/anomalyco/blood/releases/tag/v0.0.27) with its matching standard library and Clang 16 or newer.

Use Git to clone the repository and Blood to build, verify and run the sample. Build tools for optional workflows are listed in their respective guides.

Already using Blood? Run `blood toolchain install 0.0.27` to install the pinned version alongside your current one. The workspace selects it automatically.

```sh
git clone https://github.com/skyvis-my/bloodline.git
cd bloodline
blood --version
blood pkg fetch
blood test
blood run sample.main
```

## Send a request

In another terminal, try the public user endpoint and then the protected orders endpoint.

```sh
curl -i http://127.0.0.1:18481/users/42
curl -i http://127.0.0.1:18481/orders/42
```

The first request returns a synthetic user. The second returns **403 Forbidden** with `Cache-Control: no-store`. The sample deliberately denies access until you supply a verifier. A client-supplied role header cannot grant access.

## Create your own API

Stop the sample with Ctrl-C. From the repository root, generate a project in a new directory. The generator copies a local library snapshot, the lockfile, tests and license.

```sh
cli="$PWD/bloodline-cli"
"$cli" new ../my-api --starter rest
cd ../my-api
blood pkg fetch
blood test
blood run api.main
```

Check the starter in another terminal.

```sh
curl -i http://127.0.0.1:18486/health
```

Expect HTTP 200 and the body `ready`. Open `api/projects.blood` to inspect the typed feature and `api/main.blood` to see where the application supplies its verifier. The project preview remains denied until you connect it to your identity system.

If port 18486 is busy, run `HP_PORT=19080 blood run api.main` and change the curl URL to match. See [startup configuration](configuration.md) to validate other settings before listening.

For a health endpoint alone, choose `--starter minimal`. See the [starter reference](contracts.md) for PostgreSQL and Critical command services, and the [extension catalog](../../../extensions/CATALOG.md) for optional capabilities.

## Add a protected feature

Stop the starter with Ctrl-C. Stay in the generated workspace and use the launcher saved above.

```sh
"$cli" make feature invoices
"$cli" test invoices
"$cli" routes
```

Find `POST /projects/invoices/{id}` in the inventory. Read `api/features/invoices/routes.blood` alongside `invoices_tests.blood` to see how the guard and ownership check work. The tests use a fixture for allowed requests. The live endpoint still denies anonymous callers.

The [feature workflow](../../DX_WORKFLOWS.md) shows how to extract a controller, validator or policy as the feature grows.

## Add a public route

In the original checkout, add a handler to [examples/sample/main.blood](../../../examples/sample/main.blood).

```blood
priv fn health(req: http.Request, ctx: bloodline.Public) -> Result<http.Response, bloodline.Fault> {
    .Ok(http.Response.ok("ready"))
}
```

Register it inside `application`, before moving the home feature into the app.

```blood
home.add(.Get, "/health", health)
```

Restart `blood run sample.main` and request `http://127.0.0.1:18481/health`. For protected data, start with [route middleware](../../MIDDLEWARE.md).

## Develop with an agent

The [Bloodline skill](../../../tools/skills/bloodline/SKILL.md) contains project templates, service wiring and verification guidance. To install it for Codex, run these commands from the original checkout with an unused skill path.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
ln -s "$PWD/tools/skills/bloodline" "${CODEX_HOME:-$HOME/.codex}/skills/"
```
