INSERT INTO hp.members (tenant, actor, principal, can_post, can_approve)
VALUES ('t','maker','m',true,false), ('t','checker','c',false,true);

INSERT INTO hp.accounts (tenant,id,currency,balance)
SELECT 't', prefix || w, 'MYR', CASE prefix WHEN 'a' THEN 100000 ELSE 0 END
FROM generate_series(0,:workers - 1) w CROSS JOIN (VALUES ('a'),('b')) t(prefix);

INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
SELECT 't', 'w' || w || '-' || n, 'maker',
       CASE WHEN :'load' = 'hot' THEN 'a0' ELSE 'a' || w END, 'b' || w, 'MYR', 1
FROM generate_series(0,:workers - 1) w
CROSS JOIN generate_series(0, CASE WHEN :'load' = 'duplicate' THEN 11 ELSE 111 END) n
UNION ALL SELECT 't','shared','maker','a0','b0','MYR',1 WHERE :'load' = 'duplicate'
UNION ALL SELECT 't','queue-' || n,'maker','a0','b0','MYR',1
FROM generate_series(1,1000) n WHERE :'load' = 'backlog';

SELECT count(*) FROM hp.instructions WHERE hp.approve(tenant,id,'checker') = 'approved';
