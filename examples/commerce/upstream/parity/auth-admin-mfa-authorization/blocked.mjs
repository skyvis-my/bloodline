// Skipped: the declaration reaches for something the paired HTTP harness does not have.
// generateResetPasswordTokenWorkflow and the module services need Medusa's in-process
// container; dbConnection needs the test database handle; jest.fn is the mock registry.
// The other declarations in this file run over HTTP against both servers.
export const BLOCKED = {
  "does not complete the challenge after the password was reset": "not executable over HTTP: needs getContainer, generateResetPasswordTokenWorkflow",
}
