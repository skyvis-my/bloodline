INSERT INTO hp.accounts VALUES ('t','a','MYR',1000,0), ('t','b','MYR',0,0);
INSERT INTO hp.instructions VALUES ('t','i','maker','a','b','MYR',400,null,false);
INSERT INTO hp.members (tenant, actor, principal, can_post, can_approve) VALUES
 ('t','maker','m',true,false), ('t','maker2','m2',true,false),
 ('t','checker','c',false,true), ('t','other','c2',false,true),
 ('u','maker','m',true,false), ('u','checker','c',false,true);
