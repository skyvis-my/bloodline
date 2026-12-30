# P11 After-Sales: Parity Position

The [SQL prototype](prototype/) is retained for parity research. Historical paths under `native/admin/p11_aftersales/` refer to these files. The application and migration rehearsal use the shared Medusa store and leave this prototype uninstalled.

**37/94 COVERED, 6 PARTIAL, 51 MISSING** (returns, claims, exchanges, refunds, order edits, order changes).

Genuinely covered: full returns lifecycle (draft/request/receive/confirm/cancel), return and claim action CRUD, exchange lifecycle with inbound/outbound items, order edit create/confirm/cancel with shipping, order changes apply/cancel with internal_note, return and refund reason CRUD, store-initiated returns, denial matrix (401/403/404). All backed by existing native SQL handlers and verified by p11 write/read/deny check suites.

Remaining distance: locale-based translation of shipping names and tax descriptions across all after-sales contexts (29 declarations), promotion adjustment recalculation during order edits (10), stock reservation and cross-location inventory management (4), carry_over_promotions flag for claims and exchanges (4), multi-batch partial receiving with damage accumulation (2 PARTIAL + 1 MISSING), payment collection creation on edit confirm (1), tax provider data persistence on retax (1). These require promotion engine, reservation system, and translation module integration beyond the current native scope.

Files: 12 in native/admin/p11_aftersales/ (4 SQL, 8 Blood). Entry point: p11_study() calling 7 sub-suites.
