import { afterEach, beforeEach, expect, spyOn, test } from "bun:test"
import * as Sentry from "@sentry/cloudflare"

import { FAILURES_TO_BE_DOWN, forgetOutage, readOutage, recordFailure, recordSuccess } from "../../src/requests/rail-outage"
import { bindDataCentre } from "../../src/runtime"

const sent = spyOn(Sentry, "captureMessage").mockImplementation(() => "")

beforeEach(() => {
  sent.mockClear()
  forgetOutage()
})
afterEach(forgetOutage)

const outage = async () => {
  for (let i = 0; i < FAILURES_TO_BE_DOWN + 2; i++) await recordFailure("Upstream answered 403")
  await recordSuccess((await readOutage())!)
}

test("an outage reaches Sentry's alert when it starts and when it ends, as one issue", async () => {
  bindDataCentre("TLV")
  await outage()
  const [start, end] = sent.mock.calls as unknown as [string, any][]
  expect(sent).toHaveBeenCalledTimes(2)
  expect(start[0]).toContain("Upstream answered 403")
  expect([start[1].level, end[1].level]).toEqual(["warning", "info"])
  expect(end[1].fingerprint).toEqual(start[1].fingerprint)
  // The text the alert in Sentry is set to.
  expect(start[1].tags.log).toBe("Israel Railways API failed a timetable search, answered it from GTFS")
})

test("a failure or two, or refusals abroad, aren't reported", async () => {
  bindDataCentre("TLV")
  await recordFailure("The Israel Railways API request timed out")
  await recordSuccess((await readOutage())!)
  bindDataCentre("FRA")
  await outage()
  expect(sent).not.toHaveBeenCalled()
})
