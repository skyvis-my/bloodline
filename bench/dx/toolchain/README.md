# Blood 0.0.25 on Apple Silicon

The [compiler patch](blood-0.0.25.patch) adds direct IEEE CRC32 lowering for Apple Silicon. Stock Blood declined the Bloodline fixture at `std.hash.crc32_from` and fell back to LLVM. Other architectures retain the backend refusal. The patch also emits the invariant entry instruction without constructing an assembler for each function and avoids copying unrelated environment values during daemon lookups.

Bloodline's watcher keeps the compiler output in place when `BLOOD_DEV_BACKEND=arm64`. It publishes a separate copy for the running server so a later compiler patch cannot modify that executable. Without this change the build lost its patch input at every successful restart.

## Run locally

From the framework checkout, use the local build if present or create a new one with `sh bench/dx/toolchain/build.sh /absolute/new/directory`. The script clones upstream commit `427981f4d5a53da52eaa1f70b75170bd23c2de46`, applies the patch, builds a release compiler with Blood 0.0.25, seals its library and runs the CRC probe. It needs Git, Apple Clang and an arm64 Mac. Substitute that directory for `bin/bltool` below if rebuilding.

```sh
tool="$PWD/bin/bltool"
cli="$PWD/bloodline-cli"
(
    export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store"
    export BLOOD_DEV_BACKEND=arm64 BLOOD_JOBS=8
    cd /path/to/application
    "$cli" dev --reload --hot
)
```

Keep the compiler and its sealed store together. The subshell scopes the settings to development. Other unsupported operations can still trigger LLVM fallback. Set `BLOOD_DEV_STRICT=1` to fail instead.

## Measurements

