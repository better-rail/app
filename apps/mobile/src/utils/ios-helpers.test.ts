import { afterEach, describe, expect, it } from "bun:test"
import { Platform } from "react-native"
import { activityAuthorizationInfo } from "./ios-helpers"

describe("activityAuthorizationInfo", () => {
  const originalOS = Platform.OS

  afterEach(() => {
    Platform.OS = originalOS
  })

  it("resolves undefined on Android, where the iOS native module doesn't exist", async () => {
    Platform.OS = "android"
    await expect(activityAuthorizationInfo()).resolves.toBeUndefined()
  })
})
