// Skipped: the declaration reaches for something the paired HTTP harness does not have.
// generateResetPasswordTokenWorkflow and the module services need Medusa's in-process
// container; dbConnection needs the test database handle; jest.fn is the mock registry.
// The other declarations in this file run over HTTP against both servers.
export const BLOCKED = {
  "should allow an admin identity to sign in as a customer to create a customer account by default": "not executable over HTTP: needs container, generateStoreHeaders, generatePublishableKey",
  "should successfully reset password": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should reject replaying a reset token after a successful password update": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should invalidate previously issued reset tokens when a new one is generated": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should ensure you can only update password": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should fail if token has expired": "not executable over HTTP: needs container, dbConnection, generateResetPasswordTokenWorkflow",
  "should fail if update is attempted on different actor type": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should fail if token secret is incorrect": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should emit metadata in password reset event": "not executable over HTTP: needs container, jest, Modules, AuthWorkflowEvents",
  "should refuse to refresh a token issued before the password was reset": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should reject a session created before the password was reset": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should preserve custom app_metadata fields on token refresh": "not executable over HTTP: needs container, Modules",
  "should preserve user_metadata from the provider identity on token refresh": "not executable over HTTP: needs container, Modules",
}
