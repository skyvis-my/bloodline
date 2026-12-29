\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    protected_table regclass;
    migration_sequence regclass;
BEGIN
    IF has_schema_privilege('shop', 'public', 'CREATE') THEN
        RAISE EXCEPTION 'shop can create objects in public';
    END IF;

    FOREACH protected_table IN ARRAY ARRAY[
        'public."user"', 'public.user_preference', 'public.user_rbac_role',
        'public.invite', 'public.invite_rbac_role', 'public.auth_identity',
        'public.provider_identity', 'public.auth_mfa_factor', 'public.auth_mfa_recovery_code',
        'public.auth_password_reset_token', 'public.auth_verification',
        'public.api_key', 'public.publishable_api_key_sales_channel',
        'public.link_module_migrations', 'public.mikro_orm_migrations', 'public.script_migrations'
    ]::regclass[] LOOP
        IF has_any_column_privilege('shop', protected_table, 'SELECT, INSERT, UPDATE, REFERENCES')
            OR has_table_privilege('shop', protected_table, 'DELETE, TRUNCATE, TRIGGER')
            OR pg_has_role('shop', (SELECT relowner FROM pg_class WHERE oid = protected_table), 'MEMBER') THEN
            RAISE EXCEPTION 'shop has access to protected Medusa table %', protected_table;
        END IF;
    END LOOP;

    FOREACH migration_sequence IN ARRAY ARRAY[
        'public.link_module_migrations_id_seq',
        'public.mikro_orm_migrations_id_seq',
        'public.script_migrations_id_seq'
    ]::regclass[] LOOP
        IF has_sequence_privilege('shop', migration_sequence, 'USAGE, SELECT, UPDATE')
            OR pg_has_role('shop', (SELECT relowner FROM pg_class WHERE oid = migration_sequence), 'MEMBER') THEN
            RAISE EXCEPTION 'shop has access to Medusa migration sequence %', migration_sequence;
        END IF;
    END LOOP;
END $$;

COMMIT;
