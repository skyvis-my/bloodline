-- Run once per worker with psql -XqAt -v worker=N -f race.sql (N from 1 to 8).
\set ON_ERROR_STOP on
\set AUTOCOMMIT on

-- Every worker races for the shared intent first, then posts in its own direction.
WITH worker AS (
    SELECT :'worker'::integer AS id
), commands AS (
    SELECT 0 AS ordinal, 'shared' AS command_id,
           'cash' AS debit_account, 'sales' AS credit_account, 10 AS amount
    UNION ALL
    SELECT ordinal, format('worker:%s:%s', id, ordinal),
           CASE WHEN id % 2 = 1 THEN 'cash' ELSE 'sales' END,
           CASE WHEN id % 2 = 1 THEN 'sales' ELSE 'cash' END,
           1
    FROM worker CROSS JOIN generate_series(1, 16) AS steps(ordinal)
)
-- \gexec runs each row left to right, committing before the next posting.
SELECT 'START TRANSACTION',
       format('SELECT %L AS command_id, ledger.post(''race'', %L, ''USD'', %L, %L, %L) AS journal_id',
              command_id, command_id, debit_account, credit_account, amount),
       'COMMIT'
FROM commands
ORDER BY ordinal
\gexec
