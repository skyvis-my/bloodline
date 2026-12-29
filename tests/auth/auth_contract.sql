
\set ON_ERROR_STOP on

BEGIN;

CREATE FUNCTION pg_temp.reject(stmt text, want text, what text) RETURNS void
LANGUAGE plpgsql AS $fn$
DECLARE
    got text;
    why text;
BEGIN
    BEGIN
        EXECUTE stmt;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS got = RETURNED_SQLSTATE, why = MESSAGE_TEXT;
    END;
    IF got IS NULL THEN
        RAISE EXCEPTION '%: accepted a row it must refuse -- %', what, left(stmt, 96);
    END IF;
    IF got <> want THEN
        RAISE EXCEPTION '%: answered % (%) where % was the answer -- %', what, got, why, want, left(stmt, 96);
    END IF;
END
$fn$;

CREATE FUNCTION pg_temp.accept(stmt text, what text) RETURNS void
LANGUAGE plpgsql AS $fn$
BEGIN
    EXECUTE stmt;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '%: refused a row it must admit: % (%) -- %', what, SQLERRM, SQLSTATE, left(stmt, 96);
END
$fn$;

DO $$
DECLARE
    missing text;
BEGIN
    IF to_regnamespace('auth') IS NULL THEN
        RAISE EXCEPTION 'no auth namespace: extensions/auth/sql/001.sql did not apply';
    END IF;
    IF (SELECT obj_description('auth'::regnamespace, 'pg_namespace')) IS DISTINCT FROM 'bloodline-auth/1' THEN
        RAISE EXCEPTION 'auth is not marked bloodline-auth/1, so auth doctor has no version to refuse on';
    END IF;

    SELECT string_agg(w.name, ', ' ORDER BY w.name) INTO missing
      FROM (VALUES ('accounts'), ('challenges'), ('sessions'), ('outbox'), ('limits')) AS w(name)
     WHERE NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname = 'auth' AND c.relname = w.name
           AND c.relkind = 'r' AND c.relpersistence = 'p');
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'auth has no persistent table for: %', missing;
    END IF;

    IF EXISTS (SELECT 1 FROM (VALUES ('accounts'), ('challenges'), ('sessions'), ('outbox'), ('limits')) AS w(name)
               WHERE to_regclass('public.' || w.name) IS NOT NULL) THEN
        RAISE EXCEPTION 'an auth table landed in public, so the pinned search_path did not hold';
    END IF;

    SELECT string_agg(CASE c.relkind WHEN 'r' THEN 'table ' || c.relname
                                     WHEN 'v' THEN 'view ' || c.relname
                                     WHEN 'm' THEN 'materialized view ' || c.relname
                                     WHEN 'f' THEN 'foreign table ' || c.relname
                                     ELSE 'partitioned table ' || c.relname END, ', ' ORDER BY c.relname)
      INTO missing
      FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'auth' AND c.relkind IN ('r', 'v', 'm', 'f', 'p')
       AND c.relname NOT IN ('accounts', 'challenges', 'sessions', 'outbox', 'limits');
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'auth owns more than the five tables 001.sql declares: % -- a new table is a new file and a new bloodline-auth number', missing;
    END IF;
END $$;

DO $$
DECLARE
    bad text;
