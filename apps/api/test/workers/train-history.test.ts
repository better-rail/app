/** train-history.test.ts — GET /train-history over the stops recorded in a local D1. */
import { SELF, env } from "cloudflare:test"
import { beforeEach, describe, expect, it } from "vitest"

import { applySchema } from "../../src/db"
import { bindRuntime } from "../../src/runtime"
import { getTrainHistory } from "../../src/status/train-history"

const NOW = Date.parse("2026-12-29T12:00:00Z")

type Stop = { railId: number; arrival: string; departure?: string; delay?: number | null; outcome?: string | null }

const record = async (serviceDate: string, trainNumber: number, stops: Stop[], extra = 0) => {
  for (const [index, { railId, arrival, departure = arrival, delay = 0, outcome = "called" }] of stops.entries()) {
    await env.DB.prepare(
      `INSERT INTO train_stop_history (service_date, train_number, extra, rail_id, stop_index, arrival_time, departure_time, delay_min, outcome)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
      .bind(serviceDate, trainNumber, extra, railId, index, `${arrival}:00`, `${departure}:00`, delay, outcome)
      .run()
  }
}

/** Each test asks about its own stations: answers are shared for a few minutes. */
const ask = async (from: number, to: number, departure: string, arrival: string) =>
  (await getTrainHistory({ from, to, departure, arrival }, NOW)).days.slice(-2).map((d) => [d.date, d.delayMinutes, d.cancelled])

describe("a train's history", () => {
  beforeEach(async () => {
    bindRuntime(env)
    await applySchema(env.DB)
    await env.DB.prepare(`DELETE FROM train_stop_history`).run()
  })

  it("goes by the time riders are told: when it leaves Savidor, when it pulls in elsewhere", async () => {
    await record("2026-12-28", 402, [
      { railId: 3700, arrival: "2026-12-28T07:47", departure: "2026-12-28T07:49" },
      { railId: 2300, arrival: "2026-12-28T08:40", departure: "2026-12-28T08:42" },
      { railId: 2100, arrival: "2026-12-28T08:51", delay: 5 },
    ])
    // The same departure under another number
    await record("2026-12-29", 178, [
      { railId: 3700, arrival: "2026-12-29T07:47", departure: "2026-12-29T07:49" },
      { railId: 2300, arrival: "2026-12-29T08:40", departure: "2026-12-29T08:42" },
      { railId: 2100, arrival: "2026-12-29T08:51", delay: 18 },
    ])
    const both = [
      ["2026-12-28", 5, false],
      ["2026-12-29", 18, false],
    ]
    expect(await ask(3700, 2100, "2026-12-29T07:49", "2026-12-29T08:51")).toEqual(both)
    expect(await ask(2300, 2100, "2026-12-29T08:40", "2026-12-29T08:51")).toEqual(both)
    expect(await ask(2100, 3700, "2026-12-29T08:51", "2026-12-29T07:49")).toEqual([])
  })

  it("measures a train cancelled and run at other times against the times it had", async () => {
    const stops = (day: string, outcome: string): Stop[] => [
      { railId: 4600, arrival: `${day}T09:00`, outcome, delay: null },
      { railId: 5000, arrival: `${day}T09:30`, outcome, delay: null },
    ]
    await record("2026-12-28", 10, stops("2026-12-28", "cancelled"))
    await record("2026-12-29", 10, stops("2026-12-29", "cancelled"))
    await record(
      "2026-12-29",
      10,
      [
        { railId: 4600, arrival: "2026-12-29T09:10" },
        { railId: 5000, arrival: "2026-12-29T09:42", delay: 3 },
      ],
      1,
    )
    expect(await ask(4600, 5000, "2026-12-29T09:00:00", "2026-12-29T09:30:00")).toEqual([
      ["2026-12-28", null, true],
      ["2026-12-29", 15, false],
    ])
  })

  it("finds a train that crosses midnight, on the date it calls", async () => {
    // Saturday night's train, at 00:20 on Sunday
    await record("2026-12-26", 90, [
      { railId: 4900, arrival: "2026-12-27T00:20" },
      { railId: 5010, arrival: "2026-12-27T00:50", delay: 2 },
    ])
    expect(await ask(4900, 5010, "2026-12-29T00:20", "2026-12-29T00:50")).toEqual([
      ["2026-12-24", null, false],
      ["2026-12-27", 2, false],
    ])
  })

  it("answers over HTTP, and refuses what is no train", async () => {
    const url = "https://api.test/api/v1/train-history"
    const none = await SELF.fetch(`${url}?from=300&to=400&departure=2026-12-29T07:49&arrival=2026-12-29T08:51:00`)
    expect(none.status).toBe(200)
    expect(await none.json()).toEqual({ schemaVersion: 1, arrivalTime: null, days: [] })
    for (const bad of ["", "?from=300&to=400", "?from=x&to=400&departure=2026-12-29T07:49&arrival=2026-12-29T08:51"]) {
      expect((await SELF.fetch(url + bad)).status).toBe(400)
    }
  })
})