Use `sh bench/dx/toolchain/measure.sh "$tool" /tmp/new-blood-measurements` with port 18487 free. Each backend runs serially with eight compiler jobs. The [benchmark definitions](../features/EDITS.md#native-handler-changes-and-cold-builds) include source writes, actual HTTP responses and 19 checks. Each cold trial uses a new compiler store with the daemon disabled. Host caches and installed packages remain available.

| Five trials on Darwin arm64 | Median | Range |
| --- | ---: | ---: |
| [LLVM handler](results/llvm-handlers/handlers.jsonl) | 1,028 ms | 901–1,060 ms |
| [Direct handler](results/arm64-handlers/handlers.jsonl) | 353 ms | 317–488 ms |
| [LLVM cold](results/llvm-cold/cold.jsonl) | 4,187 ms | 3,875–5,033 ms |
| [Direct cold](results/arm64-cold/cold.jsonl) | 4,374 ms | 3,543–6,901 ms |
| [Direct numeric edit](results/arm64-numeric/hot.jsonl) | 60 ms | 59–70 ms |

Both backends used the same patched compiler. The comparison measures backend choice with the watcher, and machine load varied. Neither handler nor cold runs reached 200 ms. The [direct reload log](results/arm64-handlers/reloads.txt) shows 199–356 ms in the rebuild itself. The [strict probe](results/strict.txt) confirms direct code generation for the CRC test and the application. The CRC test covers 513 lengths, eight starting offsets and three seeds. Run `sh tests/reload/hot_reload.sh /tmp/new-blood-numeric` under the direct backend environment for the separate numeric regression check.

## Resident handler and native compiler follow-up

The updated patch collects C callback targets during the existing native instruction eligibility scan. It preserves frame checks and collects all callback targets before classifying functions. It leaves dependency proof validation in place. Rebuild the toolchain to include this change. The earlier measurements above used a previous patch revision.

On Darwin arm64 with eight jobs, the rebuilt compiler (`98a717ba`) ran five trials per lane. The cold lane forced direct arm64 with strict mode. The resident lane used LLVM for the host and dynamic libraries. The numeric control used installed Blood 0.0.25. Machine load varied. These measurements do not isolate the effect of the compiler change.

| End-to-end workload | Median | Range | Under 200 ms |
| --- | ---: | ---: | ---: |
| [Resident GET handler](results/resident-study/handlers.jsonl) | 730.2 ms | 583.8–772.4 ms | 0/5 |
| [Fresh database and executable](results/resident-study/cold.jsonl) | 3,153.5 ms | 2,947.6–3,253.0 ms | 0/5 |
| [Warm numeric control](results/resident-study/hot.jsonl) | 41.1 ms | 39.9–53.5 ms | 5/5 |

All 15 trials passed 19 HTTP checks each. The [resident watcher](results/resident-study/watcher.txt) spent 267–450 ms compiling and publishing each edit before the first request loaded the new library. A [separate cold profile](results/resident-study/cold-profile.txt) recorded 6,186 checks, zero standard proof replays and 1,878 ms in checking alone. Neither workload meets the 200 ms target. The resident experiment is opt-in and specific to the demo's fixed interface.

To repeat the two main runs, set `tool` to the rebuilt directory, then run from the checkout root with free port 18487 and new output directories.

```sh
(
    export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store" BLOOD_JOBS=8
    BLOOD_DEV_BACKEND=arm64 BLOOD_DEV_STRICT=1 blood run bench/dx/features/edits.blood -- /tmp/bloodline-direct-cold --cold
    blood run bench/dx/features/edits.blood -- /tmp/bloodline-resident-edits --resident
)
```

## Compiler cache and runtime measurements

The current [patch](blood-0.0.25.patch) uses Blood's existing content- and stage-keyed FFI symbol cache when selecting build roots. Frozen and verification runs retain their existing cache restrictions. A diagnostic build traced a fresh-store proof miss to a changed candidate lookup guarded by the standard-library proof. The compiler now checks those guards before decoding local bindings and opening the memo payload in the seeding step. It still rejects intersections and unreadable guards. This change does not make the proof reusable.

Bloodline now samples memory limits and cgroup paths once for both listener sizing and adaptive admission. The macOS demo consumes the boxed request in the handler and avoids reopening an unchanged marker. Keep the demo host and handler wrapper together. Set `BLOODLINE_LIVE_TIMING=1` to log library load and symbol resolution separately from compilation and publication. The end-to-end timer still includes both.

The final runs used Blood 0.0.25 build `a911d645` on Darwin arm64. Each row contains five trials. The direct and numeric rows used strict arm64. The resident rows used LLVM and verified an unchanged listener PID after each edit. The cold row used a new database and executable per trial with the daemon disabled. All 30 trials passed the same 19 HTTP checks. Only numeric edits met the target.

| Workload | Compiler jobs | Median | Range (ms) |
| --- | ---: | ---: | ---: |
| [Resident](results/loader-timing/parallel/resident-j4.jsonl) | 4 | 258.5 ms | 222.8–296.9 |
| [Resident](results/loader-timing/parallel/resident-j2.jsonl) | 2 | 294.6 ms | 222.2–308.0 |
| [Resident](results/loader-timing/resident/resident.jsonl) | 8 | 302.5 ms | 277.1–507.1 |
| [Direct handler rebuild](results/loader-timing/direct/direct.jsonl) | 8 | 534.0 ms | 525.0–578.1 |
| [Cold build](results/loader-timing/cold/cold.jsonl) | 8 | 2,772.0 ms | 2,731.6–3,319.1 |
| [Numeric edit](results/loader-timing/numeric/numeric.jsonl) | 8 | 62.1 ms | 55.6–69.2 |

In the [four-job trace](results/loader-timing/parallel/resident-j4.txt), publishing an edit took 161–214 ms and loading it took 33–40 ms. Generation 1 is untimed startup. Load time varied considerably. An [earlier eight-job run](results/loader-timing/resident/resident-earlier.txt) spent 274–743 ms loading each edited library, with a [571.5 ms median end to end](results/loader-timing/resident/resident-earlier.jsonl) and [2,987.4 ms for cold builds](results/loader-timing/cold/cold-earlier.jsonl). The runs do not isolate a causal speedup. Worker defaults are unchanged.

A [separate cold profile](results/loader-timing/cold/cold-profile.txt) recorded zero proof replays, 6,185 checks, 1,334 ms checking and 705 ms emitting code. Both stages individually exceed the end-to-end target. Reproducing a cold build requires a fresh database even when an application has been built previously.

Run `sh bench/dx/toolchain/measure.sh "$tool" /tmp/new-blood-matrix` for the eight-job matrix. To repeat the worker experiment with the same rebuilt toolchain, run these commands from the framework checkout.

```sh
(
    export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store" BLOODLINE_LIVE_TIMING=1
    for jobs in 4 2; do
        BLOOD_JOBS="$jobs" blood run bench/dx/features/edits.blood -- "/tmp/new-resident-$jobs" --resident
    done
)
```

## Package loading and arm64 follow-up

The latest [compiler patch](blood-0.0.25.patch) validates each parsed checkout lock once and keeps its source text for diagnostics. It moves the partitioned dependency lists into the production and test locks. The arm64 emitter reuses aliases across relocations and moves staged function bodies into the patch directory. The [edit harness](../features/EDITS.md#native-handler-changes-and-cold-builds) now uses a native readiness probe for the changed GET. It still checks health, all 18 protected cases, the listener PID in resident mode, and OpenAPI outside the timer.

Use [compare.sh](compare.sh) with two compiler directories containing their own sealed stores, a free port 18487 and a new output directory.

```sh
sh bench/dx/toolchain/compare.sh bin/bltool4 bin/bltool5 /tmp/blood-compare
```

The comparison used build `a911d645` and candidate `f1f1b312` on Darwin arm64. Both used the same probe, four jobs for resident edits with Apple Clang and eight jobs for cold builds with strict direct arm64. The cold runs use a new database and executable with the daemon disabled. Order was reversed between lanes. Each cell shows the median of five end-to-end trials and the observed range in milliseconds. Concurrent work on this machine produced substantial variation, recorded in the [run log](results/compiler-comparison/comparison/comparison.txt). The original 15-second watcher setup limit expired before the first run could serve health. The retry allowed 90 seconds for untimed startup only.

| Workload | Previous | Candidate |
| --- | ---: | ---: |
| Resident GET | [814.2 (713.4–1,917.3)](results/compiler-comparison/before/before-resident.jsonl) | [557.8 (512.8–2,721.4)](results/compiler-comparison/after/after-resident.jsonl) |
| Cold build | [7,135.3 (4,589.1–15,014.1)](results/compiler-comparison/before/before-cold.jsonl) | [6,599.1 (3,886.6–8,166.0)](results/compiler-comparison/after/after-cold.jsonl) |

Neither lane reached 200 ms. The [candidate watcher](results/compiler-comparison/after/after-resident.txt) took 395–1,049 ms to publish each edited handler before loading it. A [separate profile](results/compiler-comparison/cold/cold-profile.txt) showed 6,185 checks, no standard proof replay, 2,517 ms checking and 1,674 ms emitting. [Arm64 detail](results/compiler-comparison/cold/cold-arm64.txt) includes 533 ms verifying and 412 ms projecting code. These figures overlap the outer emit stage.

Earlier candidate trials used the same HTTP probe. Four-job resident medians were [549.1 ms with Apple Clang](results/compiler-comparison/initial-clang/initial-clang.jsonl) and [663.0 ms with in-process LLVM 23.1.8](results/compiler-comparison/initial-llvm/initial-llvm.jsonl). The latter was enabled only for the experiment. Eight-job medians were [3,682.2 ms cold](results/compiler-comparison/initial-cold/initial-cold.jsonl), [1,328.2 ms for direct handler edits](results/compiler-comparison/initial-direct/initial-direct.jsonl) and [112.6 ms for numeric edits](results/compiler-comparison/initial-num/initial-num.jsonl). All 45 completed trials passed 19 HTTP checks each. The load and timing variability prevent a reliable estimate of the compiler changes' effect.

## Load development objects with LLVM ORC

This optional path requires the patched compiler above, its matching standard store and an arm64 LLVM 23 shared library. Use a trusted local workspace. The compiler packages Mach-O objects into a `BLORC001` bundle for `--dev --emit dylib`. The demo host loads those objects with LLJIT and resolves Blood runtime symbols against the host. **Scope the setting to this demo.** While enabled, the output is a private object bundle even if its filename ends in `.dylib`. It cannot be loaded with `dlopen` or distributed as a normal library.

Set `tool` to the build directory and `llvm` to the absolute path of the LLVM library, then run from the framework checkout.

```sh
(
    export PATH="$tool:$PATH" BLOOD_STD_STORE="$tool/std-store"
    export BLOOD_LIBLLVM="$llvm" BLOOD_DEV_CC=libllvm BLOOD_DEV_ORC=1
    export BLOODLINE_LIVE_TIMING=1 BLOOD_JOBS=8
    sh tests/reload/resident_reload.sh
    sh tests/reload/resident_reload.sh --logic
    blood run bench/dx/features/edits.blood -- "$PWD/bin/orc-handler" --resident
    blood run bench/dx/features/edits.blood -- "$PWD/bin/orc-lookup" --logic
)
```

Use new output directories each time. Each edit includes the save, compilation, loading, the authenticated changed response, public health and 18 protected checks. The harness also checks the listener PID and reads OpenAPI outside the timer. A separate LLJIT instance retains each generation until the worker exits. The demo sets a 256 MiB memory budget in ORC mode to accommodate LLVM and keeps adaptive admission enabled. Restart on host changes or after 128 generations. This experiment changes neither the standalone executable build nor the fresh-database benchmark.

### End-to-end results for compiler 797bfca8

Darwin arm64, Blood 0.0.25, LLVM 23.1.8 and eight build jobs. The [full HTTP handler](results/orc/baseline/resident.jsonl) took 263.5 ms at the median with the default compiler daemon budget. Its [loader timings](results/orc/baseline/resident.txt) were below 9 ms per edit. The [isolated lookup](results/orc/baseline/logic.jsonl) took 135.6 ms at the median, with all five edits below 200 ms. The [standalone cold run](results/orc/baseline/cold.jsonl) used strict arm64, a new database per trial and no daemon or ORC. Its median was 3,260.3 ms.

To retain more compiler state for the full handler, add `export BLOOD_DAEMON_MAX_MB=3072 BLOOD_DAEMON_IDLE_MS=30000` inside the subshell before starting a new workspace. This raises the daemon RSS ceiling to 3 GiB and sets its idle timeout to 30 seconds. The [first](results/orc/retention/retain.jsonl), [second](results/orc/retention/retain2.jsonl) and [third](results/orc/retention/retain3.jsonl) full-handler runs had medians of 199.4, 202.1 and 192.8 ms. Across the 15 edits, 8 finished below 200 ms and the slowest took 288.9 ms. The pooled median was 199.4 ms. Machine load varied across runs. These measurements cover the five demo edits and do not establish a latency bound for arbitrary code.