BEGIN
    SELECT string_agg(CASE WHEN t IS NULL
                           THEN rel || ' has no column ' || col
                           ELSE rel || '.' || col || ' is ' || t || ', wanted ' || want
                      END, '; ' ORDER BY rel, col)
      INTO bad
      FROM (
        SELECT w.rel, w.col, w.want, format_type(a.atttypid, a.atttypmod) AS t
          FROM (VALUES
            ('accounts',   'created_at',   'timestamp with time zone'),
            ('accounts',   'updated_at',   'timestamp with time zone'),
            ('accounts',   'id',           'text'),
            ('accounts',   'method',       'text'),
            ('accounts',   'identifier',   'text'),
            ('accounts',   'status',       'text'),
            ('challenges', 'seq',          'bigint'),
            ('challenges', 'account_id',   'text'),
            ('challenges', 'purpose',      'text'),
            ('challenges', 'code_mac',     'bytea'),
            ('challenges', 'attempts',     'bigint'),
            ('challenges', 'state',        'text'),
            ('challenges', 'issued_at',    'bigint'),
            ('challenges', 'expires_at',   'bigint'),
            ('challenges', 'settled_at',   'bigint'),
            ('sessions',   'handle_digest', 'bytea'),
            ('sessions',   'account_id',   'text'),
            ('sessions',   'csrf',         'text'),
            ('sessions',   'issued_at',    'bigint'),
            ('sessions',   'expires_at',   'bigint'),
            ('sessions',   'revoked_at',   'bigint'),
            ('outbox',     'seq',          'bigint'),
            ('outbox',     'event_id',     'text'),
            ('outbox',     'account_id',   'text'),
            ('outbox',     'kind',         'text'),
            ('outbox',     'payload',      'bytea'),
            ('outbox',     'attempts',     'bigint'),
            ('outbox',     'generation',   'bigint'),
            ('outbox',     'available_at', 'bigint'),
            ('outbox',     'lease_until',  'bigint'),
            ('outbox',     'delivered',    'boolean'),
            ('outbox',     'quarantined',  'boolean'),
            ('outbox',     'delivered_at', 'bigint'),
            ('outbox',     'created_at',   'timestamp with time zone'),
            ('limits',     'scope',        'text'),
            ('limits',     'key',          'text'),
            ('limits',     'tokens',       'bigint'),
            ('limits',     'capacity',     'bigint'),
            ('limits',     'version',      'bigint'),
            ('limits',     'updated_at',   'bigint')
          ) AS w(rel, col, want)
          LEFT JOIN pg_attribute a
            ON a.attrelid = to_regclass('auth.' || w.rel) AND a.attname = w.col
           AND a.attnum > 0 AND NOT a.attisdropped
      ) typed WHERE t IS DISTINCT FROM want;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth column types drifted: %', bad;
    END IF;

    SELECT string_agg(relname || '.' || attname || ' is ' || t, ', ' ORDER BY relname, attname)
      INTO bad
      FROM (
        SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod) AS t
          FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
          JOIN pg_attribute a ON a.attrelid = c.oid
         WHERE n.nspname = 'auth' AND c.relkind = 'r'
           AND a.attnum > 0 AND NOT a.attisdropped
           AND (a.attname ~ '_at$' OR a.attname IN ('expires', 'available'))
           AND format_type(a.atttypid, a.atttypmod) NOT IN ('bigint', 'timestamp with time zone')
      ) odd;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'an auth instant column is neither unix seconds nor a stamped wall clock: %', bad;
    END IF;
END $$;

DO $$
DECLARE
    bad text;
BEGIN
    SELECT string_agg('no ' || CASE kind WHEN 'p' THEN 'primary key' ELSE 'unique key' END
                      || ' on auth.' || rel || ' (' || cols || ')', '; ' ORDER BY rel, kind, cols)
      INTO bad
      FROM (VALUES
        ('accounts',   'p', 'id'),
        ('accounts',   'u', 'method,identifier'),
        ('challenges', 'p', 'seq'),
        ('sessions',   'p', 'handle_digest'),
        ('outbox',     'p', 'seq'),
        ('outbox',     'u', 'event_id'),
        ('limits',     'p', 'scope,key')
      ) wanted(rel, kind, cols)
     WHERE NOT EXISTS (
        SELECT 1 FROM pg_constraint x
         WHERE x.conrelid = to_regclass('auth.' || wanted.rel)
           AND x.contype = wanted.kind
           AND x.convalidated
           AND (SELECT string_agg(att.attname, ',' ORDER BY k.ord)
                  FROM unnest(x.conkey::int[]) WITH ORDINALITY AS k(attnum, ord)
                  JOIN pg_attribute att ON att.attrelid = x.conrelid AND att.attnum = k.attnum) = wanted.cols
     );
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth keys drifted: %', bad;
    END IF;

    SELECT string_agg(w.name || ' is absent, or is not ' || CASE WHEN w.uniq THEN 'unique ' ELSE '' END
                      || CASE WHEN w.partial THEN 'partial ' ELSE '' END
                      || 'over (' || w.cols || ') on auth.' || w.rel, '; ' ORDER BY w.name)
      INTO bad
      FROM (VALUES
        ('auth_challenge_live',   'challenges', 'account_id,purpose',   true,  true),
        ('auth_challenge_settled','challenges', 'seq',                  false, true),
        ('auth_sessions_account', 'sessions',   'account_id,expires_at', false, true),
        ('auth_sessions_expiry',  'sessions',   'expires_at,handle_digest', false, false),
        ('auth_outbox_pending',   'outbox',     'available_at,seq',     false, true),
        ('auth_limits_stale',     'limits',     'updated_at,scope,key', false, false)
      ) w(name, rel, cols, uniq, partial)
     WHERE NOT EXISTS (
        SELECT 1 FROM pg_index x
        JOIN pg_class i ON i.oid = x.indexrelid
         WHERE i.relname = w.name
           AND x.indrelid = to_regclass('auth.' || w.rel)
           AND i.relkind = 'i'
           AND x.indisunique = w.uniq
           AND x.indisvalid AND x.indislive AND x.indisready
           AND (x.indpred IS NOT NULL) = w.partial
           AND (SELECT string_agg(att.attname, ',' ORDER BY k.ord)
                  FROM unnest(x.indkey::int[]) WITH ORDINALITY AS k(attnum, ord)
                  JOIN pg_attribute att ON att.attrelid = x.indrelid AND att.attnum = k.attnum) = w.cols
     );
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth access paths drifted: %', bad;
    END IF;
