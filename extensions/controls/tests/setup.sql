CREATE ROLE controls_api;
GRANT USAGE ON SCHEMA controls TO controls_api;
DO $$
BEGIN
    IF has_function_privilege('controls_api','controls.approve(text,text,text)','EXECUTE')
       OR has_function_privilege('controls_api','controls.propose(text,text,text,text,text,bigint,bigint,text)','EXECUTE')
       OR has_function_privilege('controls_api','controls.consume(text,text,text,text,text,bigint,bigint,text)','EXECUTE')
       OR has_table_privilege('controls_api','controls.requests','UPDATE')
       OR has_table_privilege('controls_api','controls.audit','INSERT,UPDATE,DELETE') THEN
        RAISE EXCEPTION 'Unexpected default access';
    END IF;
END $$;
GRANT EXECUTE ON FUNCTION controls.propose, controls.approve, controls.consume TO controls_api;
INSERT INTO controls.roles VALUES
  ('t','m',true,true), ('t','c',false,true), ('t','m2',true,false),
  ('t2','m',true,true), ('t2','c',false,true);
INSERT INTO controls.limits VALUES
  ('t','src','USD',1000,1500), ('t','src2','USD',1000,1500),
  ('t','src','EUR',1000,1500), ('t2','src','USD',1000,1500);
