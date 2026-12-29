const { defineConfig } = require("@medusajs/framework/utils")
module.exports = defineConfig({
  modules: {
    ...(process.env.MARKET_PENDING_PROVIDER ? {
      payment: {
        resolve: "@medusajs/payment",
        options: { providers: [{ resolve: require("./index").default, id: "pending-auth" }] }
      }
    } : {}),
    ...(process.env.MARKET_SHIPPING_SUITE === "1" ? {
      fulfillment: {
        resolve: "@medusajs/fulfillment",
        options: { providers: [
          { resolve: "@medusajs/fulfillment-manual", id: "test-provider" },
          { resolve: require("./fixture-fulfillment-calculated").default, id: "test-provider-calculated" },
        ] }
      }
    } : {}),
  },
  admin: { disable: true },
  projectConfig: {
    databaseUrl: process.env.DATABASE_URL,
    databaseDriverOptions: { connection: { ssl: false } },
    http: {
      storeCors: "http://127.0.0.1:18527",
      adminCors: "http://127.0.0.1:18529",
      authCors: "http://127.0.0.1:18529",
      jwtSecret: process.env.JWT_SECRET,
      cookieSecret: process.env.COOKIE_SECRET,
    },
  },
})
