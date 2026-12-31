-- Optional, after 08_business_claims. Install as the schema owner.
-- Grant EXECUTE only to the application role after installation.
BEGIN;
CREATE OR REPLACE FUNCTION hp.state_once_v1(
  p_tenant text, p_subject text, p_resource text, p_key text, p_expected bigint,
  p_target boolean, p_business text, p_event text, p_deadline_ms bigint
) RETURNS text LANGUAGE plpgsql VOLATILE STRICT SECURITY INVOKER
SET search_path = pg_catalog, pg_temp AS $body$
DECLARE
  descriptor text := CASE WHEN p_target THEN 'v1:true' ELSE 'v1:false' END;
  intent text := CASE WHEN p_business='' THEN '' ELSE p_business||'|' END || descriptor;
  deadline timestamptz := to_timestamp(p_deadline_ms / 1000.0);
  same_intent boolean;
BEGIN
  IF clock_timestamp() >= deadline THEN RETURN 'expired'; END IF;
  PERFORM 1 FROM hp.grants WHERE tenant=p_tenant AND subject=p_subject
    AND resource=p_resource AND permission='project.state.write' AND enabled FOR SHARE;
  IF NOT FOUND THEN RETURN 'denied'; END IF;

  INSERT INTO hp.receipts(tenant,subject,operation,request_key,resource,expected,semantic)
    VALUES(p_tenant,p_subject,'project.state',p_key,p_resource,p_expected,intent)
    ON CONFLICT (tenant,subject,operation,request_key) DO NOTHING;
  IF NOT FOUND THEN
    -- VOLATILE gives this lookup a fresh snapshot after a concurrent reservation.
    SELECT resource=p_resource AND expected=p_expected AND semantic=intent INTO same_intent
      FROM hp.receipts WHERE tenant=p_tenant AND subject=p_subject
      AND operation='project.state' AND request_key=p_key;
    IF NOT FOUND THEN RETURN 'unknown'; END IF;
    IF same_intent THEN RETURN 'replayed'; END IF;
    RETURN 'conflict';
  END IF;

  IF p_business<>'' THEN
    INSERT INTO hp.business_claims(tenant,operation,resource,business_id)
      VALUES(p_tenant,'project.state',p_resource,p_business)
      ON CONFLICT (tenant,operation,resource,business_id) DO NOTHING;
    IF NOT FOUND THEN RAISE SQLSTATE 'BL001'; END IF;
  END IF;
  UPDATE hp.projects SET archived=p_target,version=version+1
    WHERE tenant=p_tenant AND id=p_resource AND version=p_expected
      AND archived<>p_target AND NOT deleted;
  IF NOT FOUND THEN RAISE SQLSTATE 'BL002'; END IF;

  INSERT INTO hp.audit(tenant,subject,operation,request_key,resource,expected,semantic)
    VALUES(p_tenant,p_subject,'project.state',p_event,p_resource,p_expected,'');
  IF NOT FOUND THEN RAISE EXCEPTION 'missing audit'; END IF;
  INSERT INTO hp.outbox(tenant,subject,operation,request_key,resource,expected,semantic,event_id)
    VALUES(p_tenant,p_subject,'project.state',p_event,p_resource,p_expected,descriptor,p_event);
  IF NOT FOUND THEN RAISE EXCEPTION 'missing outbox'; END IF;
  IF clock_timestamp() >= deadline THEN RAISE SQLSTATE 'BL003'; END IF;
  RETURN 'applied';
-- PostgreSQL rolls back the entire block before entering any handler.
EXCEPTION
  WHEN SQLSTATE 'BL001' THEN RETURN 'conflict';
  WHEN SQLSTATE 'BL002' THEN RETURN 'stale';
  WHEN SQLSTATE 'BL003' THEN RETURN 'expired';
END
$body$;
REVOKE ALL ON FUNCTION hp.state_once_v1(text,text,text,text,bigint,boolean,text,text,bigint) FROM PUBLIC;
COMMIT;
