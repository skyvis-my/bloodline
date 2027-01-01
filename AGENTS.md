# Working on Bloodline

Follow the [design principles](guides/project/DESIGN_PRINCIPLES.md) when making or reviewing changes. Keep Bloodline secure by default. Use the [project goals](guides/project/PROJECT_GOALS.md) to choose success criteria and verify outcomes.

Use [/design-principles](.agents/skills/design-principles/SKILL.md) for trade-offs and [/project-goals](.agents/skills/project-goals/SKILL.md) for measurements. The five principles and 8/8 target are approved.

Use [/empirical-research](.agents/skills/empirical-research/SKILL.md) to evaluate new proposals against these principles, relevant skills and reproducible checks.

Use [/security-regression](.agents/skills/security-regression/SKILL.md) to research current web API framework CVEs, add the case beside the code that owns the boundary, and run `blood run tools/security_regression.blood` to completion. Keep its bounds fixed.

Run commands from this directory with Blood 0.0.29. Start with `git status --short` and the relevant source and tests. Use `git grep` for tracked files. Skip `bin/` (local builds and a separate compiler checkout) and generated HTML in `docs/` during source searches.

Use `workspace.blood` to identify the root packages. Keep library behavior
and its unit tests together in `bloodline/`. Use `examples/sample/` for the reference
API, `examples/plain/` for the bare-server baseline, `examples/` for standalone
applications, `extensions/` for optional modules, integrations and packs and `tests/` for
cross-package checks. Edit website inputs in `guides/site/` and the guide sources
listed by its build. Put new local benchmark runs under `bench/local/`.

| Task | Start here | Verify |
| --- | --- | --- |
| HTTP library | `bloodline/` and adjacent `*_tests.blood` | `blood test` |
| Example routes and contracts | `examples/sample/`, `tests/routes.txt`, `tests/public-allowlist.txt` | `sh tests/verify.sh` |
| CLI, starters and extensions | `bloodline-cli`, `tools/`, `tools/skills/bloodline/scripts/`, `extensions/` | `sh tests/tools.sh` |
| Borm and Critical | [Starter guide](extensions/borm/README.md) | Follow the selected profile's checks |
| Guides and website | [Guide index](guides/README.md), [site build](guides/site/README.md) | `blood run guides/site/build.blood && blood run guides/site/check.blood` |
| Performance | [Benchmark instructions](bench/README.md) | Use the matching workload and a fresh output directory |

Keep root Blood commands serial. Write developer tools in Blood and keep shell wrappers thin. Run `sh tests/native_only.sh` after changing scripts, dependencies or CI. For route changes cover allowed and denied requests and review snapshot changes. See [Contributing](CONTRIBUTING.md) for full checks and port requirements.
