import {describe} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Pinned candidate suite, skipped on both servers because the prerequisite is an issuer, not a route.
//
// All three bodies sign a JWT with a fixture jwtSecret, POST it to /cloud/auth/users, then exchange the
// returned refresh token. Reference Medusa needs the Medusa Cloud module and its JWKS, which the
// disposable application in ../run.sh does not install, and the native server mounts no /cloud or /auth
// routes at all (examples/commerce/upstream/routes.txt). The pinned bodies also depend on
// createAdminUser's bearer token and on reading auth_identity rows, so no fixture in this runner can
// supply the setup without rewriting upstream text.
//
// The native identity surface these bodies describe is partially covered elsewhere, which is why this is
// a candidate rather than a gap: native/settings/users.test.mjs replays four pinned rows of
// integration-tests/http/__tests__/user/admin/user.spec.ts against the staff directory, and the native
// reset-token path is checked there. What stays unproven is cloud-provider linking, the repeat-email
// returns-existing-user rule, and the 401 for a non-cloud provider. The native server has no /auth routes
// to consume a refresh token, so the second and third bodies cannot pass even with an issuer.
//
// Nothing in these bodies persists or projects secret material: the fixture jwtSecret stays client-side
// and the issued token is only carried in an Authorization header. Any native implementation must keep
// that property, and must not echo either value in a response body or a log line.
for (const store of directories()) describe(store.name+" admin cloud auth identities",{skip:"no cloud issuer or /cloud and /auth routes on either server"},()=>cases(store))