END $$;

DO $$
DECLARE
    bad text;
BEGIN
    SELECT string_agg(c.relname || '.' || att.attname || ' references accounts on '
                      || CASE con.confdeltype WHEN 'c' THEN 'cascade' WHEN 'n' THEN 'set null'
                                              WHEN 'd' THEN 'set default' ELSE 'no action' END,
                      ', ' ORDER BY c.relname)
      INTO bad
      FROM pg_constraint con
      JOIN pg_class c ON c.oid = con.conrelid
      JOIN pg_attribute att ON att.attrelid = con.conrelid AND att.attnum = con.conkey[1]
      JOIN pg_class p ON p.oid = con.confrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'auth' AND p.relname = 'accounts' AND con.confdeltype <> 'a';
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth evidence is not protected from an account delete: %', bad;
    END IF;

    SELECT string_agg(c.relname || '.' || att.attname || ' is not a foreign key into auth.accounts(id)', ', ')
      INTO bad
      FROM (VALUES ('challenges', 'account_id'), ('sessions', 'account_id'), ('outbox', 'account_id')) w(rel, col)
      JOIN pg_class c ON c.oid = to_regclass('auth.' || w.rel)
      LEFT JOIN pg_constraint con
        ON con.conrelid = c.oid AND con.contype = 'f' AND con.confrelid = 'auth.accounts'::regclass
       AND con.conkey::int[] = ARRAY[(SELECT attnum FROM pg_attribute
                                WHERE attrelid = c.oid AND attname = w.col)]::int[]
       AND con.confkey::int[] = ARRAY[(SELECT attnum FROM pg_attribute
                                 WHERE attrelid = 'auth.accounts'::regclass AND attname = 'id')]::int[]
      LEFT JOIN pg_attribute att ON att.attrelid = c.oid AND attname = w.col
     WHERE con.oid IS NULL;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth child rows are not bound to an account: %', bad;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'auth.limits'::regclass AND contype = 'f') THEN
        RAISE EXCEPTION 'auth.limits references another table, so a bucket cannot outlive the subject it counts';
    END IF;
END $$;

DO $$
DECLARE
    bad text;
BEGIN
    SELECT string_agg(relname || '.' || attname, ', ' ORDER BY relname, attname)
      INTO bad
      FROM (
        SELECT c.relname, a.attname
          FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
          JOIN pg_attribute a ON a.attrelid = c.oid
         WHERE n.nspname = 'auth' AND c.relkind = 'r'
           AND a.attnum > 0 AND NOT a.attisdropped
           AND c.relname IN ('challenges', 'sessions')
           AND (a.attname ~* '(^|_)(recipient|email|address|token|secret|password|plaintext|plain)(_|$)'
                OR a.attname = 'handle' OR a.attname ~* '_handle$')
      ) leak;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth stores a credential or a recipient beside the row that already binds it: %', bad;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_class c
               JOIN pg_namespace n ON n.oid = c.relnamespace
               JOIN pg_attribute a ON a.attrelid = c.oid
               WHERE n.nspname = 'auth' AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
                 AND a.attname = 'tenant') THEN
        RAISE EXCEPTION 'auth grew a tenant column, which the plan keeps in the application gate';
    END IF;

    SELECT string_agg(relname || '.' || attname || ' is ' || t, ', ')
      INTO bad
      FROM (VALUES ('challenges', 'code_mac'), ('sessions', 'handle_digest')) w(rel, col)
      JOIN LATERAL (
        SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod) AS t, a.atttypid
          FROM pg_class c
          JOIN pg_attribute a ON a.attrelid = c.oid
         WHERE c.oid = to_regclass('auth.' || w.rel) AND a.attname = w.col
      ) d ON true
     WHERE d.t <> 'bytea';
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'a digest column is not raw bytes: %', bad;
    END IF;
