-- First migration for the Bloodline auth add-on: the account directory, the code challenges, the stored
-- sessions, the delivery queue and the throttle buckets. It has no prerequisite and creates its own schema,
-- so `auth migrate` can apply it to an empty database. Everything is qualified and the search_path is
-- pinned, so a stray schema on the migration login cannot redirect a write, and no grants are declared:
-- provisioning decides which logins reach these tables, and the API login needs only the columns its
-- queries name.
--
-- Nothing here drops a table, a column or a row, and nothing rewrites an existing one. `addons disable`
-- takes the mount away and lets its cookie expire while the data stays, so a re-enable and a rollback
-- rehearsal both have something to read; discarding a subject's history is its own reviewed act rather than
-- a side effect of removing a package.
--
-- Two time units, deliberately. Every instant the service compares against its own clock -- a challenge or
-- session expiry, a delivery lease, a backoff, a bucket refill -- is a bigint of unix seconds, which is the
-- unit the signed session cookie already carries, since bloodline/security/session.blood writes `expires_at` as
-- digits and compares it to the injected clock. A writer therefore passes the number it computed, no CHECK
-- straddles two clocks, and an injected clock in a test moves expiry without touching the server's. The
-- database stamps `created_at` and `updated_at` only where nothing reads them back into a decision.
--
-- No tenant column anywhere. A subject is one principal across the store, and the plan keeps membership and
-- organisation policy in the application, so the gate that scopes an order to a tenant is the one that
-- decides whether this subject belongs to it. Two tenants may resolve the same subject and that is the
-- intent; what they may then do is not this schema's question. The cost is honest and stated at the
-- directory: one mailbox resolves to one subject store-wide.
--
-- No seeded row, although the local email-code flow starts from one account. A migration cannot tell which
-- environment it is landing in, and `auth doctor` has to be able to refuse a development fixture in a
-- production schema, so the fixture belongs to the generated seed path that knows the difference.
--
-- No audit table. Outcomes and evidence already have an owner in the AuditSink a handler declares, and a
-- second record of the same actions here would be a second place to keep an address out of.

SET search_path = auth, pg_catalog;

CREATE SCHEMA IF NOT EXISTS auth;

-- The version this add-on owns. `auth doctor` reads it with
-- obj_description('auth'::regnamespace, 'pg_namespace') and refuses a mismatch before serving. It is a
-- comment rather than a table because the five tables here are the add-on's surface and the marker is not
-- part of it, and because `auth migrate` already keeps the ledger of which files landed. Widening a CHECK
-- below or adding a table is a new file and a new number.
COMMENT ON SCHEMA auth IS 'bloodline-auth/1';

-- One row per application subject, holding nothing but the external identity it was proven against and
-- whether that subject may act. `id` is what a verifier hands back through Identity, what a session and a
-- challenge point at, and the whole read path for an already-signed-in request, so it is the primary key on
-- its own and no index leads with anything else.
--
-- The unique pair (method, identifier) is the plan's "store identities under a unique method and canonical
-- identifier". It is the request path for a code -- an address comes in and resolves to a subject or to
-- nothing -- so the constraint is the lookup and no second index is wanted. One mailbox therefore names one
-- subject store-wide, and a second login provider binds to the same subject under its own method value
-- instead of copying the row; that link is explicit and opt-in, and adding a method is a CHECK widened in a
-- later file rather than a change to any key here.
--
-- identifier is stored already canonical and the CHECKs refuse anything else, including a value that merely
-- differs in case or leading space from its own canonical form. Without that, the unique pair would be a
-- case-sensitive coincidence and a row written outside the registry could found a second subject for a
-- mailbox the writer would have folded onto the first. The two arms are the two ways a subject arrives: an
-- address, canonicalised by the writer and shaped like one here, or the app's own opaque user id under
-- 'external', which is what lets an existing directory adopt this schema without a duplicate table of
-- profiles, names or preferences beside it.
--
-- status is read on every session resolution. Resolution is therefore two point lookups -- a session by its
-- digest, this row by its primary key -- and never a scan across a column nobody indexed, which is the whole
-- cost of checking the account at all. A subject is disabled rather than deleted so its sessions, challenges
-- and evidence stay attributable. Revocation is a separate act: an unrevoked session resumes the moment
-- status returns to 'active', so a login that must not come back is revoked in auth.sessions, not paused here.
CREATE TABLE auth.accounts (
    id         text                         NOT NULL,
    method     text                         NOT NULL,
    identifier text                         NOT NULL,
    status     text                         NOT NULL DEFAULT 'active',
    created_at timestamp with time zone     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE (method, identifier),
    CHECK (id COLLATE "C" ~ '^[0-9a-f]{16,64}$'),
    CHECK (method IN ('email', 'external')),
    CHECK (status IN ('active', 'disabled')),
    CHECK (
        (method = 'email'
            AND identifier = btrim(identifier)
            AND split_part(identifier, '@', 2) = lower(split_part(identifier, '@', 2))
            AND octet_length(identifier) BETWEEN 3 AND 254
            AND identifier COLLATE "C" ~ '^[^@[:cntrl:][:space:]]+@[^@[:cntrl:][:space:]]+\.[^@[:cntrl:][:space:]]+$')
        OR
        (method = 'external'
            AND identifier COLLATE "C" ~ '^[0-9a-f]{16,128}$')
    )
);

