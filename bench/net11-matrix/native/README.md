# Native benchmark driver rerun

[87 measurements](RESULTS.md) · [Method and commands](../README.md) · [Environment](env.jsonl) · [Previous run](../RESULTS.md)

The HTTP servers use the pinned Bloodline revision 842b244 and .NET 11. The scaffold test uses the migrated Blood CLI. Builds and tests shared the M4 Pro during this run. Short trials varied considerably. Each 60-second result represents one run. The report retains socket errors from the high-concurrency bursts.

Rebuild the table from this directory's raw records at the repository root.

```sh
sh bench/report.sh matrix bench/net11-matrix/native | diff - bench/net11-matrix/native/RESULTS.md
```
