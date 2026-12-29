CREATE ROLE ledger_owner NOLOGIN;
GRANT CREATE ON DATABASE postgres TO ledger_owner;
SET ROLE ledger_owner;
\ir ../ledger.sql
