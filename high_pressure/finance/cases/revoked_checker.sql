-- Task 22: checker authority is rechecked live at posting, so withdrawing it after approval blocks the debit.
DO $$
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected the checker approval to succeed';
    END IF;
    IF hp.authorized('t', 'maker', 'post') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected the seeded maker to hold post authority';
    END IF;
    IF hp.approval_valid('t', 'i') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected a fresh approval to be valid';
    END IF;

    UPDATE hp.members SET can_approve = false WHERE tenant = 't' AND actor = 'checker';
    IF hp.authorized('t', 'checker', 'approve') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expected can_approve = false to withdraw approve authority';
    END IF;
    IF hp.post('t', 'i', 'maker', 'revoked-checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Expected a revoked checker to block posting';
    END IF;
    IF hp.approval_valid('t', 'i') IS DISTINCT FROM true
       OR (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i')
            IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'Expected revoked membership to preserve approval evidence';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts) OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Expected the denied posting to leave ledger state untouched';
    END IF;

    UPDATE hp.members SET can_approve = true, active = false WHERE tenant = 't' AND actor = 'checker';
    IF hp.authorized('t', 'checker', 'approve') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expected an inactive membership to carry no approve authority';
    END IF;
    IF hp.post('t', 'i', 'maker', 'revoked-checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Expected an inactive checker to block posting';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 0) THEN
        RAISE EXCEPTION 'Expected the denied posting to leave receipts and balances untouched';
    END IF;

    UPDATE hp.members SET active = true WHERE tenant = 't' AND actor = 'checker';
    IF hp.post('t', 'i', 'maker', 'revoked-checker') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the held posting to succeed once the checker is restored';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 1
          AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected balances a=600 and b=400, both at revision 1';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT instruction FROM hp.receipts
           WHERE tenant = 't' AND actor = 'maker'
             AND request_id = 'revoked-checker') IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Expected exactly one maker receipt for i';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit WHERE event = 'posted') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected one posting with its journal legs, audit event and outbox item';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Expected no posting discrepancies';
    END IF;

    UPDATE hp.members SET can_approve = false WHERE tenant = 't' AND actor = 'checker';
    IF hp.post('t', 'i', 'maker', 'revoked-checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Expected a revoked checker to deny replay without disclosing the receipt';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit WHERE event = 'posted') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.accounts
           WHERE tenant = 't' AND revision = 1
             AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected the denied replay to preserve the single transfer';
    END IF;

    UPDATE hp.members SET can_approve = true WHERE tenant = 't' AND actor = 'checker';
    IF hp.post('t', 'i', 'maker', 'revoked-checker') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Expected a restored checker to leave the receipt replayable';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 1) THEN
        RAISE EXCEPTION 'Expected the replay to post no second transfer';
    END IF;
END $$;
