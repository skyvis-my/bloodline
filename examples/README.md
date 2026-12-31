# Examples

Run commands from the repository root with Blood 0.0.28.

Start the [minimal API](sample/minimal.blood) with `blood run sample.minimal.main`.
In another terminal, run `curl http://127.0.0.1:18487/books/7` to get `{"id":7,"title":"Frankenstein","author":"Mary Shelley"}`.

For extension and pack examples, [install their dependencies](extensions/README.md#run-an-extension-or-pack) once with `blood run examples/install.blood`. Then run `blood run` inside any example directory.

| Start here | Purpose | Command |
| --- | --- | --- |
| [Sample](sample/main.blood) | Follow a Bloodline request through route registration, authorization and handling. | `blood run sample.main` |
| [Plain HTTP](plain/main.blood) | Compare the same benchmark workload using Blood’s HTTP server directly. | `blood run plain.main` |
| [Extensions and packs](extensions/README.md) | Serve a book catalog with gzip and conditional reads. | `cd examples/extensions/packs/response-optimization && blood run` |
| [PostgreSQL APIs](extensions/POSTGRES.md) | Run Borm, Critical receipt lookup and a versioned command service. | Follow the disposable database walkthrough. |
| [Critical](critical/README.md) | Exercise versioned writes, receipt recovery and transactional delivery. | `sh examples/critical/setup.sh ../commands` |
| [Collaboration](collaboration/README.md) | Exercise guarded posts, conditional reads, retries and live event streams on loopback. | `sh examples/collaboration/verify.sh` |
| [Commerce](commerce/README.md) | Exercise Market and Shop against a disposable PostgreSQL database with external Borm. | `sh examples/commerce/run.sh verify` |
| [Banking](banking/README.md) | Post approved transfers, reserve funds and reconcile a disposable ledger. | `sh examples/banking/run.sh verify` |

Sample and Plain are members of the [root workspace](../workspace.blood). Commerce builds in its own temporary workspace. See the [benchmark guide](../bench/README.md) for matched performance runs.