END $$;

DO $$
DECLARE
    bad text;
BEGIN
    SELECT string_agg(c.relname || '.' || con.conname, ', ' ORDER BY c.relname, con.conname)
      INTO bad
      FROM pg_constraint con
      JOIN pg_class c ON c.oid = con.conrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'auth' AND con.contype = 'c' AND NOT con.convalidated;
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth check constraints were left NOT VALID, so they admit what they name: %', bad;
    END IF;

    SELECT string_agg(c.relname || '.' || i.relname, ', ')
      INTO bad
      FROM pg_index x
      JOIN pg_class i ON i.oid = x.indexrelid
      JOIN pg_class c ON c.oid = x.indrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'auth' AND (NOT x.indisvalid OR NOT x.indislive OR NOT x.indisready);
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth has an index that is not usable: %', bad;
    END IF;

    SELECT string_agg(c.relname || '.' || t.tgname, ', ')
      INTO bad
      FROM pg_trigger t
      JOIN pg_class c ON c.oid = t.tgrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'auth' AND NOT t.tgisinternal AND t.tgenabled <> 'O';
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'auth has a guard that is switched off: %', bad;
    END IF;

    SELECT string_agg(c.relname, ', ')
      INTO bad
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN LATERAL aclexplode(c.relacl) AS g ON true
     WHERE n.nspname = 'auth' AND c.relkind = 'r'
       AND g.grantee = 0::oid AND g.privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');
    IF bad IS NOT NULL THEN
        RAISE EXCEPTION 'PUBLIC may write auth tables, which is a way past every bound in them: %', bad;
    END IF;
END $$;

DO $$
DECLARE
    live bigint;
    wide  text := repeat('x', 243) || '@example.com';
    most  text := repeat('x', 242) || '@example.com';
BEGIN
    live := (SELECT count(*) FROM auth.accounts);

    PERFORM pg_temp.accept($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000001', 'email', 'alice@example.com')$sql$,
        'auth.accounts admits a canonical address');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000002', 'external', '0123456789abcdef')$sql$,
        'auth.accounts admits an existing directory id, so an app keeps its users');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000003', 'email', 'a@b.c')$sql$,
        'auth.accounts admits the shortest address it bounds');
    PERFORM pg_temp.accept('INSERT INTO auth.accounts (id, method, identifier) VALUES ('
        || '''acc0000000000004'', ''email'', ' || quote_literal(most) || ')',
        'auth.accounts admits an address at the 254-octet bound');

    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000021', 'email', 'Alice@Example.COM')$sql$, '23514',
        'auth.accounts canonicalises its identifier');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000005', 'email', ' alice@example.com')$sql$, '23514',
        'auth.accounts canonicalises its identifier');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000006', 'email', 'alice@example')$sql$, '23514',
        'auth.accounts requires a dotted domain');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000007', 'email', 'a@b@c.example.com')$sql$, '23514',
        'auth.accounts accepts one address, not a list');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000008', 'email', 'a b@example.com')$sql$, '23514',
        'auth.accounts excludes a space from an address');
    PERFORM pg_temp.reject('INSERT INTO auth.accounts (id, method, identifier) VALUES ('
        || '''acc000000000000a'', ''email'', ' || quote_literal(wide) || ')', '23514',
        'auth.accounts bounds an address at 254 octets');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc000000000000b', 'email', '')$sql$, '23514',
        'auth.accounts bounds an address from below');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc000000000000c', 'external', 'Alice@Example.COM')$sql$, '23514',
        'auth.accounts keeps an address out of the opaque id arm');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc000000000000d', 'external', '0123456789ABCDE')$sql$, '23514',
        'auth.accounts keeps an opaque id lower-case hex');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc000000000000e', 'password', '0123456789abcdef')$sql$, '23514',
        'auth.accounts names the methods that resolve');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier, status)
        VALUES ('acc000000000000f', 'external', '0123456789abdef0', 'banned')$sql$, '23514',
        'auth.accounts spells absence as disabled, not a new status');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc 00000000001', 'email', 'a@b.co')$sql$, '23514',
        'auth.accounts ids are hex a path can name');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('abc', 'email', 'a@b.co')$sql$, '23514',
        'auth.accounts bounds a subject id from below');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (method, identifier)
        VALUES ('email', 'nobody@example.com')$sql$, '23502',
        'auth.accounts requires a subject id');

    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000010', 'email', 'alice@example.com')$sql$, '23505',
        'auth.accounts is unique per method and identifier, so one mailbox names one subject');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.accounts (id, method, identifier)
        VALUES ('acc0000000000001', 'external', '000000000000000f')$sql$, '23505',
        'auth.accounts keys a subject on its id alone');

    IF (SELECT status FROM auth.accounts WHERE id = 'acc0000000000001') <> 'active' THEN
        RAISE EXCEPTION 'auth.accounts defaults a subject to something other than active';
    END IF;
    IF NOT ((SELECT created_at FROM auth.accounts WHERE id = 'acc0000000000001') IS NOT NULL
            AND (SELECT updated_at FROM auth.accounts WHERE id = 'acc0000000000001') IS NOT NULL) THEN
        RAISE EXCEPTION 'auth.accounts does not stamp its own row creation';
    END IF;

    IF (SELECT count(*) FROM auth.accounts) <> live + 4 THEN
        RAISE EXCEPTION 'auth.accounts probes left % rows behind, wanted 4',
            (SELECT count(*) FROM auth.accounts) - live;
    END IF;
