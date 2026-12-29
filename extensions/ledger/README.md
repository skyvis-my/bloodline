# Financial ledger

This optional integration has two independent parts. [Banking](../../examples/banking/README.md)
uses both. [Commerce](../../examples/commerce/native/ledger/README.md) enables
the settlement journal with `MARKET_LEDGER=true`. The default HTTP library
and CLI starter install neither part.

## Money and payment state

Stage [the package](package.blood), [money](money.blood), [identifiers](ids.blood)
[payment states](payments.blood) and [journal types](journal.blood) together as a Blood workspace member.
The consumer declares a dependency on `ledger`. Use checked integer minor
units and keep the currency type throughout the calculation.

```blood
let .Ok(total) = ledger.myr(2568) else { return .Err(.Invalid) }
let .Ok(fee) = ledger.myr(568) else { return .Err(.Invalid) }
let .Ok(net) = ledger.subtract(total, fee) else { return .Err(.Invalid) }
```

Use `positiveMyr(code, units)` or `positiveUsd(code, units)` for payment input.
Each checks the exact currency code before accepting a positive amount.
Use `exceeds(amount, limit)` to compare amounts in the same currency. Extract
minor units only when writing to an external system.

The Blood package supports MYR and USD. The SQL journal accepts any three
uppercase ASCII letters as a currency code. Conversions require a separate explicit
exchange-rate and rounding policy. A linear payment handle tracks a local
transition. Transitions consume it even on failure. Reconstruct current
authority from durable state before acting. The typed refund helper covers a
full refund only. Commerce handles partial refunds in its own transaction.

## Transfer review in Blood

Construct a `Balanced<C>` with `balanced(debit, credit, amount)`. The two
accounts must differ. Both legs share one positive amount in currency `C`.
Banking uses this check when accepting new proposals and reservations.

For an in-process review, pass a verified maker, transfer ID, beneficiary
version and balanced pair to `propose`. Pass the resulting linear proposal
and a distinct checker from the same tenant to `approve`. Call `consume`
with the linear approval, both current principals, transfer ID, beneficiary
version and live pair. A change to any of them fails and consumes the handle.

The `maker` and `checker` constructors label canonical IDs supplied by a trusted
adapter. They cannot authenticate a user or check current database membership.
Reconstruct roles under the posting transaction's locks. Across requests,
[PostgreSQL controls](../controls/README.md) own the approval, deadline,
daily limit and one-use check. An in-memory pair alone grants no posting rights.

## Posting

Install [ledger.sql](ledger.sql) once with `psql -X -1 -v ON_ERROR_STOP=1 -f
extensions/ledger/ledger.sql` as a dedicated owner in a fresh database.
Keep direct privileges private. Expose narrowly scoped wrappers that authorize
the principal, lock the affected resources and check available funds.
The ledger accepts signed balances. It cannot decide who may borrow.

```sql
BEGIN;
SELECT ledger.post('demo','transfer-1','MYR','alice','bob',500);
SELECT ledger.reverse('demo','undo-1','transfer-1');
SELECT * FROM ledger.reconcile('demo');
ROLLBACK;
```

One journal row records two equal legs, in one currency. Balance is credits
minus debits. Exact replays return the original journal ID. Reusing a key
with changed terms fails. Reversals append a new row. Application permissions
and triggers prevent normal mutation. The database owner remains trusted.
Reconciliation rebuilds cached balances from the journal. Independent source
records are still needed to detect an omitted payment.

## Local qualification

Run `sh tests/financial.sh` from the repository root. It requires Blood 0.0.26,
PostgreSQL server and client tools including pgbench, pg_basebackup and
pg_verifybackup, OpenSSL and curl. Use a non-root account. Choose free ports
with BANK_PORT, BANK_DB_PORT, SHOP_PORT and PGPORT.

```sh
sh tests/financial.sh > financial.jsonl 2> financial.log
```

Require exit zero, six passing gates and the final completion record. Preserve
the logs with the source revision and any local diff. [Recovery](../../examples/banking/qualification/README.md)
checks acknowledged entries across a crash, local standby promotion and physical
restore. Each measured phase must complete within five minutes. The drill
does not certify regional recovery, institutional controls or compliance.
