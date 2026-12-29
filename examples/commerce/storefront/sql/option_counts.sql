-- Verification database only. Count committed INSERT statements by transaction,
-- including statements that affect zero rows.
CREATE TABLE public.option_writes (tx bigint, relation_name text, sample text, inserted bigint);
CREATE FUNCTION public.count_option_writes() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    INSERT INTO public.option_writes
    SELECT txid_current(), TG_TABLE_NAME, min(to_jsonb(r)->>'id'), count(*) FROM inserted_rows r;
    RETURN NULL;
END $$;
CREATE TRIGGER count_defs AFTER INSERT ON market.option_defs
    REFERENCING NEW TABLE AS inserted_rows FOR EACH STATEMENT EXECUTE FUNCTION public.count_option_writes();
CREATE TRIGGER count_values AFTER INSERT ON market.option_values
    REFERENCING NEW TABLE AS inserted_rows FOR EACH STATEMENT EXECUTE FUNCTION public.count_option_writes();
CREATE TRIGGER count_links AFTER INSERT ON market.option_links
    REFERENCING NEW TABLE AS inserted_rows FOR EACH STATEMENT EXECUTE FUNCTION public.count_option_writes();
