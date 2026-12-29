---
name: bloodline-local
description: Develop Bloodline itself in its source checkout. Use for local framework bugs, public API changes, CLI or starter edits, and choosing repository verification commands. For installing Bloodline in another workspace use bloodline-integration.
---

# Develop Bloodline locally

Work in the target checkout containing `bloodline-cli`, `bloodline/`, `examples/sample/` and `tests/`. Read its AGENTS.md and CONTRIBUTING.md. If the current project only consumes the library, use `$bloodline-integration` for dependency changes or `$bloodline` for app work.

1. Check `git status --short`, `blood --version` and the workspace toolchain. Run `blood pkg fetch` and `./bloodline-cli doctor`. A busy sample port affects listener tests. Identify its owner and leave unrelated processes alone.
2. Reproduce the behavior at the smallest relevant boundary. Search tracked sources with `git grep` and inspect nearby tests. For an HTTP issue use `./bloodline-cli routes` to locate a sample route and trace registration through its guard, handler and response. Skip generated HTML and the compiler checkout in bin.
3. Add a regression case only if it catches a distinct mistake. Prefer an in-memory request for routing. Exercise real transport for framing, disconnects or shutdown. For policy changes test a permitted actor, denial before side effects and an unaffected sibling.
4. Change the owning module. Keep fixtures out of the library. When changing a public signature, inspect sample callers, starter templates under tools/skills/bloodline/assets and generators under tools/skills/bloodline/scripts. Check the actual generated app after template edits.

## Locate the owner

The [source map](../../../bloodline/README.md) groups six implementation areas under one package. Search recursively. When moving files, check the starter snapshot copier, website signature index, benchmark builds and extension dependency scan. Preserve `bloodline.*` imports.

For feature generators, test the REST starter with `sh tests/dx/feature_layout.sh`. It covers extraction, duplicate names and extending a guarded folder feature. Preserve the flat `add feature` path too. For latency work, separate full rebuilds from metadata reuse and isolated handler updates using the [edit harness](../../../bench/dx/features/EDITS.md).

## Choose verification by change

Run root Blood commands serially. Start with `blood test bloodline` for library changes. Finish with `blood test`, `blood check` and `blood lint`. Add the relevant checks below.

- Run `sh tests/verify.sh` for API, sample or transport changes. Review route inventory and public allowlist differences before editing expected files.
- Run `sh tests/tools.sh` for CLI and starter behavior. Run `sh tests/native_only.sh` for scripts, dependencies and CI.
- Follow extensions/borm/README.md for the Borm starters and Critical example. Run `sh extensions/borm/verify.sh --borm` for starter contracts. Use the disposable database wrappers for live checks.
- For guides, edit the Markdown source listed in guides/site/build.blood. Run `blood run guides/site/build.blood && blood run guides/site/check.blood` and review generated changes.
- For performance work, follow bench/README.md and use fresh output directories.

Report the reproducer, behavior change, commands run and any gaps. Distinguish worktree edits from generated outputs and existing user changes.
