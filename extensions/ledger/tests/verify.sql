BEGIN;
SET LOCAL ROLE ledger_owner;
\ir replay.sql
\ir reversals.sql
\ir immutable.sql
\ir validation.sql
\ir scope.sql
\ir overflow.sql
\ir reconciliation.sql
ROLLBACK;

CREATE ROLE ledger_writer NOLOGIN;
GRANT USAGE ON SCHEMA ledger TO ledger_writer;
GRANT EXECUTE ON FUNCTION ledger.post(text,text,text,text,text,bigint) TO ledger_writer;
SET ROLE ledger_writer;
DO $$
BEGIN
    IF EXISTS (
        SELECT FROM pg_proc p WHERE p.pronamespace = 'ledger'::regnamespace
          AND p.proname <> 'post' AND has_function_privilege(current_user,p.oid,'EXECUTE')
    ) OR has_table_privilege(current_user, 'ledger.journal', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
      OR has_table_privilege(current_user, 'ledger.balances', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE') THEN
        RAISE EXCEPTION 'writer has excess privileges';
    END IF;
    PERFORM ledger.post('writer','post','USD','cash','sales',1);
END
$$;
RESET ROLE;
CREATE SEQUENCE race_id;
