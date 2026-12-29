SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE hp.currencies (
    code text PRIMARY KEY,
    scale int NOT NULL CHECK (scale BETWEEN 0 AND 9)
);

INSERT INTO hp.currencies (code, scale)
VALUES ('MYR', 2), ('USD', 2), ('EUR', 2), ('SGD', 2), ('JPY', 0), ('KWD', 3);

ALTER TABLE hp.accounts
    ADD CONSTRAINT accounts_currency_registered
    FOREIGN KEY (currency) REFERENCES hp.currencies (code);

ALTER TABLE hp.instructions
    ADD CONSTRAINT instructions_currency_registered
    FOREIGN KEY (currency) REFERENCES hp.currencies (code);

CREATE FUNCTION hp.reject_account_currency_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.currency IS DISTINCT FROM OLD.currency THEN
        RAISE EXCEPTION 'Account currency is immutable' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER account_currency_immutable
BEFORE UPDATE ON hp.accounts
FOR EACH ROW EXECUTE FUNCTION hp.reject_account_currency_change();
