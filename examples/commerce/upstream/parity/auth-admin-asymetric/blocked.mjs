// Skipped: the declaration reaches for something the paired HTTP harness does not have.
// generateResetPasswordTokenWorkflow and the module services need Medusa's in-process
// container; dbConnection needs the test database handle; jest.fn is the mock registry.
// The other declarations in this file run over HTTP against both servers.
export const BLOCKED = {
  "should successfully reset password": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow, ContainerRegistrationKeys",
  "should ensure you can only update password": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow, ContainerRegistrationKeys",
  "should fail if token has expired": "not executable over HTTP: needs container, dbConnection, generateResetPasswordTokenWorkflow",
  "should fail if update is attempted on different actor type": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
  "should fail if token secret is incorrect": "not executable over HTTP: needs container, generateResetPasswordTokenWorkflow",
}
