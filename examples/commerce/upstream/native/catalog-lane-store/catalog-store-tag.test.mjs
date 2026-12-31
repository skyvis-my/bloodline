// Native store catalog lane (lead 28): runs the byte-exact upstream declarations pinned in
// ../../parity/catalog-store-tag through the native server. The suite owns its fixtures; this wrapper only
// gives the lane a per-file database reset, the same shape as ../catalog-lane-admin.
import "../../parity/catalog-store-tag/run.test.mjs"