-- A code in flight. A challenge is never named from outside: the client holds the code, and the only way in
-- is the live row for an account and a purpose, so the table has no handle column and no reason to invent
-- one. The columns that survive are the ones the plan binds a code to -- an account, a purpose, an expiry --
-- and the counter a failed attempt moves.
--
-- code_mac is a keyed digest of the code, never the code, and the writer keys it over the account and the
-- purpose as well, so a digest cannot be replayed against another subject or another flow and a database
-- read cannot mint a sign-in. Its width is fixed because the keyed function behind it has one output size,
-- and a shorter value is a bug rather than a cheaper digest.
--
-- state carries consumed apart from superseded because the two mean different things downstream: a
-- superseded row is a code that was never used and must still count against a resend, and a consumed row is
-- the one that minted a session. Verifying takes the live row FOR UPDATE inside the same transaction that
-- writes the session, so two concurrent submissions of one code settle on one session and the loser reads
-- a row that is no longer issued.
--
-- settled_at is stamped exactly when a row leaves 'issued', and the CHECK that ties the two is bidirectional:
-- history cannot be settled without a stamp, and a live row cannot carry one. Its upper tail is deliberately
-- unbounded, because a late resend supersedes a code after that code expired, and a constraint that assumed
-- a settle lands inside the lifetime would refuse the ordinary case.
--
-- The partial unique index is what "supersede prior codes on resend" means at the boundary: one issued row
-- per account and purpose, so a resend marks its predecessor superseded first and two concurrent resends
-- conflict instead of mailing twice. Rows outside 'issued' are history and stay unindexed by it, which is
-- also the prune path below.
--
-- attempts persists even when verification fails, which is what "bounded attempts" protects: the counter has
-- to survive the request that was refused. The ceiling here is a boundary, not the policy -- the service
-- refuses long before 32 -- and it exists so a row can never claim an unbounded number of tries because a
-- writer forgot to stop counting.
--
-- No recipient column. The address a code goes to is the identifier on the account the row already points
-- at, so storing it again would only add a second place for a challenge to be bound to an address it was
-- never sent to, and a plaintext copy of an address the table does not need.
CREATE TABLE auth.challenges (
    seq        bigserial                    NOT NULL,
    account_id text                         NOT NULL,
    purpose    text                         NOT NULL,
    code_mac   bytea                        NOT NULL,
    attempts   bigint                       NOT NULL DEFAULT 0,
    state      text                         NOT NULL DEFAULT 'issued',
    issued_at  bigint                       NOT NULL,
    expires_at bigint                       NOT NULL,
    settled_at bigint,
    PRIMARY KEY (seq),
    FOREIGN KEY (account_id) REFERENCES auth.accounts(id),
    CHECK (purpose IN ('sign-in')),
    CHECK (state IN ('issued', 'consumed', 'superseded', 'voided')),
    CHECK (octet_length(code_mac) = 32),
    CHECK (attempts BETWEEN 0 AND 32),
    CHECK (expires_at > issued_at),
    CHECK (settled_at IS NULL OR settled_at >= issued_at),
    CHECK ((state = 'issued') = (settled_at IS NULL))
);