END $$;

DO $$
DECLARE
    live bigint;
BEGIN
    live := (SELECT count(*) FROM auth.challenges);

    PERFORM pg_temp.accept($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000001', 'sign-in', decode(repeat('11', 32), 'hex'), 1000, 1600)$sql$,
        'auth.challenges admits a live code');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, attempts, state)
        VALUES ('acc0000000000002', 'sign-in', decode(repeat('22', 32), 'hex'), 1000, 1600, 32, 'issued')$sql$,
        'auth.challenges admits the attempt ceiling it bounds');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, state, settled_at)
        VALUES ('acc0000000000003', 'sign-in', decode(repeat('33', 32), 'hex'), 1000, 1600, 'consumed', 1200)$sql$,
        'auth.challenges admits settled history');

    IF (SELECT state || attempts FROM auth.challenges WHERE account_id = 'acc0000000000001')
       <> 'issued0' THEN
        RAISE EXCEPTION 'auth.challenges does not default a fresh code to issued with no attempts';
    END IF;

    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('44', 31), 'hex'), 1000, 1600)$sql$, '23514',
        'auth.challenges stores one keyed digest width, so a shorter value is a bug');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('44', 33), 'hex'), 1000, 1600)$sql$, '23514',
        'auth.challenges stores one keyed digest width, so a longer value is not one either');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', decode('313233343536', 'hex'), 1000, 1600)$sql$, '23514',
        'auth.challenges will not hold a six-digit code in place of its digest');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', 1000, 1600)$sql$, '23502',
        'auth.challenges requires a keyed digest, not an absent one');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'reset', decode(repeat('55', 32), 'hex'), 1000, 1600)$sql$, '23514',
        'auth.challenges binds a code to the purposes that exist');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', '', decode(repeat('55', 32), 'hex'), 1000, 1600)$sql$, '23514',
        'auth.challenges binds a code to a purpose');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, state)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, 'pending')$sql$, '23514',
        'auth.challenges names the four states the flow distinguishes');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, attempts)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, -1)$sql$, '23514',
        'auth.challenges bounds attempts below');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, attempts)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, 33)$sql$, '23514',
        'auth.challenges bounds attempts, so a row cannot claim unbounded tries');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1600, 1600)$sql$, '23514',
        'auth.challenges requires a life for the code, not a dead-on-arrival one');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1600, 1000)$sql$, '23514',
        'auth.challenges requires an expiry after its issue');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, settled_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, 1100)$sql$, '23514',
        'auth.challenges keeps a live code unsettled');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, state)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, 'superseded')$sql$, '23514',
        'auth.challenges says when a code left the field');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at, state, settled_at)
        VALUES ('acc0000000000004', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600, 'voided', 900)$sql$, '23514',
        'auth.challenges settles a code after it was issued');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('deadbeefdeadbeef', 'sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600)$sql$, '23503',
        'auth.challenges binds a code to a subject that exists');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (purpose, code_mac, issued_at, expires_at)
        VALUES ('sign-in', decode(repeat('55', 32), 'hex'), 1000, 1600)$sql$, '23502',
        'auth.challenges binds a code to a subject');

    PERFORM pg_temp.reject($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000001', 'sign-in', decode(repeat('66', 32), 'hex'), 1100, 1700)$sql$, '23505',
        'auth.challenges keeps one issued code per account and purpose');
    PERFORM pg_temp.accept($sql$UPDATE auth.challenges
        SET state = 'superseded', settled_at = 1100 WHERE account_id = 'acc0000000000001'$sql$,
        'auth.challenges can supersede an issued code');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.challenges
        (account_id, purpose, code_mac, issued_at, expires_at)
        VALUES ('acc0000000000001', 'sign-in', decode(repeat('66', 32), 'hex'), 1100, 1700)$sql$,
        'auth.challenges admits a resend once the predecessor is superseded');

    IF (SELECT count(*) FROM auth.challenges) <> live + 4 THEN
        RAISE EXCEPTION 'auth.challenges probes left % rows behind, wanted 4',
            (SELECT count(*) FROM auth.challenges) - live;
    END IF;
