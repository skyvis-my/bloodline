-- A separate login that resolves to the maker's principal must not approve the maker's own instruction.
DO $$
BEGIN
    INSERT INTO hp.members (tenant, actor, can_post, can_approve, active, principal)
    SELECT m.tenant, 'maker-alias', m.can_post, true, m.active, m.principal
      FROM hp.members AS m
     WHERE m.tenant = 't' AND m.actor = 'maker';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Maker is missing from the membership fixture';
    END IF;
    IF hp.authorized('t', 'maker-alias', 'approve') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Alias actor lacks the approve authority the denial must discriminate on';
    END IF;

    IF hp.approve('t', 'i', 'maker-alias') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Alias of the maker principal was allowed to approve';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.instructions
               WHERE tenant = 't' AND id = 'i' AND approved_by IS NOT NULL) THEN
        RAISE EXCEPTION 'Denied alias approval stored an approver';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.audit WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Denied alias approval wrote audit evidence';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts) OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Denied alias approval changed posting state';
    END IF;

    IF hp.post('t', 'i', 'maker', 'alias-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Instruction posted after a denied alias approval';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts) THEN
        RAISE EXCEPTION 'Denied post consumed the maker key';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'A distinct principal must still be able to approve';
    END IF;
    IF hp.post('t', 'i', 'maker', 'alias-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Maker could not post after approval by a distinct principal';
    END IF;

    IF (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'Expected checker as the only recorded approver';
    END IF;
    IF (SELECT array_agg(actor) FROM hp.audit
        WHERE tenant = 't' AND instruction = 'i' AND event = 'approved')
        IS DISTINCT FROM ARRAY['checker']::text[] THEN
        RAISE EXCEPTION 'Expected exactly one approval audit event by checker';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 600
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 400 THEN
        RAISE EXCEPTION 'Expected one debit of MYR 4.00 after the valid approval';
    END IF;
END $$;