CREATE UNIQUE INDEX auth_challenge_live ON auth.challenges (account_id, purpose) WHERE state = 'issued';
CREATE INDEX auth_challenge_settled     ON auth.challenges (seq)                 WHERE state <> 'issued';

-- One row per login that can be revoked. The primary key is the digest of the opaque handle, not the handle:
-- the handle lives only in the cookie, so a read of this table cannot be turned into a list of live
-- credentials, and resolution is still the one indexed point lookup a request needs -- cookie, digest, row,
-- account status. Nothing else is addressable, which is why no handle column exists.
--
-- csrf is the per-session token, stored in the clear because GET /auth/session has to hand it back and the
-- proof it provides is possession rather than secrecy. Its shape and width restate what
-- bloodline/security/session.blood will accept from a cookie -- lower hex, twice the 16 to 64 bytes it permits -- so
-- a row written beside the registry cannot hold a token no response can return.
--
-- revoked_at is the revocation. A revoked row keeps its place rather than being deleted so that "after
-- revocation commits, the next lookup must fail" is a state a doctor can observe and a sign-out can be
-- replayed safely; the sweep below is what eventually takes it away.
--
-- The partial index per account serves the two reads that are not the point lookup: revoke every live session
-- for a subject, and answer how many a subject holds. The absence of a revocation is not liveness -- a row
-- whose expiry passed stays in this index until the sweep reaches it -- so both reads bound expires_at
-- against the clock they are called with, and the key carries that column precisely so they can stay
-- index-only. The second index orders the bounded expiry batch oldest-first without a sort and carries the
-- key, so the delete takes the prefix it names rather than a filtered heap.
CREATE TABLE auth.sessions (
    handle_digest bytea                     NOT NULL,
    account_id    text                      NOT NULL,
    csrf          text                      NOT NULL,
    issued_at     bigint                    NOT NULL,
    expires_at    bigint                    NOT NULL,
    revoked_at    bigint,
    PRIMARY KEY (handle_digest),
    FOREIGN KEY (account_id) REFERENCES auth.accounts(id),
    CHECK (octet_length(handle_digest) = 32),
    CHECK (csrf COLLATE "C" ~ '^[0-9a-f]{32,128}$'),
    CHECK (expires_at > issued_at),
    CHECK (revoked_at IS NULL OR revoked_at >= issued_at)
);

CREATE INDEX auth_sessions_account ON auth.sessions (account_id, expires_at) WHERE revoked_at IS NULL;
CREATE INDEX auth_sessions_expiry  ON auth.sessions (expires_at, handle_digest);

