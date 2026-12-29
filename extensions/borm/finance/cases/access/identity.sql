DO $$
BEGIN
    IF hp.approve('t','i','checker') <> 'approved' THEN RAISE EXCEPTION 'approval'; END IF;
END;
$$;
SET LOCAL ROLE hp_api;
DO $$
BEGIN
    IF hp.api_ready() IS DISTINCT FROM true OR hp.quorum_ready() IS DISTINCT FROM true
       OR hp.post_verified('t','i','other','subject-1','id') IS DISTINCT FROM 'denied'
       OR hp.post_verified('t','i','fixture','maker','id') IS DISTINCT FROM 'denied'
       OR hp.post_verified('t','i','fixture','subject-1','id') IS DISTINCT FROM 'posted'
       OR hp.status_verified('t','i','fixture','subject-1','id') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'issuer, subject or API grants';
    END IF;
END;
$$;
RESET ROLE;
UPDATE hp.identity_bindings SET expires_at=clock_timestamp() WHERE tenant='t';
DO $$
BEGIN
    IF hp.post_verified('t','i','fixture','subject-1','id') IS DISTINCT FROM 'denied'
       OR hp.status_verified('t','i','fixture','subject-1','id') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'expired binding exposed receipt';
    END IF;
END;
$$;
UPDATE hp.identity_bindings SET expires_at=NULL, principal='former' WHERE tenant='t';
DO $$
BEGIN
    IF hp.status_verified('t','i','fixture','subject-1','id') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'stale principal exposed receipt';
    END IF;
END;
$$;
GRANT EXECUTE ON FUNCTION hp.post(text,text,text,text) TO hp_api;
SET LOCAL ROLE hp_api;
DO $$
BEGIN
    IF hp.api_ready() IS DISTINCT FROM false THEN RAISE EXCEPTION 'combined grant accepted'; END IF;
END;
$$;
RESET ROLE;
