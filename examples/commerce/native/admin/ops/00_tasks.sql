-- Critical inbox and task contracts, with native notification routing installed separately.


CREATE TABLE critical.inbox (
    tenant     text   NOT NULL,
    consumer   text   NOT NULL,
    event_id   text   NOT NULL,
    digest     bytea  NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, consumer, event_id),
    CHECK (btrim(tenant) <> '' AND btrim(consumer) <> '' AND btrim(event_id) <> ''),
    CHECK (octet_length(tenant) <= 96 AND octet_length(consumer) <= 150 AND octet_length(event_id) <= 150)
);

CREATE INDEX inbox_age_idx ON critical.inbox (applied_at);

CREATE FUNCTION critical.retire_inbox(t text, subscriber text, before_time timestamptz, batch_size integer)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE removed integer;
BEGIN
    IF before_time IS NULL OR before_time >= statement_timestamp()
       OR batch_size IS NULL OR batch_size NOT BETWEEN 1 AND 1000 THEN
        RAISE EXCEPTION 'invalid inbox retirement window' USING ERRCODE='22023';
    END IF;
    WITH oldest AS (
        SELECT tenant,consumer,event_id FROM critical.inbox
        WHERE tenant=t AND consumer=subscriber AND applied_at<before_time
        ORDER BY applied_at,event_id LIMIT batch_size FOR UPDATE SKIP LOCKED
    )
    DELETE FROM critical.inbox i USING oldest o
    WHERE (i.tenant,i.consumer,i.event_id)=(o.tenant,o.consumer,o.event_id);
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END $$;
REVOKE ALL ON FUNCTION critical.retire_inbox(text,text,timestamptz,integer) FROM PUBLIC;
CREATE TABLE critical.tasks (
    task_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant text NOT NULL CHECK (octet_length(tenant) BETWEEN 1 AND 96),
    stream text NOT NULL CHECK (octet_length(stream) BETWEEN 1 AND 150),
    run_id text NOT NULL CHECK (octet_length(run_id) BETWEEN 1 AND 150),
    position integer NOT NULL CHECK (position BETWEEN 1 AND 256),
    action text NOT NULL CHECK (octet_length(action) BETWEEN 1 AND 150),
    payload jsonb NOT NULL,
    state text NOT NULL DEFAULT 'ready' CHECK (state IN ('ready','leased','done','quarantined')),
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 8),
    available_at timestamptz NOT NULL DEFAULT now(),
    token uuid,
    leased_at timestamptz,
    first_attempt timestamptz,
    result jsonb,
    failure_code text CHECK (failure_code IN ('lease_exhausted','retry_exhausted','quarantine','discarded')),
    UNIQUE (tenant,stream,run_id,position),
    CHECK ((state='leased')=(token IS NOT NULL)),
    CHECK ((state='leased')=(leased_at IS NOT NULL))
);
CREATE INDEX tasks_ready ON critical.tasks(tenant,stream,available_at,task_id)
    WHERE state IN ('ready','leased');

