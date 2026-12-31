-- Optional for installations that use only Critical's lease-ordered dispatcher.
-- Check for custom tenant/request_key pending-event queries before applying.
-- Run outside a transaction. Keep the event identity and delivery indexes.
DROP INDEX CONCURRENTLY IF EXISTS hp.outbox_pending;
