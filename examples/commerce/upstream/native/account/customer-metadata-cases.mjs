import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,customer3}) {
      it("should correctly update customer metadata", async () => {
        let response = await api.post(
          `/admin/customers/${customer3.id}`,
          {
            first_name: "newf",
            last_name: "newl",
            email: "new@email.com",
            metadata: { foo: "bar", bar: "bar", baz: "baz" },
          },
          adminHeaders
        )

        expect(response.data.customer).toEqual(
          expect.objectContaining({
            first_name: "newf",
            last_name: "newl",
            email: "new@email.com",
            metadata: { foo: "bar", bar: "bar", baz: "baz" },
          })
        )

        response = await api
          .post(
            `/admin/customers/${customer3.id}`,
            {
              metadata: { foo: "", bar: "bar2", baz2: "baz2" },
            },
            adminHeaders
          )
          .catch((err) => {
            console.log(err)
          })

        expect(response.status).toEqual(200)
        expect(response.data.customer).toEqual(
          expect.objectContaining({
            first_name: "newf",
            last_name: "newl",
            email: "new@email.com",
            metadata: { bar: "bar2", baz: "baz", baz2: "baz2" },
          })
        )
      })
      it("should correctly update customer", async () => {
        const response = await api
          .post(
            `/admin/customers/${customer3.id}`,
            {
              first_name: "newf",
              last_name: "newl",
              email: "new@email.com",
              metadata: { foo: "bar", bar: "bar", baz: "baz" },
            },
            adminHeaders
          )
          .catch((err) => {
            console.log(err)
          })

        expect(response.status).toEqual(200)
        expect(response.data.customer).toEqual(
          expect.objectContaining({
            first_name: "newf",
            last_name: "newl",
            email: "new@email.com",
            metadata: { foo: "bar", bar: "bar", baz: "baz" },
          })
        )
      })
}
