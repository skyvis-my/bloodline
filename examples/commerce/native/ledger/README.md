# Native settlement journal

Run `MARKET_LEDGER=true sh examples/commerce/run.sh native verify` from the
repository root. The optional adapter requires the private
[ledger schema](../../../../extensions/ledger/ledger.sql). Load
[install.sql](install.sql) after the native schema and grants, before taking
payments. The example starts with a fresh database and does no backfill.

A successful capture debits `processor_clearing` and credits
`order_receivable`. A successful refund swaps those accounts for the
refunded amount. These entries track settlement only. They do not recognize
revenue, tax, fees, payouts or store credit. Native prices use hundredths of a
currency unit. Fractional hundredths abort the transaction.

The order transaction ID is the tenant-scoped journal command ID. Reserve
`ordtrx_` for Commerce. Each allocation of a split refund gets a separate
entry. A partial capture posts one entry per capture row, and those rows, not
the empty `captured_at` stamp, keep the payment in the journal. An authorization, an outstanding delivery or a declined attempt has
no settled order transaction. A provider retry uses the same intent ID.
Only the owner installs the private settlement hook, and neither runtime role needs direct
ledger access.

Run the following as the owner. Both queries should return zero rows.
The first compares individual payments, order transactions and postings, and
also reports a payment whose live capture rows exceed its authorization or
whose succeeded refunds exceed its captures.
The second checks cached balances against both legs of the journal.

```sql
TABLE ledger.commerce_discrepancies;
SELECT t.tenant, r.*
FROM (SELECT DISTINCT tenant FROM ledger.journal) t
CROSS JOIN LATERAL ledger.reconcile(t.tenant) r;
```

[verify.sql](verify.sql) also injects a failure after posting a refund and
alters one capture row to test mismatch detection, checks that every live
capture row of a settled payment has exactly one journal entry of the right
size, and re-checks that set with the completion stamp cleared.
Use it only on the disposable
trial database. The script rolls back its changes.
