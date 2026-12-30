ALTER TABLE market.invites ADD COLUMN token_digest bytea;
CREATE UNIQUE INDEX invite_digest ON market.invites(tenant,token_digest) WHERE token_digest IS NOT NULL;
