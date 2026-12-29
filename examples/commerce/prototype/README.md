# Commerce lifecycle comparison

The [native storefront](../native/README.md) is the default. Run the following commands separately from the repository root.

```sh
sh examples/commerce/run.sh verify
sh examples/commerce/run.sh models
sh examples/commerce/run.sh prototype
```

The first command runs the HTTP and database checks. The second adds a [live comparison with Medusa](medusa/README.md). The third runs the original lifecycle trial against a fresh legacy database, then repeats the shared scenarios against a fresh native database with additional storefront tests.

[Trade](trade/) contains the Blood domain code. [Checks](checks/) contains the shared client and [SQL](sql/) contains legacy assertions and injected failures. Native assertions and failures are under [native](../native/). The old `prototype trial` and `prototype serve` commands select native storage.
