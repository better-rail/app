/**
 * rail-cache.test.ts — the timetable cache against workerd's own Cache API, which the unit tests only stand in for:
 * that a stored answer comes back with when it was fetched, and is used or skipped by how soon its trains leave.
 */
import { describe, expect, it, vi } from "vitest"

import { cachedTimetable } from "../../src/requests/rail-cache"
import { israelEpoch } from "../../src/utils/israel-time"

const search = {
  fromStation: 4900,
  toStation: 2800,
  date: "2099-03-10",
  hour: "18:00",
  scheduleType: "ByDeparture" as const,
  languageId: "Hebrew",
}
const answer = { result: { travels: [{ departureTime: "2099-03-10T18:10:00", arrivalTime: "2099-03-10T19:00:00", trains: [] }] } }
const at = (time: string) => israelEpoch(`2099-03-10T${time}:00`)

describe("the timetable cache on workerd", () => {
  it("serves a stored answer while it is fresh enough for the search", async () => {
    const ask = vi.fn(async () => ({ status: 200, body: answer }))
    await cachedTimetable(search, "12:00", ask, { now: at("15:30") })
    expect(await cachedTimetable(search, "12:00", ask, { now: at("17:00") })).toEqual({ status: 200, body: answer })
    expect(ask).toHaveBeenCalledTimes(1)

    // Later the same answer's train leaves within 45 minutes, so it is too old.
    await cachedTimetable(search, "12:00", ask, { now: at("17:30") })
    expect(ask).toHaveBeenCalledTimes(2)
  })
})
