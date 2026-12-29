
CREATE TABLE IF NOT EXISTS app_user (
    "id" text PRIMARY KEY,
    "name" text NOT NULL,
    "email" text NOT NULL,
    "emailVerified" boolean NOT NULL DEFAULT true,
    "image" text,
    "createdAt" timestamptz NOT NULL DEFAULT now(),
    "updatedAt" timestamptz NOT NULL DEFAULT now(),
    "status" text NOT NULL DEFAULT 'active'
);

CREATE UNIQUE INDEX IF NOT EXISTS "app_user_email_key" ON app_user ("email");

COMMENT ON TABLE app_user IS 'Pre-existing account directory; Better Auth reads it through user.modelName.';
COMMENT ON COLUMN app_user."status" IS 'active | suspended. Enforced by the peer''s own guarded route, not by Better Auth.';
