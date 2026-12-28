import { expect, spyOn, test } from "bun:test"
import * as Sentry from "@sentry/cloudflare"

import { FAILURES_TO_BE_DOWN, readOutage, recordFailure, recordSuccess } from "../../src/requests/rail-outage"
import { bindDataCentre } from "../../src/runtime"

test("an outage reaches Sentry's alert when it starts and when it ends, as one issue", async () => {
  const sent = spyOn(Sentry, "captureMessage").mockImplementation(() => "")
  bindDataCentre("TLV")
  for (let i = 0; i < FAILURES_TO_BE_DOWN + 2; i++) await recordFailure("Upstream answered 403", async () => false)
  await recordSuccess((await readOutage())!)

  const [start, end] = sent.mock.calls as unknown as [string, any][]
  expect(sent).toHaveBeenCalledTimes(2)
  sent.mockRestore()
  expect(end[1].fingerprint).toEqual(start[1].fingerprint)
  // The text Sentry's alert is set to.
  expect(start[1].tags.log).toBe("Israel Railways API failed a timetable search, answered it from GTFS")
})

test("a search that succeeds during the check keeps the API up", async () => {
  for (let i = 1; i < FAILURES_TO_BE_DOWN; i++) await recordFailure("Timed out", async () => false)
  await recordFailure("Timed out", async () => {
    await recordSuccess((await readOutage())!)
    return false
  })
  expect(await readOutage()).toBeUndefined()
})
