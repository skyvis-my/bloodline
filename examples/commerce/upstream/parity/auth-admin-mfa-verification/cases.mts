import {it as test} from "node:test"
import {expect} from "expect"
import {BLOCKED} from "./blocked.mjs"

// Upstream writes these bodies in TypeScript. They are pinned verbatim below the first
// it() line, so this file is .mts and node strips the types at load; no assertion,
// string or indent inside a body is touched. blocked.mjs names the declarations the
// paired HTTP harness cannot execute and the shim skips exactly those, with the reason
// printed in the test report instead of a pass that never happened.
const it=(title,body)=>BLOCKED[title]?test(title,{skip:BLOCKED[title]},body):test(title,body)

export function cases({api,adminHeaders,jwt,getContainer,Modules,generateTotpCode,enrollmentCode,createUserWithMfa,createAuthMfaChallenge}) {
      it("requires email verification before MFA during login", async () => {
        const container = getContainer()
        const email = "mfa-verify@medusa.js"
        const password = "secret_password"
        const { secret } = await createUserWithMfa(
          api,
          container,
          email,
          password
        )

        const login = await api.post("/auth/user/emailpass", {
          email,
          password,
        })

        expect(login.status).toEqual(200)
        expect(login.data.verification_required).toEqual(true)
        expect(login.data.token).toEqual(expect.any(String))
        expect(login.data.mfa_required).toBeUndefined()
        expect(login.data.mfa_challenge).toBeUndefined()

        const loginToken = jwt.decode(login.data.token) as Record<
          string,
          unknown
        >
        expect(loginToken.actor_id).toEqual("")

        const authModule: IAuthModuleService = container.resolve(Modules.AUTH)
        const verification = await authModule.requestAuthVerification({
          auth_identity_id: loginToken.auth_identity_id as string,
          entity_id: email,
          entity_type: "email",
          code_provider: "token",
        })

        const confirmed = await api.post(
          "/auth/verification/confirm",
          { code: verification.code },
          { headers: { authorization: `Bearer ${login.data.token}` } }
        )

        expect(confirmed.status).toEqual(200)
        expect(confirmed.data.verified_at).toEqual(expect.any(String))

        const refresh = await api.post(
          "/auth/token/refresh",
          {},
          { headers: { authorization: `Bearer ${login.data.token}` } }
        )

        expect(refresh.status).toEqual(200)
        expect(refresh.data).toEqual({
          mfa_required: true,
          mfa_challenge: expect.objectContaining({
            auth_identity_id: loginToken.auth_identity_id,
            methods: expect.arrayContaining(["totp"]),
          }),
          token: expect.any(String),
        })

        const totpCode = generateTotpCode({ secret })
        const authenticated = await api.post(
          `/auth/mfa/challenges/${refresh.data.mfa_challenge.id}/verify`,
          { method: "totp", code: totpCode },
          { headers: { authorization: `Bearer ${refresh.data.token}` } }
        )

        expect(authenticated.status).toEqual(200)

        const decoded = jwt.decode(authenticated.data.token) as Record<
          string,
          unknown
        >
        expect(decoded).toEqual(
          expect.objectContaining({
            actor_id: expect.any(String),
            actor_type: "user",
            auth_identity_id: loginToken.auth_identity_id,
            auth_provider: "emailpass",
          })
        )
        expect(decoded.actor_id).not.toEqual("")
      })
      it("doesn't give an actor to the token returned when an unverified login enables a factor", async () => {
        const container = getContainer()
        const email = "mfa-enroll-unverified@medusa.js"
        const password = "secret_password"

        const signup = await api.post("/auth/user/emailpass/register", {
          email,
          password,
        })
        const { auth_identity_id } = jwt.decode(signup.data.token) as {
          auth_identity_id: string
        }

        const userModule: IUserModuleService = container.resolve(Modules.USER)
        const authModule: IAuthModuleService = container.resolve(Modules.AUTH)
        const user = await userModule.createUsers({ email })
        await authModule.updateAuthIdentities({
          id: auth_identity_id,
          app_metadata: { user_id: user.id },
        })

        const login = await api.post("/auth/user/emailpass", {
          email,
          password,
        })

        expect(login.data.verification_required).toEqual(true)

        const authHeader = {
          headers: { authorization: `Bearer ${login.data.token}` },
        }
        const setup = await api.post(
          "/auth/mfa/factors",
          { provider: "totp", label: "Authenticator app" },
          authHeader
        )
        const verified = await api.post(
          `/auth/mfa/factors/${setup.data.mfa_factor.id}/verify`,
          { code: await enrollmentCode(setup.data.secret) },
          authHeader
        )

        expect(verified.status).toEqual(200)

        const token = jwt.decode(verified.data.token) as Record<string, unknown>
        expect(token.actor_id).toEqual("")

        const me = await api
          .get("/admin/users/me", {
            headers: { authorization: `Bearer ${verified.data.token}` },
          })
          .catch((e) => e.response)

        expect(me.status).toEqual(401)
      })
      it("doesn't put an MFA challenge in the token of a login that requires verification", async () => {
        const container = getContainer()
        const email = "mfa-unverified-login@medusa.js"
        const password = "secret_password"
        await createUserWithMfa(api, container, email, password)

        const login = await api.post("/auth/user/emailpass", {
          email,
          password,
        })

        expect(login.data.verification_required).toEqual(true)

        const loginToken = jwt.decode(login.data.token) as Record<
          string,
          unknown
        >
        expect(loginToken.mfa_challenge_id).toBeUndefined()
      })
      it("refuses to complete an MFA challenge while verification is pending", async () => {
        const container = getContainer()
        const email = "mfa-unverified-challenge@medusa.js"
        const password = "secret_password"
        const { secret } = await createUserWithMfa(
          api,
          container,
          email,
          password
        )

        const login = await api.post("/auth/user/emailpass", {
          email,
          password,
        })
        const loginToken = jwt.decode(login.data.token) as Record<
          string,
          unknown
        >

        const authModule: IAuthModuleService = container.resolve(Modules.AUTH)
        const challenge = await authModule.createAuthMfaChallenge({
          auth_identity_id: loginToken.auth_identity_id as string,
          auth_provider: "emailpass",
        })

        const { iat, exp, ...claims } = loginToken
        const challengeToken = jwt.sign(
          { ...claims, mfa_challenge_id: challenge.id },
          "test",
          { expiresIn: "1d" }
        )

        const attempt = await api
          .post(
            `/auth/mfa/challenges/${challenge.id}/verify`,
            { method: "totp", code: generateTotpCode({ secret }) },
            { headers: { authorization: `Bearer ${challengeToken}` } }
          )
          .catch((e) => e.response)

        expect(attempt.status).toEqual(401)
        expect(attempt.data.token).toBeUndefined()
      })
}
