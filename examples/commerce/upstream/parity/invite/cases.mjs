import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,invite}) {
      it("should create, list, retrieve, and accept (deleting) an invite", async () => {
        const createdInvite = (
          await api.post(
            "/admin/invites",
            {
              email: "test@medusa-commerce.com",
            },
            adminHeaders
          )
        ).data.invite

        expect(createdInvite).toEqual(
          expect.objectContaining({
            email: "test@medusa-commerce.com",
          })
        )

        const listInvites = (await api.get("/admin/invites", adminHeaders)).data
          .invites

        expect(listInvites).toEqual([
          expect.objectContaining({
            email: "invite@medusa-commerce.com",
          }),
          expect.objectContaining({
            email: "test@medusa-commerce.com",
          }),
        ])

        const getInvite = (
          await api.get(`/admin/invites/${createdInvite.id}`, adminHeaders)
        ).data.invite

        expect(getInvite).toEqual(
          expect.objectContaining({
            email: "test@medusa-commerce.com",
          })
        )

        const signup = await api.post("/auth/user/emailpass/register", {
          email: "test@medusa-commerce.com",
          password: "secret_password",
        })

        expect(signup.status).toEqual(200)
        expect(signup.data).toEqual({ token: expect.any(String) })

        const acceptedInvite = (
          await api.post(
            `/admin/invites/accept?token=${createdInvite.token}`,
            {
              first_name: "Test",
              last_name: "User",
            },
            { headers: { authorization: `Bearer ${signup.data.token}` } }
          )
        ).data.user

        expect(acceptedInvite).toEqual(
          expect.objectContaining({
            email: "test@medusa-commerce.com",
          })
        )
      })
      it("should reject accepting an invite with another user's session", async () => {
        const createSession = await api.post("/auth/session", {}, adminHeaders)
        const [cookie] = createSession.headers["set-cookie"][0].split(";")

        const error = await api
          .post(
            `/admin/invites/accept?token=${invite.token}`,
            {
              first_name: "Test",
              last_name: "User",
            },
            { headers: { Cookie: cookie } }
          )
          .catch((e) => e.response)

        expect(error.status).toEqual(400)
        expect(error.data.message).toEqual(
          "The user is already authenticated and cannot accept an invite."
        )
      })
      it("should resend an invite", async () => {
        const resendResponse = (
          await api.post(`/admin/invites/${invite.id}/resend`, {}, adminHeaders)
        ).data.invite

        // Resending an invite regenerates the token
        expect(resendResponse.token).toBeDefined()
        expect(resendResponse.token).not.toEqual(invite.token)
      })
      it("should delete an invite", async () => {
        const deleteResponse = (
          await api.delete(`/admin/invites/${invite.id}`, adminHeaders)
        ).data

        expect(deleteResponse).toEqual({
          id: invite.id,
          object: "invite",
          deleted: true,
        })
      })
      it("should handle invite with non-existent role gracefully", async () => {
        // Try to create invite with non-existent role
        const error = await api
          .post(
            "/admin/invites",
            {
              email: "invalid-role-test@medusa-commerce.com",
              roles: [{ role_id: "non_existent_role_id" }],
            },
            adminHeaders
          )
          .catch((e) => e.response)

        expect(error.status).toEqual(400)
        expect(error.data.message).toContain("role")
      })
}
