import { afterEach, describe, expect, it } from "bun:test"
import { config, decodeSecret } from "../../src/config"

const PEM = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEG\n-----END PRIVATE KEY-----"
const b64 = (text: string) => Buffer.from(text, "utf8").toString("base64")

afterEach(() => {
  delete process.env.APPLE_KEY_CONTENT
  delete process.env.FIREBASE_ADMIN_AUTH
  delete process.env.RIDES_ENABLED
  delete process.env.PREVIEW_RIDES
})

describe("ridesEnabled", () => {
  it("is on unless RIDES_ENABLED is false", () => {
    expect(config.ridesEnabled).toBe(true)
    process.env.RIDES_ENABLED = "true"
    expect(config.ridesEnabled).toBe(true)
    process.env.RIDES_ENABLED = "false"
    expect(config.ridesEnabled).toBe(false)
  })

  it("is on for a Preview given PREVIEW_RIDES, whatever wrangler.jsonc gives every Preview", () => {
    process.env.RIDES_ENABLED = "false"
    process.env.PREVIEW_RIDES = "true"
    expect(config.ridesEnabled).toBe(true)
    process.env.PREVIEW_RIDES = "test"
    expect(config.ridesEnabled).toBe(true)
    // Only the words themselves switch it on
    process.env.PREVIEW_RIDES = "1"
    expect(config.ridesEnabled).toBe(false)
  })
})

describe("ridesByTheClock", () => {
  const environment = process.env.NODE_ENV
  afterEach(() => {
    process.env.NODE_ENV = environment
  })

  it("is production's way, and a test ride's fifteen seconds anywhere else", () => {
    process.env.NODE_ENV = "production"
    expect(config.ridesByTheClock).toBe(true)
    process.env.NODE_ENV = "preview"
    expect(config.ridesByTheClock).toBe(false)
  })

  it("is a Preview's way too once it is given real rides, not test rides", () => {
    process.env.NODE_ENV = "preview"
    process.env.PREVIEW_RIDES = "true"
    expect(config.ridesByTheClock).toBe(true)
    process.env.PREVIEW_RIDES = "test"
    expect(config.ridesByTheClock).toBe(false)
  })
})

describe("decodeSecret", () => {
  it("returns a plain value untouched", () => {
    expect(decodeSecret(PEM, "-----BEGIN")).toBe(PEM)
    expect(decodeSecret('{"a":1}', "{")).toBe('{"a":1}')
  })

  it("decodes a base64 value that decodes to the expected text", () => {
    expect(decodeSecret(b64(PEM), "-----BEGIN")).toBe(PEM)
    expect(decodeSecret(b64(PEM) + "\n", "-----BEGIN")).toBe(PEM)
    expect(decodeSecret(b64('{"project_id":"x"}'), "{")).toBe('{"project_id":"x"}')
  })

  it("leaves a value alone when it is not base64 of the expected text", () => {
    expect(decodeSecret("not base64!", "{")).toBe("not base64!")
    expect(decodeSecret(b64("hello"), "{")).toBe(b64("hello"))
    expect(decodeSecret(undefined, "{")).toBe("")
  })
})

describe("key settings", () => {
  it("reads the APNs key as PEM, \\n-escaped PEM or base64", () => {
    process.env.APPLE_KEY_CONTENT = PEM
    expect(config.appleKeyContent).toBe(PEM)
    process.env.APPLE_KEY_CONTENT = PEM.replace(/\n/g, "\\n")
    expect(config.appleKeyContent).toBe(PEM)
    process.env.APPLE_KEY_CONTENT = b64(PEM)
    expect(config.appleKeyContent).toBe(PEM)
  })

  it("reads the Firebase service account as JSON or base64 JSON", () => {
    const json = JSON.stringify({ project_id: "better-rail", client_email: "x@y", private_key: PEM })
    process.env.FIREBASE_ADMIN_AUTH = json
    expect(config.firebaseAdminAuth.private_key).toBe(PEM)
    process.env.FIREBASE_ADMIN_AUTH = b64(json)
    expect(config.firebaseAdminAuth.project_id).toBe("better-rail")
    expect(config.firebaseAdminAuth.private_key).toBe(PEM)
    process.env.FIREBASE_ADMIN_AUTH = "garbage"
    expect(config.firebaseAdminAuth).toEqual({})
  })
})
