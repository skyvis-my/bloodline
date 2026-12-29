# Stock Blood rebuild experiments

Darwin arm64, Blood 0.0.25. Each directory holds one independent workspace run. All full-build trials write a distinct edit, build an executable, launch it, exercise health and 18 contract cases, inspect OpenAPI, then restart and repeat the HTTP checks. Total time ends after the first contract pass. The warm-up (trial −1) is excluded. The p95 uses nearest rank.

| Four compiler jobs | Median ms | p95 ms |
|---|---:|---:|
| [Baseline validation](base/runs.jsonl) | 759 | 900 |
| [Orders package validation](modular/runs.jsonl) | 749 | 864 |
| [Concrete dispatch validation](concrete/runs.jsonl) | 757 | 816 |
| [Modular handler body](handler/runs.jsonl) | 768 | 825 |
| [Modular route registration](route/runs.jsonl) | 818 | 919 |
| [Model validation helper](model/runs.jsonl) | 748 | 785 |
| [Framework validation helper](framework/runs.jsonl) | 753 | 785 |

The modular variant moves feature registration and handlers into an orders package and keeps the executable entry in api. Concrete dispatch also replaces the generic Pair adapter with a public-context HTTP layer in the private snapshot. It retains generic mounting. The route workload adds a guarded alias after warm-up and changes its path each round, checking both member and anonymous access. The model and framework workloads change a bound supplied by a separate source file in the feature or library package. They do not exercise a breaking type change.

The [resident control](logic/handlers.jsonl) uses the existing isolated logic package and a stock dynamic library. It measured 411 ms median and 497 ms p95 for handler edits including watcher detection. The host PID stays fixed. This measures a narrower change than rebuilding an application. Its early environment metadata used the default layout and edit labels. The handler rows and run command identify the actual workload.

Run from the project root with a new directory per run.

```sh
export BLOOD_DAEMON=1 BLOOD_JOBS=4
blood run bench/dx/features/edits.blood -- /tmp/base --layout baseline --rounds 30
blood run bench/dx/features/edits.blood -- /tmp/modular --layout modular --rounds 30
blood run bench/dx/features/edits.blood -- /tmp/concrete --layout concrete --rounds 30
blood run bench/dx/features/edits.blood -- /tmp/route --layout modular --edit route --rounds 30
blood run bench/dx/features/edits.blood -- /tmp/logic --logic --rounds 30
blood run bench/dx/features/edits.blood -- --report /tmp/modular
```

The other edit selectors are `handler`, `model`, `framework` and the default `validation`. Use `--budget-ms 350` to gate the median after recording all samples. CI runs functional checks by default. Setting the repository variable `BLOODLINE_REBUILD_BUDGET_MS` enables 30 baseline trials and a median gate on the hosted runner. Calibrate that value separately on Linux.

## Compiler concurrency

Repeat the baseline command with the corresponding `BLOOD_JOBS` and fresh output paths. The four-job repeat ran last. Each row reports independent medians and a nearest-rank total p95, in milliseconds.

| Jobs | Write + build | Launch to ready | Total | Total p95 |
|---|---:|---:|---:|---:|
| [1](jobs1/runs.jsonl) | 348 | 104 | 462 | 509 |
| [2](jobs2/runs.jsonl) | 333 | 105 | 450 | 585 |
| [4](jobs4/runs.jsonl) | 342 | 318 | 665 | 793 |
| [8](jobs8/runs.jsonl) | 327 | 115 | 456 | 599 |

The 350 ms goal remains open. First launch varied substantially even within the four-job repeat. The unchanged restart median was about 4 ms throughout. These sequential runs do not establish that compiler concurrency caused launch differences. Leave the compiler default intact. A framework package migration would need a larger and more consistent improvement to justify its compatibility cost.
