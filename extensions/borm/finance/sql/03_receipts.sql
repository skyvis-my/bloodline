SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE receipts (
    tenant text NOT NULL,
    actor text NOT NULL,
    request_id text NOT NULL,
    instruction text NOT NULL,
    PRIMARY KEY (tenant, actor, request_id),
    FOREIGN KEY (tenant, instruction) REFERENCES instructions (tenant, id)
);

CREATE FUNCTION reject_receipt_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'receipts are immutable';
END;
$$;

CREATE TRIGGER receipts_immutable
BEFORE UPDATE OR DELETE ON receipts
FOR EACH ROW EXECUTE FUNCTION reject_receipt_change();

CREATE TRIGGER receipts_no_truncate
BEFORE TRUNCATE ON receipts
FOR EACH STATEMENT EXECUTE FUNCTION reject_receipt_change();
