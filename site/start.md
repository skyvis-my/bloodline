# Quickstart

Run the sample, inspect a protected response, then generate a standalone API. Bloodline is an experimental MIT library built on Blood’s first-party HTTP package.

## Install the toolchain

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25) with its matching standard library and Clang 16 or newer.

**The compiled server runs without Python.** Use Git to clone the repository and Blood to build and run the sample. Install Python 3 for the Bloodline CLI, starter generator, full verification suite, benchmark drivers, documentation build or optional OTLP forwarder. The forwarder runs in a separate process.

Already using Blood? Run `blood toolchain install 0.0.25` to install the pinned version alongside your current one. The workspace selects it automatically.

```sh
git clone https://github.com/skyvis-my/bloodline.git
cd bloodline
blood --version  # 0.0.25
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
python3 skills/bloodline/scripts/new.py ../my-api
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

## Add a public route

In the original checkout, add a handler to [sample/main.blood](../sample/main.blood).

```blood
priv fn health(req: http.Request, ctx: bloodline.Public) -> Result<http.Response, bloodline.Fault> {
    .Ok(http.Response.ok("ready"))
}
```

Register it inside `application`, before moving the home feature into the app.

```blood
home.add(.Get, "/health", health)
```

Restart `blood run sample.main` and request `http://127.0.0.1:18481/health`. For protected data, start with [route middleware](../MIDDLEWARE.md).

## Develop with an agent

The [Bloodline skill](../skills/bloodline/SKILL.md) contains project templates, service wiring and verification guidance. To install it for Codex, run these commands from the original checkout with an unused skill path.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
ln -s "$PWD/skills/bloodline" "${CODEX_HOME:-$HOME/.codex}/skills/"
```