CREATE FUNCTION critical.schedule_run(t text, s text, r text, plan jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
    IF t IS NULL OR s IS NULL OR r IS NULL OR btrim(t)='' OR btrim(s)='' OR btrim(r)=''
       OR jsonb_typeof(plan) IS DISTINCT FROM 'array' OR s LIKE 'event:%' THEN RETURN 'invalid'; END IF;
    IF jsonb_array_length(plan) NOT BETWEEN 1 AND 256 OR EXISTS (
        SELECT FROM jsonb_array_elements(plan) x WHERE jsonb_typeof(x->'action') IS DISTINCT FROM 'string'
        OR btrim(x->>'action')='' OR NOT x ? 'payload' OR x - 'action' - 'payload' <> '{}'
    ) THEN RETURN 'invalid'; END IF;
    INSERT INTO critical.tasks(tenant,stream,run_id,position,action,payload)
      VALUES (t,s,r,1,plan->0->>'action',plan->0->'payload')
      ON CONFLICT (tenant,stream,run_id,position) DO NOTHING;
    IF NOT FOUND THEN
        IF (SELECT jsonb_agg(jsonb_build_object('action',action,'payload',payload) ORDER BY position)
            FROM critical.tasks WHERE tenant=t AND stream=s AND run_id=r) = plan
        THEN RETURN 'replayed'; END IF;
        RETURN 'conflict';
    END IF;
    INSERT INTO critical.tasks(tenant,stream,run_id,position,action,payload)
        SELECT t,s,r,i,x->>'action',x->'payload' FROM jsonb_array_elements(plan) WITH ORDINALITY q(x,i)
        WHERE i>1;
    RETURN 'applied';
END $$;

CREATE FUNCTION critical.take_task(t text, s text, seconds integer)
RETURNS SETOF critical.tasks LANGUAGE plpgsql AS $$
DECLARE picked uuid;
BEGIN
    IF seconds IS NULL OR seconds NOT BETWEEN 1 AND 300 THEN
        RAISE EXCEPTION 'invalid lease duration' USING ERRCODE='22023';
    END IF;
    LOOP
    SELECT q.task_id INTO picked FROM critical.tasks q
      WHERE q.tenant=t AND q.stream=s AND q.state IN ('ready','leased') AND q.available_at<=clock_timestamp()
        AND NOT EXISTS (SELECT FROM critical.tasks prior WHERE prior.tenant=q.tenant
            AND prior.stream=q.stream AND prior.run_id=q.run_id AND prior.position<q.position AND prior.state<>'done')
      ORDER BY q.available_at,q.task_id LIMIT 1 FOR UPDATE OF q SKIP LOCKED;
    IF NOT FOUND THEN RETURN; END IF;
    UPDATE critical.tasks SET state='quarantined', token=NULL, leased_at=NULL, available_at=clock_timestamp(), failure_code='lease_exhausted' WHERE task_id=picked AND attempts>=8;
    EXIT WHEN NOT FOUND;
    END LOOP;
    RETURN QUERY UPDATE critical.tasks SET state='leased', token=gen_random_uuid(), leased_at=clock_timestamp(),
        first_attempt=coalesce(first_attempt,clock_timestamp()),
        attempts=attempts+1,available_at=clock_timestamp()+make_interval(secs=>seconds)
        WHERE task_id=picked RETURNING *;
END $$;

CREATE FUNCTION critical.renew_task(t text, task uuid, lease uuid, seconds integer)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
    IF seconds IS NULL OR seconds NOT BETWEEN 1 AND 300 THEN
        RAISE EXCEPTION 'invalid lease duration' USING ERRCODE='22023';
    END IF;
    UPDATE critical.tasks SET available_at=greatest(available_at,clock_timestamp()+make_interval(secs=>seconds))
    WHERE tenant=t AND task_id=task AND state='leased' AND token=lease
        AND available_at>clock_timestamp()
        AND clock_timestamp()+make_interval(secs=>seconds)<=leased_at+interval '15 minutes';
    RETURN FOUND;
END $$;

CREATE FUNCTION critical.settle_task(t text, task uuid, lease uuid, outcome text, answer jsonb)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
    IF outcome IS NULL OR outcome NOT IN ('done','retry','quarantine') THEN RETURN false; END IF;
    UPDATE critical.tasks SET token=NULL, leased_at=NULL,
        state=CASE WHEN outcome='done' THEN 'done' WHEN outcome='quarantine' OR attempts>=8 THEN 'quarantined' ELSE 'ready' END,
        failure_code=CASE WHEN outcome='quarantine' THEN 'quarantine'
            WHEN outcome='retry' AND attempts>=8 THEN 'retry_exhausted' END,
        result=CASE WHEN outcome='done' THEN answer END,
        available_at=CASE WHEN outcome='retry' AND attempts<8 THEN clock_timestamp()+make_interval(secs=>1 << (attempts-1)) ELSE clock_timestamp() END
    WHERE tenant=t AND task_id=task AND state='leased' AND token=lease AND available_at>clock_timestamp();
    RETURN FOUND;
END $$;

CREATE FUNCTION critical.consume_once(t text, subscriber text, event text, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE fingerprint bytea;
BEGIN
    IF body IS NULL THEN RETURN 'invalid'; END IF;
    fingerprint := sha256(convert_to(body::text,'UTF8'));
    INSERT INTO critical.inbox(tenant,consumer,event_id,digest) VALUES(t,subscriber,event,fingerprint)
        ON CONFLICT DO NOTHING;
    IF FOUND THEN RETURN 'applied'; END IF;
    IF EXISTS (SELECT FROM critical.inbox WHERE tenant=t AND consumer=subscriber AND event_id=event AND digest=fingerprint)
        THEN RETURN 'replayed'; END IF;
    RETURN 'conflict';
END $$;

ALTER FUNCTION critical.take_task(text,text,integer) SECURITY DEFINER;
ALTER FUNCTION critical.take_task(text,text,integer) SET search_path=pg_catalog;
ALTER FUNCTION critical.renew_task(text,uuid,uuid,integer) SECURITY DEFINER;
ALTER FUNCTION critical.renew_task(text,uuid,uuid,integer) SET search_path=pg_catalog;
ALTER FUNCTION critical.settle_task(text,uuid,uuid,text,jsonb) SECURITY DEFINER;
ALTER FUNCTION critical.settle_task(text,uuid,uuid,text,jsonb) SET search_path=pg_catalog;
ALTER FUNCTION critical.consume_once(text,text,text,jsonb) SECURITY DEFINER;
ALTER FUNCTION critical.consume_once(text,text,text,jsonb) SET search_path=pg_catalog;
ALTER FUNCTION critical.schedule_run(text,text,text,jsonb) SECURITY DEFINER;
ALTER FUNCTION critical.schedule_run(text,text,text,jsonb) SET search_path=pg_catalog;
REVOKE ALL ON FUNCTION critical.take_task(text,text,integer),
    critical.renew_task(text,uuid,uuid,integer),
    critical.settle_task(text,uuid,uuid,text,jsonb),
    critical.consume_once(text,text,text,jsonb),
    critical.schedule_run(text,text,text,jsonb) FROM PUBLIC;

CREATE VIEW critical.task_metrics AS
SELECT CASE WHEN stream LIKE 'event:%' THEN 'event' ELSE 'workflow' END AS kind,
    state, count(*) AS tasks, sum(attempts) AS attempts,
    count(*) FILTER (WHERE failure_code='lease_exhausted') AS exhausted_leases,
    count(*) FILTER (WHERE state='leased' AND available_at<=now()) AS expired_leases,
    max(greatest(0,extract(epoch FROM now()-available_at))) FILTER (WHERE state='ready') AS oldest_ready_seconds
FROM critical.tasks GROUP BY 1,2;

CREATE VIEW critical.command_metrics AS
SELECT date_trunc('hour',created_at,'UTC') AS hour,
    CASE WHEN operation IN ('POST','DELETE','checkout') THEN operation ELSE 'other' END AS operation,
    count(*) AS committed, count(command_id) AS keyed
FROM critical.journal GROUP BY 1,2;

CREATE FUNCTION critical.consume_leased(t text, subscriber text, task uuid, lease uuid, body jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    PERFORM 1 FROM critical.tasks WHERE tenant=t AND task_id=task AND state='leased'
        AND token=lease AND available_at>clock_timestamp() AND payload=body FOR UPDATE;
    IF NOT FOUND THEN RETURN 'stale'; END IF;
    RETURN critical.consume_once(t,subscriber,task::text,body);
END $$;
REVOKE ALL ON FUNCTION critical.consume_leased(text,text,uuid,uuid,jsonb) FROM PUBLIC;

GRANT SELECT (tenant, stream, run_id, position, state, attempts, available_at,
    first_attempt, action, failure_code) ON critical.tasks TO shop;
