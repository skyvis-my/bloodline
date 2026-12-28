# API comparison

Run these commands at the repository root with Blood 0.0.25, Clang and curl. The full comparison also uses Node, npm and Bun. Choose a new output directory and leave loopback port 18487 free.

```sh
sh bench/dx/features/run.sh bin/orders-local --bloodline-only
npm ci --ignore-scripts --prefix bench/dx
sh bench/dx/features/run.sh bin/orders-matrix
blood run bench/dx/features/contracts.blood -- --report bin/orders-matrix
```

The [runner](run.sh) creates a standalone Blood workspace, replaces its demo application with the [orders fixture](bloodline.blood) and starts one application at a time. The [native client](contracts.blood) batches curl transfers and validates typed JSON responses, headers and status. The [scenarios](scenarios.jsonl) use synthetic identities. See [results](CONTRACTS.md).

Historical edit and restart runs under this directory used an earlier cohort and timing protocol. Keep them separate from the current conformance matrix.

[Edit and restart commands](EDITS.md) · [Native edit results](native/report.md) · [66 trial records](native/runs.jsonl)

The native edit run shared the host with builds and tests. Five peers receive a new bound as a launch argument. Their preparation times exclude a source edit. See the edit guide before interpreting differences in timing.