-- Mail waiting to go out. Delivery stays outside the transaction that consumed a challenge, so a row here is
-- the only way a code reaches a mailbox, and the same reasons as hp.outbox apply: an event identity so a
-- consumer can deduplicate, a generation so an acknowledgement cannot land on a row someone else re-claimed,
-- a lease so a dead worker's claim expires, and quarantine so a row that cannot be delivered stops being
-- retried forever.
--
-- seq is the key; event_id is unique beside it because the two answer different questions. A consumer that
-- deduplicates needs an identity that survives re-enqueueing the same event, and a worker needs a position to
-- walk, which is the only thing a queue order can be built from.
--
-- kind is pinned to the sinks that exist, unlike the throttle scopes below: a queue row naming a sink nobody
-- dispatches is a row that will be quarantined at the cost of the code it carries, so the CHECK is the
-- cheaper answer and adding a kind is the migration that adds the sink.
--
-- payload is bytea rather than text, and bounded. The bound is what a sink will accept, not a claim that the
-- body is sealed: sealing is the writer's contract, and the type is what makes putting a plaintext address
-- and code in this column a deliberate act instead of the easy one. Nothing here reads the payload back.
--
-- No recipient column, for the same reason challenges has none, and no account delete path: the FK restricts,
-- so a subject with undelivered mail cannot disappear underneath it.
--
-- The claim walks the queue in (available_at, seq) order, which is what this partial index is keyed for and
-- what the flow wants: a row pushed back for retry goes behind mail that has not been tried yet instead of
-- holding the head of the line, and seq keeps two rows released in the same second in write order. Sorting by
-- seq alone reads the primary key instead and loses the backoff ordering, so the claim's ORDER BY is part of
-- the schema's contract with the worker. Deliverability is the predicate rather than a value to sort by, so
-- delivered and quarantined rows are absent from the index rather than leading it, and rows under an
-- unexpired lease are filtered after the index: they are a small transient set, and widening the key for a
-- column the queue is not ordered by would be paid for on every write.
CREATE TABLE auth.outbox (
    seq          bigserial                  NOT NULL,
    event_id     text                       NOT NULL,
    account_id   text                       NOT NULL,
    kind         text                       NOT NULL,
    payload      bytea                      NOT NULL,
    attempts     bigint                     NOT NULL DEFAULT 0,
    generation   bigint                     NOT NULL DEFAULT 0,
    available_at bigint                     NOT NULL,
    lease_until  bigint,
    delivered    boolean                    NOT NULL DEFAULT false,
    quarantined  boolean                    NOT NULL DEFAULT false,
    delivered_at bigint,
    created_at   timestamp with time zone   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (seq),
    UNIQUE (event_id),
    FOREIGN KEY (account_id) REFERENCES auth.accounts(id),
    CHECK (event_id COLLATE "C" ~ '^[0-9a-f]{32}$'),
    CHECK (kind IN ('email-code')),
    CHECK (octet_length(payload) BETWEEN 1 AND 4096),
    CHECK (attempts BETWEEN 0 AND 16),
    CHECK (generation >= 0),
    CHECK (NOT (delivered AND quarantined)),
    CHECK (delivered_at IS NULL OR delivered),
    CHECK (NOT (delivered AND attempts = 0))
);

CREATE INDEX auth_outbox_pending ON auth.outbox (available_at, seq) WHERE NOT delivered AND NOT quarantined;

-- Throttle buckets: one row per limited operation and subject of limitation, refilled by the service rather
-- than by the clock in the database. This is where "bounded attempts and shared resend limits" live, so a
-- resend and a first request draw on the same bucket instead of each keeping their own count.
--
-- (scope, key) is the identity and the only read path, which is why the pair is the whole primary key and no
-- second index is wanted for the hot path. scope names the limited operation; key is a lower-hex digest of
-- whatever is being limited -- a subject id, or a keyed address for a request that resolved to no subject at
-- all, so an unknown address still meets a limit and the address itself never reaches this table.
--
-- No scope list, against the argument for pinning outbox.kind. A bucket whose scope nobody checks is inert
-- rather than harmful, and naming a limited operation should not require a migration; the grammar is what
-- this file can insist on. No foreign key either, for the same reason: a bucket outlives or precedes the
-- subject it counts against.
--
-- tokens and capacity are a refill bucket, and the CHECK that tokens cannot exceed capacity is what makes a
-- writer that refilled past its own ceiling fail instead of quietly granting a longer burst. capacity is
-- pinned per row by the service so a limit change is a reviewed write rather than a schema change.
-- version is the counter a versioned update compares. The stale index is the prune path: oldest-touched
-- first, carrying the key, so a bounded batch is picked by an index-only prefix scan instead of a sort over
-- every bucket the service has ever refilled.
CREATE TABLE auth.limits (
    scope      text                         NOT NULL,
    key        text                         NOT NULL,
    tokens     bigint                       NOT NULL,
    capacity   bigint                       NOT NULL,
    version    bigint                       NOT NULL DEFAULT 0,
    updated_at bigint                       NOT NULL,
    PRIMARY KEY (scope, key),
    CHECK (scope COLLATE "C" ~ '^[a-z][a-z0-9_-]{0,31}$'),
    CHECK (key COLLATE "C" ~ '^[0-9a-f]{16,64}$'),
    CHECK (capacity BETWEEN 1 AND 1000000),
    CHECK (tokens BETWEEN 0 AND capacity),
    CHECK (version >= 0)
);

CREATE INDEX auth_limits_stale ON auth.limits (updated_at, scope, key);