END $$;

DO $$
DECLARE
    live bigint;
BEGIN
    live := (SELECT count(*) FROM auth.sessions);

    PERFORM pg_temp.accept($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a1', 32), 'hex'), 'acc0000000000001', repeat('a', 32), 1000, 2000)$sql$,
        'auth.sessions admits a live session');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a2', 32), 'hex'), 'acc0000000000001', repeat('b', 128), 1000, 2000)$sql$,
        'auth.sessions admits the widest token the cookie accepts');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at, revoked_at)
        VALUES (decode(repeat('a3', 32), 'hex'), 'acc0000000000002', repeat('c', 32), 1000, 2000, 1000)$sql$,
        'auth.sessions can be revoked at the instant it was issued');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a4', 32), 'hex'), 'acc0000000000002', repeat('d', 32), 1000, 2000)$sql$,
        'auth.sessions lets a subject hold more than one login');

    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a5', 31), 'hex'), 'acc0000000000001', repeat('a', 32), 1000, 2000)$sql$, '23514',
        'auth.sessions stores a digest of one fixed width');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a5', 33), 'hex'), 'acc0000000000001', repeat('a', 32), 1000, 2000)$sql$, '23514',
        'auth.sessions stores a digest of one fixed width');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, issued_at, expires_at)
        VALUES (decode(repeat('a6', 32), 'hex'), 'acc0000000000001', 1000, 2000)$sql$, '23502',
        'auth.sessions binds every login to CSRF material');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a6', 32), 'hex'), 'acc0000000000001', repeat('a', 31), 1000, 2000)$sql$, '23514',
        'auth.sessions holds the shortest token the cookie accepts');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a6', 32), 'hex'), 'acc0000000000001', repeat('a', 129), 1000, 2000)$sql$, '23514',
        'auth.sessions bounds a token at the width the cookie accepts');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a6', 32), 'hex'), 'acc0000000000001', 'A' || repeat('a', 31), 1000, 2000)$sql$, '23514',
        'auth.sessions holds a lower-hex token, so a row cannot carry one no response can return');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a6', 32), 'hex'), 'acc0000000000001', '', 1000, 2000)$sql$, '23514',
        'auth.sessions will not stand in for a session with no CSRF binding');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a1', 32), 'hex'), 'acc0000000000003', repeat('e', 32), 1000, 2000)$sql$, '23505',
        'auth.sessions keys a login on its handle digest alone');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a7', 32), 'hex'), 'acc0000000000001', repeat('a', 32), 2000, 2000)$sql$, '23514',
        'auth.sessions requires a life for a login');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at, revoked_at)
        VALUES (decode(repeat('a7', 32), 'hex'), 'acc0000000000001', repeat('a', 32), 1000, 2000, 900)$sql$, '23514',
        'auth.sessions cannot be revoked before it was issued');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (handle_digest, account_id, csrf, issued_at, expires_at)
        VALUES (decode(repeat('a8', 32), 'hex'), 'deadbeefdeadbeef', repeat('a', 32), 1000, 2000)$sql$, '23503',
        'auth.sessions points at a subject that exists');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.sessions
        (account_id, csrf, issued_at, expires_at)
        VALUES ('acc0000000000001', repeat('a', 32), 1000, 2000)$sql$, '23502',
        'auth.sessions is addressed by a digest of its handle');

    IF (SELECT count(*) FROM auth.sessions) <> live + 4 THEN
        RAISE EXCEPTION 'auth.sessions probes left % rows behind, wanted 4',
            (SELECT count(*) FROM auth.sessions) - live;
    END IF;
