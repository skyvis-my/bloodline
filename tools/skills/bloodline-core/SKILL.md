---
name: bloodline-core
description: Build or review Bloodline Core HTTP APIs in Blood, including minimal services, typed guards, validation, and in-memory commands. Use for routes that need no database.
---

# Bloodline Core

Choose Core when a request can complete without a database. For example, a project preview can validate a draft and return a calculation without saving it. A bounded in-memory replay store loses its history on restart.

## Start a service

From a Bloodline checkout with Blood 0.0.25, use a fresh destination. For an existing service, inspect its mounted features and skip generation.

```sh
./bloodline-cli new hello --template minimal
cd hello
blood pkg fetch
blood build api.main --release -o server
./server
```

Run `curl -i http://127.0.0.1:18487/health` in another terminal. Expect HTTP 200. The minimal template has only health. For a protected example use the [quickstart](https://skyvis-my.github.io/bloodline/start.html) and its default starter instead.

## Add a feature

For a REST starter with the projects mount, run the checkout launcher from the application root. Use `make feature invoices` for a folder under `api/features/` or `add feature invoices` for the existing flat layout. Run `test invoices` and check `routes` for guarded `POST /projects/invoices/{id}`. The minimal template has no projects mount. Define the group directly there.

Follow the [route guide](https://skyvis-my.github.io/bloodline/routing.html). Trace application registration to the owning group. Declare public access explicitly. For private data, wire a verified typed context, check ownership against the captured ID and limit the body before decoding. Keep the default denial until the verifier is connected.

## Prove the contract

Exercise the mounted application with `http.call_req`. Check a valid request, absent identity, wrong owner, invalid JSON and an oversized body. Confirm the handler never runs on denial and health stays public. Run `blood test` after adding tests and rebuild the entry point. Review the route inventory and OpenAPI changes using the [CLI guide](https://skyvis-my.github.io/bloodline/development.html).

For shared PostgreSQL reads use [the Borm tenant isolation guide](https://skyvis-my.github.io/bloodline/tenancy.html). For durable command retries use [Critical](https://skyvis-my.github.io/bloodline/critical.html).
