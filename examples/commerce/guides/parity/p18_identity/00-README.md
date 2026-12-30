# p18 Identity -- Parity Position

Lane: Users, API keys, publishable keys, audit logs, events, notifications (83 declarations).
Covered: 44 (53%) -- basic CRUD, tenant isolation, role management, key lifecycle, event retry/discard, notification scoping.
Partial: 20 (24%) -- self-delete guard and key search have valid SQL but need route wiring; audit middleware reads journal but cannot record denials; event retry response shape differs.
Missing: 19 (23%) -- auth identity cascade (SQL references non-existent tables), secret key Basic auth (transport layer), sensitive event suppression, granular RBAC policies, audit middleware recording, unsupported bus mode.
Blockers: (1) Wire 4 valid p18 SQL functions into HTTP routes, (2) fix auth cascade SQL to use actual schema, (3) add secret key transport, (4) filter sensitive events in query.
Files: 4 SQL + 4 Blood checks in native/admin/p18_identity/; 6 ledgers in guides/parity/p18_identity/.