END $$;

DO $$
DECLARE
    live bigint;
BEGIN
    live := (SELECT count(*) FROM auth.outbox);

    PERFORM pg_temp.accept($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('a', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000)$sql$,
        'auth.outbox admits a queued letter');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('b', 32), 'acc0000000000002', 'email-code', decode(repeat('ab', 4096), 'hex'), 1000)$sql$,
        'auth.outbox admits a payload at the bound a sink accepts');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, attempts)
        VALUES (repeat('c', 32), 'acc0000000000003', 'email-code', decode('ab', 'hex'), 1000, 1)$sql$,
        'auth.outbox admits an attempt count');

    IF (SELECT attempts || ':' || generation || ':' || delivered || ':' || quarantined FROM auth.outbox
        WHERE event_id = repeat('b', 32)) <> '0:0:false:false' THEN
        RAISE EXCEPTION 'auth.outbox does not default a fresh row to an untried, unacknowledged, unclaimed letter';
    END IF;

    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('d', 31), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000)$sql$, '23514',
        'auth.outbox event ids are the width a deduplicating consumer compares');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('d', 33), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000)$sql$, '23514',
        'auth.outbox event ids are the width a deduplicating consumer compares');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (upper(repeat('a', 31)) || 'a', 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000)$sql$, '23514',
        'auth.outbox event ids are lower hex, so one event has one spelling');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('a', 32), 'acc0000000000002', 'email-code', decode('cd', 'hex'), 1000)$sql$, '23505',
        'auth.outbox keeps an event identity apart from its queue order');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (account_id, kind, payload, available_at)
        VALUES ('acc0000000000001', 'email-code', decode('ab', 'hex'), 1000)$sql$, '23502',
        'auth.outbox requires an event identity');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, available_at)
        VALUES (repeat('e', 32), 'acc0000000000001', 'email-code', 1000)$sql$, '23502',
        'auth.outbox requires a body to deliver');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('e', 32), 'acc0000000000001', 'email-code', decode('', 'hex'), 1000)$sql$, '23514',
        'auth.outbox does not queue an empty letter');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('e', 32), 'acc0000000000001', 'email-code', decode(repeat('ab', 4097), 'hex'), 1000)$sql$, '23514',
        'auth.outbox bounds a payload at what a sink will take');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('f', 32), 'acc0000000000001', 'sms-code', decode('ab', 'hex'), 1000)$sql$, '23514',
        'auth.outbox names the sinks that dispatch');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at)
        VALUES (repeat('f', 32), 'deadbeefdeadbeef', 'email-code', decode('ab', 'hex'), 1000)$sql$, '23503',
        'auth.outbox binds a letter to a subject that exists');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, attempts)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, 17)$sql$, '23514',
        'auth.outbox bounds retries so a row cannot be retried forever');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, attempts)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, -1)$sql$, '23514',
        'auth.outbox bounds retries below');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, generation)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, -1)$sql$, '23514',
        'auth.outbox counts a re-claim upward, so an acknowledgement cannot land on a stale lease');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, delivered, quarantined, attempts)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, true, true, 1)$sql$, '23514',
        'auth.outbox cannot be both delivered and quarantined');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, delivered_at, attempts)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, 1100, 1)$sql$, '23514',
        'auth.outbox stamps a delivery it did not record');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.outbox
        (event_id, account_id, kind, payload, available_at, delivered, attempts)
        VALUES (repeat('f', 32), 'acc0000000000001', 'email-code', decode('ab', 'hex'), 1000, true, 0)$sql$, '23514',
        'auth.outbox cannot be acknowledged without having been attempted');

    IF (SELECT count(*) FROM auth.outbox) <> live + 3 THEN
        RAISE EXCEPTION 'auth.outbox probes left % rows behind, wanted 3',
            (SELECT count(*) FROM auth.outbox) - live;
    END IF;
