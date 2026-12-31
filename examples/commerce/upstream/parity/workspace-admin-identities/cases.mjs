// Admin cloud identity bodies pinned byte-for-byte from Medusa v2.25.6
// integration-tests/http/__tests__/cloud/admin/cloud-auth-users.spec.ts at the commit recorded in
// ../../sources.json, concatenated in the pinned line ranges of ranges.json and reproduced from the
// pinned text by ../check.mjs.
//
// These are all three declarations in the spec: create a new user (42-118), link an existing user to
// a second auth identity (120-185) and refuse a non-cloud provider (187-228). Each one signs a JSON
// web token with a fixture jwtSecret, POSTs it to /cloud/auth/users and then consumes the returned
// refresh token, so they need the Medusa Cloud module, an issuer the reference server accepts and
// POST /auth/token/refresh. The native server mounts no /cloud or /auth routes, which is why this
// suite is a candidate that ../run.test.mjs only calls with an issuer configured.
//
// What the native surface must keep from these bodies, once an issuer exists: the created actor is
// reported as {id, email, first_name, last_name} only, a repeat email returns the existing user
// rather than a second actor, and neither the jwtSecret nor the issued token is ever echoed back.
// Nothing here persists key material in a table or a projection.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
      it("should create a new user when user doesn't exist", async () => {
        // Create an auth identity (simulating cloud auth callback)
        const authIdentity = await authModule.createAuthIdentities({
          provider_identities: [
            {
              provider: "cloud",
              entity_id: "cloud-user-123",
              user_metadata: {
                email: "john@doe.com",
                given_name: "John",
                family_name: "Doe",
              },
            },
          ],
        })

        // Generate a token for this auth identity (without actor_id since user doesn't exist yet)
        const token = jwt.sign(
          {
            actor_id: "",
            actor_type: "user",
            auth_identity_id: authIdentity.id,
            auth_provider: "cloud",
            user_metadata: {
              email: "john@doe.com",
              given_name: "John",
              family_name: "Doe",
            },
          },
          jwtSecret,
          { expiresIn: "1d" }
        )

        // Call the endpoint to create the user
        const createUserResponse = await api.post(
          "/cloud/auth/users",
          {},
          { headers: { authorization: `Bearer ${token}` } }
        )
        expect(createUserResponse.status).toEqual(200)
        expect(createUserResponse.data.user).toMatchObject({
          id: expect.any(String),
          email: "john@doe.com",
          first_name: "John",
          last_name: "Doe",
        })
        const createdUserId = createUserResponse.data.user.id
        expect(createdUserId).not.toEqual(existingUser.id)

        // Refresh the token to get updated actor_id which should be the user's id
        const refreshResponse = await api.post(
          "/auth/token/refresh",
          {},
          { headers: { authorization: `Bearer ${token}` } }
        )
        expect(refreshResponse.status).toEqual(200)
        const refreshedToken = refreshResponse.data.token
        expect(jwt.decode(refreshResponse.data.token)).toMatchObject({
          actor_type: "user",
          auth_identity_id: authIdentity.id,
          actor_id: createdUserId,
        })

        // Verify the user was created
        const meResponse = await api.get("/admin/users/me", {
          headers: {
            authorization: `Bearer ${refreshedToken}`,
          },
        })
        expect(meResponse.status).toEqual(200)
        expect(meResponse.data.user).toMatchObject({
          id: createdUserId,
          email: "john@doe.com",
          first_name: "John",
          last_name: "Doe",
        })
      })
      it("should link existing user to auth identity when user with same email already exists", async () => {
        // Create an auth identity (simulating cloud auth callback)
        const authIdentity = await authModule.createAuthIdentities({
          provider_identities: [
            {
              provider: "cloud",
              entity_id: "cloud-user-123",
              user_metadata: {
                email: existingUser.email,
                given_name: "John",
                family_name: "Doe",
              },
            },
          ],
        })

        // Generate a token for this auth identity (without actor_id since user doesn't exist yet)
        const token = jwt.sign(
          {
            actor_id: "",
            actor_type: "user",
            auth_identity_id: authIdentity.id,
            auth_provider: "cloud",
            user_metadata: {
              email: existingUser.email,
              given_name: "John",
              family_name: "Doe",
            },
          },
          jwtSecret,
          { expiresIn: "1d" }
        )

        // Call the endpoint to create the user
        const createUserResponse = await api.post(
          "/cloud/auth/users",
          {},
          { headers: { authorization: `Bearer ${token}` } }
        )
        expect(createUserResponse.status).toEqual(200)
        expect(createUserResponse.data.user).toMatchObject({
          id: existingUser.id,
          email: existingUser.email,
        })

        // Refresh the token to get updated actor_id, which should be the user id
        const refreshResponse = await api.post(
          "/auth/token/refresh",
          {},
          { headers: { authorization: `Bearer ${token}` } }
        )
        expect(refreshResponse.status).toEqual(200)
        expect(jwt.decode(refreshResponse.data.token)).toMatchObject({
          actor_type: "user",
          auth_identity_id: authIdentity.id,
          actor_id: existingUser.id,
        })

        // Verify the previous auth identity is still linked to the user
        const updatedAuthIdentity = await authModule.retrieveAuthIdentity(
          existingAuthIdentity.id
        )
        expect(updatedAuthIdentity.app_metadata?.user_id).toEqual(
          existingUser.id
        )
      })
      it("should not allow non-cloud identities to create a user", async () => {
        // Create an auth identity
        const authIdentity = await authModule.createAuthIdentities({
          provider_identities: [
            {
              provider: "github",
              entity_id: "github-user-123",
              user_metadata: {
                email: "john@doe.com",
                given_name: "John",
                family_name: "Doe",
              },
            },
          ],
        })

        // Generate a token for this auth identity (without actor_id since user doesn't exist yet)
        const token = jwt.sign(
          {
            actor_id: "",
            actor_type: "user",
            auth_identity_id: authIdentity.id,
            user_metadata: {
              email: "john@doe.com",
              given_name: "John",
              family_name: "Doe",
            },
          },
          jwtSecret,
          { expiresIn: "1d" }
        )

        // Call the endpoint to create the user
        const createUserResponse = await api
          .post(
            "/cloud/auth/users",
            {},
            { headers: { authorization: `Bearer ${token}` } }
          )
          .catch((error) => error.response)
        expect(createUserResponse.status).toEqual(401)
      })
}
