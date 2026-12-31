// Trace table for the native auth-admin session group. Every entry names the upstream
// declaration at the pin that the case reproduces, so a reader can diff the assertion against
// integration-tests/http/__tests__/auth/admin/auth.spec.ts without hunting for line numbers.
export const SPEC = "integration-tests/http/__tests__/auth/admin/auth.spec.ts"

export const emailpass = (actor, step) => `/auth/${actor}/emailpass${step ? `/${step}` : ""}`

export const cases = [
  {name: "exchanges a credential token for a session grant", spec: SPEC, line: 26,
    upstream: "Invite + registration + authentication flow"},
  {name: "refuses to exchange the same credential twice", spec: SPEC, line: 364,
    upstream: "should reject replaying a reset token after a successful password update"},
  {name: "answers an unknown credential and a malformed one alike", spec: SPEC, line: 213,
    upstream: "should respond with 401 on sign in, if email does not exist"},
  {name: "rejects an exchange body that is not exactly one credential", spec: SPEC, line: 580,
    upstream: "should fail if no token is passed"},
  {name: "keeps a customer credential out of a staff session", spec: SPEC, line: 597,
    upstream: "should fail if update is attempted on different actor type"},
  {name: "rotates the credential on refresh and retires the presented secret", spec: SPEC, line: 712,
    upstream: "should refresh the token successfully"},
  {name: "carries the identity and the provider across a refresh", spec: SPEC, line: 909,
    upstream: "should include auth_provider in the JWT and preserve it on token refresh"},
  {name: "refuses a session grant on the credential-only routes", spec: SPEC, line: 459,
    upstream: "should reject session bearer tokens on the password update endpoint"},
  {name: "clears the session and refuses it afterwards", spec: SPEC, line: 800,
    upstream: "should reject a session created before the password was reset"},
  {name: "holds one tenant's grants out of another tenant's reach", spec: SPEC, line: 227,
    upstream: "should allow an admin identity to sign in as a customer to create a customer account by default"},
]
