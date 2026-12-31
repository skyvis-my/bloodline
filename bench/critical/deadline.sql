-- Only the disposable low-concurrency cluster. Delay the final insert past
-- the supplied deadline and check the result before rolling back test DDL.
BEGIN;
CREATE FUNCTION hp.bench_delay() RETURNS boolean LANGUAGE plpgsql VOLATILE AS $$
BEGIN
  PERFORM pg_sleep(0.15);
  RETURN true;
END
$$;
ALTER TABLE hp.outbox ADD CONSTRAINT delay_test_event CHECK (hp.bench_delay()) NOT VALID;
SET LOCAL ROLE reader;
SELECT hp.state_once_v1('test0','worker0','item0','late-write',2,false,'late-write',
  'ffffffffffffffffffffffffffffffff',(extract(epoch FROM clock_timestamp())*1000)::bigint+75);
RESET ROLE;
SELECT count(*),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),
       (SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims)
FROM hp.projects WHERE version=2 AND archived;
ROLLBACK;
