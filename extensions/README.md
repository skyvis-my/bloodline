# Bloodline extensions

Choose a starter for the application layout, individual extensions for optional APIs, and packs for commonly used combinations. The default REST starter includes core APIs only. See the [generated catalog](CATALOG.md) for pack membership and extension requirements.

Typed business operations ship in core. Follow the [operation guide](operations/README.md) and enable the operations extension for audited writes, projections and recovery.

The [ledger](ledger/README.md) and [approval controls](controls/README.md) are optional financial integrations. A database owner installs their SQL explicitly. They are outside the CLI catalog. Run `sh tests/financial.sh` to qualify both with the banking and commerce examples.

Try the [minimal HTTP APIs](../examples/extensions/README.md). From the checkout, run `blood run examples/install.blood` once. Then run `cd examples/extensions/packs/response-optimization && blood run` and request `http://127.0.0.1:18487/books` to try gzip and conditional reads.

From the Bloodline checkout, create an application with one or more packages of related capabilities. The Borm starter and Critical example use the [pinned Borm packages](borm/README.md).

```sh
./bloodline-cli new inventory --starter borm
./bloodline-cli new shop --pack critical-service
./bloodline-cli new assets --starter minimal --pack uploads --pack response-optimization
```

Use `./bloodline-cli new projects --with multi-tenant` for [tenant isolation](multi-tenant/README.md) from guarded HTTP requests through Borm to PostgreSQL. This extension requires a matching local Borm checkout. It changes the schema, so select it at creation time.

In an existing workspace, inspect installed extensions and packs, then enable the capability you need. Webhooks bring in their HTTP receipts dependency automatically.

```sh
bloodline-cli extensions list
bloodline-cli packs list
bloodline-cli extensions enable webhooks
bloodline-cli packs enable response-optimization
```

Use `extensions enable critical` for the standalone runtime, or `packs enable critical-service` for the command-service package without migrations in an existing standard API. See the [Critical setup guide](critical/README.md).

Generated applications track explicit extensions and selected packs in `.bloodline-extensions`. Remove references to the files you plan to remove, then use `packs disable NAME` or `extensions disable NAME`. Disabling a pack keeps modules required by other selections. If disabling an individual extension would break another selection, the CLI reports which selection still requires it.

In applications that predate this file, the CLI recognizes the older complete Critical service as the `critical-service` pack and preserves other installed extensions, including HTTP receipts, as explicit selections. The database packages in dedicated Borm starters and older Critical workspaces belong to their starter layouts.

Run `blood pkg fetch` after changing package dependencies, and commit both the generated files and the selection record.

## Update the catalog

From the repository root, regenerate the catalog after changing extension or pack definitions.

```sh
BLOODLINE_ROOT="$PWD" blood run tools/skills/bloodline/scripts/extensions.blood -- catalog > extensions/CATALOG.md
```

`sh tests/tools.sh` compares the catalog against the current definitions.
