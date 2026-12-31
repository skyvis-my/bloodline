// Native Admin soft-deleted product listing and variant-delete shapes, market server only. The
// pinned bodies and the product fixture runner live with the paired suite so both servers read one
// copy.
import assert from "node:assert/strict"
import "../../parity/product-admin-soft-delete/run.test.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