END $$;

DO $$
DECLARE
    live bigint;
BEGIN
    live := (SELECT count(*) FROM auth.limits);

    PERFORM pg_temp.accept($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('a', 16), 1, 5, 1000)$sql$,
        'auth.limits admits a bucket');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('b', 16), 5, 5, 1000)$sql$,
        'auth.limits admits a bucket filled exactly to its ceiling');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-request', repeat('b', 16), 0, 5, 1000)$sql$,
        'auth.limits shares one key across two limited operations, which is the resend limit');
    PERFORM pg_temp.accept($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('a' || repeat('9', 31), repeat('c', 64), 0, 1000000, 1000)$sql$,
        'auth.limits admits the widest scope and key it bounds');

    IF (SELECT version FROM auth.limits WHERE scope = 'email-code' AND key = repeat('a', 16)) <> 0 THEN
        RAISE EXCEPTION 'auth.limits does not default a bucket to version zero, so a versioned update has nothing to compare';
    END IF;

    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('Email-Code', repeat('a', 16), 1, 5, 1000)$sql$, '23514',
        'auth.limits scopes are lower case, so one operation has one bucket');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('9code', repeat('a', 16), 1, 5, 1000)$sql$, '23514',
        'auth.limits scopes start with a letter, so a scope cannot be spelled as a count');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('', repeat('a', 16), 1, 5, 1000)$sql$, '23514',
        'auth.limits requires a scope');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('a' || repeat('9', 32), repeat('a', 16), 1, 5, 1000)$sql$, '23514',
        'auth.limits bounds a scope name');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('a', 15), 1, 5, 1000)$sql$, '23514',
        'auth.limits keys a bucket on a digest wide enough to be one');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('a', 65), 1, 5, 1000)$sql$, '23514',
        'auth.limits bounds a bucket key');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', 'A' || repeat('a', 15), 1, 5, 1000)$sql$, '23514',
        'auth.limits keys a bucket on lower hex, so a keyed address has one spelling');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', 'alice@example.com', 1, 5, 1000)$sql$, '23514',
        'auth.limits holds a keyed digest, never the address it limits');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('d', 16), 6, 5, 1000)$sql$, '23514',
        'auth.limits refuses a bucket refilled past its own ceiling');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('d', 16), -1, 5, 1000)$sql$, '23514',
        'auth.limits refuses a negative balance');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('d', 16), 0, 0, 1000)$sql$, '23514',
        'auth.limits refuses a capacity that admits no request');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('d', 16), 0, 1000001, 1000)$sql$, '23514',
        'auth.limits bounds a capacity');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, version, updated_at)
        VALUES ('email-code', repeat('d', 16), 0, 5, -1, 1000)$sql$, '23514',
        'auth.limits counts a bucket version upward');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity)
        VALUES ('email-code', repeat('d', 16), 0, 5)$sql$, '23502',
        'auth.limits stamps when a bucket was last touched, which is the prune order');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (key, tokens, capacity, updated_at)
        VALUES (repeat('d', 16), 0, 5, 1000)$sql$, '23502',
        'auth.limits is addressed by a scope');
    PERFORM pg_temp.reject($sql$INSERT INTO auth.limits (scope, key, tokens, capacity, updated_at)
        VALUES ('email-code', repeat('a', 16), 2, 9, 1200)$sql$, '23505',
        'auth.limits is one bucket per scope and key, so a refill cannot fork a count');
    PERFORM pg_temp.reject($sql$UPDATE auth.limits SET capacity = 4
        WHERE scope = 'email-code' AND key = repeat('b', 16)$sql$, '23514',
        'auth.limits cannot lower a capacity underneath the tokens already in the bucket');

    IF (SELECT count(*) FROM auth.limits) <> live + 4 THEN
        RAISE EXCEPTION 'auth.limits probes left % rows behind, wanted 4',
            (SELECT count(*) FROM auth.limits) - live;
    END IF;
END $$;

ROLLBACK;
