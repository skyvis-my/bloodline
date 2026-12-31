// Every body in this suite reads a verification-gated project: the upstream config fixture
// sets projectConfig.http.authVerificationsPerActor.user and an auth.mfa.encryption_key, and
// seeds a user row through the user module service. The reference boot under
// extensions/borm/commerce/medusa has neither option, and the paired harness reaches both
// servers over HTTP only, so there is no container to resolve. Nothing here can execute
// until that config and a user-seed route exist.
export const BLOCKED = {
  "requires email verification before MFA during login": "not executable over HTTP: needs container, getContainer, Modules",
  "doesn't give an actor to the token returned when an unverified login enables a factor": "not executable over HTTP: needs container, getContainer, Modules",
  "doesn't put an MFA challenge in the token of a login that requires verification": "not executable over HTTP: needs container, getContainer",
  "refuses to complete an MFA challenge while verification is pending": "not executable over HTTP: needs container, getContainer, Modules",
}
