DO $$
BEGIN
    IF (SELECT count(*) FROM critical.demo_sink WHERE tenant='worker-demo')<>1
        THEN RAISE EXCEPTION 'first publication missing'; END IF;
    UPDATE critical.tasks SET available_at=clock_timestamp()-interval '1 second'
      WHERE tenant='worker-demo' AND stream='event:order-email' AND state='leased' AND attempts=1;
    IF NOT FOUND THEN RAISE EXCEPTION 'restart must recover a lost ack'; END IF;
END $$;
