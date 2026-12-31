// Admin invite token-rejection bodies, pinned byte for byte to the commit in ../../sources.json:
// integration-tests/http/__tests__/invite/admin/invite.spec.ts, the three declarations at lines
// 124-150, 152-189 and 191-217. Nothing inside these bodies is edited, so every name they read
// arrives from the runner in ./invitations.test.mjs.
//
// These are the only three declarations in the pinned file that touch no in-process module: an
// unknown token, an already accepted token and an expired one, each posted over Admin HTTP with a
// shopper session. The runner supplies dbConnection.raw for the one statement the expired-token
// body sends, and it refuses any other statement instead of running it.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,invite,dbConnection}) {
      it("should fail to accept an invite given an invalid token", async () => {
        expect.assertions(2)
        const signup = await api.post("/auth/user/emailpass/register", {
          email: "test@medusa-commerce.com",
          password: "secret_password",
        })

        // Some malformed token
        const token =
          "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpbnZpdGVfaWQiOiJpbnZpdGVfMDFGSFFWNlpBOERRRlgySjM3UVo5SjZTOTAiLCJyb2xlIjoiYWRtaW4iLCJ1c2VyX2VtYWlsIjoic2ZAc2RmLmNvbSIsImlhdCI6MTYzMzk2NDAyMCwiZXhwIjoxNjM0NTY4ODIwfQ.ZsmDvunBxhRW1iRqvfEfWixJLZ1zZVzaEYST38Vbl00"

        await api
          .post(
            `/admin/invites/accept?token=${token}`,
            {
              first_name: "test",
              last_name: "testesen",
            },
            {
              headers: { authorization: `Bearer ${signup.data.token}` },
            }
          )
          .catch((err) => {
            expect(err.response.status).toEqual(401)
            expect(err.response.data.message).toEqual("Unauthorized")
          })
      })
      it("should fail to accept an already accepted invite ", async () => {
        const signup = await api.post("/auth/user/emailpass/register", {
          email: "test@medusa-commerce.com",
          password: "secret_password",
        })

        await api.post(
          `/admin/invites/accept?token=${invite.token}`,
          {
            first_name: "Test",
            last_name: "User",
          },
          {
            headers: { authorization: `Bearer ${signup.data.token}` },
          }
        )

        const signupAgain = await api.post("/auth/user/emailpass/register", {
          email: "another-test@medusa-commerce.com",
          password: "secret_password",
        })

        const error = await api
          .post(
            `/admin/invites/accept?token=${invite.token}`,
            {
              first_name: "Another Test",
              last_name: "User",
            },
            {
              headers: { authorization: `Bearer ${signupAgain.data.token}` },
            }
          )
          .catch((e) => e.response)

        expect(error.status).toEqual(401)
        expect(error.data.message).toEqual("Unauthorized")
      })
      it("should fail to accept with an expired token", async () => {
        const signup = await api.post("/auth/user/emailpass/register", {
          email: "test@medusa-commerce.com",
          password: "secret_password",
        })

        await dbConnection.raw(
          `UPDATE "invite" SET expires_at = NOW() - INTERVAL '1 day' WHERE id = ?`,
          [invite.id]
        )

        const error = await api
          .post(
            `/admin/invites/accept?token=${invite.token}`,
            {
              first_name: "Another Test",
              last_name: "User",
            },
            {
              headers: { authorization: `Bearer ${signup.data.token}` },
            }
          )
          .catch((e) => e.response)

        expect(error.status).toEqual(401)
        expect(error.data.message).toEqual("Unauthorized")
      })
}
