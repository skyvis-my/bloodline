# Working on Bloodline

Run commands from this directory with Blood 0.0.25. Start with `git status --short` and the relevant source and tests. Use `git grep` for tracked files. Skip `bin/` (local builds and a separate compiler checkout) and generated HTML in `docs/` during source searches.

| Task | Start here | Verify |
| --- | --- | --- |
| HTTP library | `bloodline/` and adjacent `*_tests.blood` | `blood test` |
| Example routes and contracts | `sample/`, `tests/routes.txt`, `tests/public-allowlist.txt` | `sh tests/verify.sh` |
| CLI, starters and add-ons | `bloodline-cli`, `tools/`, `skills/bloodline/scripts/`, `addons/` | `sh tests/tools.sh` |
| Database profiles | [Profile guide](high_pressure/README.md) | Follow the selected profile's checks |
| Guides and website | [Guide index](guides/README.md), [site build](site/README.md) | `blood run site/build.blood && blood run site/check.blood` |
| Performance | [Benchmark instructions](bench/README.md) | Use the matching workload and a fresh output directory |

Keep root Blood commands serial. Write developer tools in Blood and keep shell wrappers thin. Run `sh tests/native_only.sh` after changing scripts, dependencies or CI. For route changes cover allowed and denied requests and review snapshot changes. See [Contributing](CONTRIBUTING.md) for full checks and port requirements.
