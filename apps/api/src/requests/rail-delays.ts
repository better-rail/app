import { metrics } from "@sentry/cloudflare"
import type { RailApiGetRoutesResult, Train } from "../types/rail-response"
import { israelEpoch } from "../utils/israel-time"

/**
 * The rail API used to give each train's live delay as `trainPosition.calcDiffMinutes`. Since December 2026 it sends
 * `trainPosition: null` and instead lists delays by station in `etaDiffTimes`. Every app version, and the ride
 * tracker, still read `calcDiffMinutes`, so the server fills it in from `etaDiffTimes`.
 *
 * `etaDiffTimes` covers only some stations of the train's run, roughly from where the train is now onward, and often
 * skips the rider's boarding station. The delay there is taken from:
 * - the boarding station's own entry, when it has one;
 * - otherwise the closest station before it on the run, which is the train's latest delay on its way there;
 * - otherwise the closest station after it, once the train has already left.
 */

/** The delay in whole minutes at `train`'s boarding station, by its `etaDiffTimes`, or undefined when none is on its run. */
export const delayAtOrigin = ({ etaDiffTimes, routeStations, orignStation }: Train): number | undefined => {
  if (!Array.isArray(etaDiffTimes) || etaDiffTimes.length === 0) return undefined
  const run = (routeStations ?? []).map((station) => station.stationId)
  const at = run.indexOf(orignStation)
  // The boarding station, then back along the run, then onward (the whole run when it isn't on it).
  for (const id of [orignStation, ...run.slice(0, Math.max(at, 0)).reverse(), ...run.slice(at + 1)]) {
    const delay = etaDiffTimes.find((entry) => entry?.stationId === id)?.difMin
    // Rounded: the apps decode it as an integer (the iOS widget's `calcDiffMinutes: Int?`).
    if (typeof delay === "number" && Number.isFinite(delay)) return Math.round(delay)
  }
  return undefined
}

/** `train` with `trainPosition.calcDiffMinutes` from its `etaDiffTimes`, unless the rail API gave it one. */
const withDelay = (train: Train): Train => {
  if (typeof train.trainPosition?.calcDiffMinutes === "number") return train
  const delay = delayAtOrigin(train)
  if (delay === undefined) return train
  return { ...train, trainPosition: { ...train.trainPosition, calcDiffMinutes: delay } }
}

/** `result` with each train's delay where the rail API lists it only in `etaDiffTimes`. */
export const withTrainDelays = <T extends RailApiGetRoutesResult | undefined>(result: T): T => {
  const travels = result?.result?.travels
  if (!result || !Array.isArray(travels)) return result
  return {
    ...result,
    result: {
      ...result.result,
      travels: travels.map((travel) =>
        Array.isArray(travel?.trains) ? { ...travel, trains: travel.trains.map(withDelay) } : travel,
      ),
    },
  }
}

/** A run this fresh may list no delays yet, as the first trains after Shabbat seemed to on 2026-12-12. */
const FRESH_RUN_MS = 10 * 60_000
/** Fewer trains than this on the way says too little, e.g. as service resumes with a handful of requests. */
const MIN_TRAINS_ON_THE_WAY = 2

/** When `train`'s run left its first station, from `routeStations`' bare "HH:mm" (the boarding day or the one before). */
const runStart = ({ routeStations, departureTime }: Train): number | undefined => {
  const time = routeStations?.[0]?.arrivalTime
  if (!/^\d{2}:\d{2}$/.test(time ?? "")) return undefined
  const departure = israelEpoch(departureTime)
  const start = israelEpoch(`${departureTime.slice(0, 10)}T${time}:00`)
  return start > departure ? start - 24 * 60 * 60_000 : start
}

/**
 * The share of `result`'s trains on the way at `now` (between the rider's boarding and alighting) that have no delay,
 * or undefined when fewer than `MIN_TRAINS_ON_THE_WAY` are. Runs that started under `FRESH_RUN_MS` ago are left out.
 * Near 0 on a normal day; near 1 when the rail API stops sending delays.
 */
export const liveDelayMissingShare = (result: RailApiGetRoutesResult | undefined, now = Date.now()): number | undefined => {
  const trains = (result?.result?.travels ?? []).flatMap((travel) => travel?.trains ?? [])
  // Once per run: itineraries with a transfer often share their first train.
  const runs = [...new Map(trains.map((train) => [`${train.trainNumber} ${train.departureTime}`, train])).values()]
  const onTheWay = runs.filter(
    (train) =>
      israelEpoch(train.departureTime) <= now &&
      now <= israelEpoch(train.arrivalTime) &&
      (runStart(train) ?? 0) <= now - FRESH_RUN_MS,
  )
  if (onTheWay.length < MIN_TRAINS_ON_THE_WAY) return undefined
  return onTheWay.filter((train) => typeof train.trainPosition?.calcDiffMinutes !== "number").length / onTheWay.length
}

/**
 * Sends `liveDelayMissingShare` to Sentry as `rail.live_delay_missing_share`, which a Sentry monitor alerts on when it
 * nears 1. Missing, not present: Sentry reads an hour with no samples (Shabbat, holidays) as 0, which mustn't alert.
 */
export const reportLiveDelayMissingShare = (result: RailApiGetRoutesResult | undefined) => {
  const share = liveDelayMissingShare(result)
  if (share !== undefined) metrics.distribution("rail.live_delay_missing_share", share, { unit: "ratio" })
}
