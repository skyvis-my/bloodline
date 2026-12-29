DO $$
DECLARE
    invalid record;
    oversized_ascii CONSTANT text := repeat('x', 129);
    oversized_multibyte CONSTANT text := repeat(U&'\00E9', 65);
BEGIN
    FOR invalid IN
        SELECT * FROM (VALUES
            ('null tenant',          NULL,          'post',          'USD',       'cash',         'sales',        1::bigint),
            ('null command',         'validation',  NULL,            'USD',       'cash',         'sales',        1),
            ('null currency',        'validation',  'post',          NULL,        'cash',         'sales',        1),
            ('null debit account',   'validation',  'post',          'USD',       NULL,           'sales',        1),
            ('null credit account',  'validation',  'post',          'USD',       'cash',         NULL,           1),
            ('null amount',          'validation',  'post',          'USD',       'cash',         'sales',        NULL),
            ('short currency',       'validation',  'post',          'US',        'cash',         'sales',        1),
            ('long currency',        'validation',  'post',          'USDX',      'cash',         'sales',        1),
            ('lowercase currency',   'validation',  'post',          'USd',       'cash',         'sales',        1),
            ('currency with digit',  'validation',  'post',          'US1',       'cash',         'sales',        1),
            ('non-ASCII currency',   'validation',  'post',          U&'US\00C9', 'cash',         'sales',        1),
            ('zero amount',          'validation',  'post',          'USD',       'cash',         'sales',        0),
            ('negative amount',      'validation',  'post',          'USD',       'cash',         'sales',       -1),
            ('identical accounts',   'validation',  'post',          'USD',       'cash',         'cash',         1),
            ('empty tenant',         '',            'post',          'USD',       'cash',         'sales',        1),
            ('empty command',        'validation',  '',              'USD',       'cash',         'sales',        1),
            ('empty debit account',  'validation',  'post',          'USD',       '',             'sales',        1),
            ('empty credit account', 'validation',  'post',          'USD',       'cash',         '',             1),
            ('embedded space',       'validation',  'post now',      'USD',       'cash',         'sales',        1),
            ('control character',    'validation',  'post',          'USD',       E'cash\x7f',    'sales',        1)
        ) AS cases(label, tenant, command_id, currency, debit_account, credit_account, amount)
        UNION ALL
        SELECT field || ' over 128 octets (' || encoding || ')',
               CASE WHEN field = 'tenant' THEN id ELSE 'validation' END,
               CASE WHEN field = 'command' THEN id ELSE 'post' END,
               'USD',
               CASE WHEN field = 'debit account' THEN id ELSE 'cash' END,
               CASE WHEN field = 'credit account' THEN id ELSE 'sales' END,
               1::bigint
        FROM (VALUES ('tenant'), ('command'), ('debit account'), ('credit account')) AS fields(field)
        CROSS JOIN (VALUES ('ASCII', oversized_ascii), ('multibyte', oversized_multibyte)) AS ids(encoding, id)
    LOOP
        BEGIN
            PERFORM ledger.post(invalid.tenant, invalid.command_id, invalid.currency,
                                invalid.debit_account, invalid.credit_account, invalid.amount);
            RAISE EXCEPTION 'ledger.post accepted %, expected SQLSTATE 22023', invalid.label;
        EXCEPTION WHEN SQLSTATE '22023' THEN
            NULL;
        END;
    END LOOP;

    BEGIN
        PERFORM ledger.balance('validation', 'usd', 'cash');
        RAISE EXCEPTION 'Invalid currency looked like a zero balance';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    BEGIN
        PERFORM ledger.reconcile(NULL);
        RAISE EXCEPTION 'Missing tenant looked like a clean reconciliation';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
END;
$$;
