import dayjs from "dayjs"

import { CONNECTION_LIMITS, onTheSameFace } from "./gtfs-route-api"
import { RailRequestTiming, RailTimetableSearch, hourMinutes, searchTimetableOnRailApi, withStartFromIndex } from "./rail-api"
import { logNames, logger } from "../logs"
import { RailApiGetRoutesResult, RailApiRouteItem, Train } from "../types/rail-response"

// The rail API has no `viaStation`, so change-station searches join two searches at that station.

const epochMs = (time: string) => new Date(time).getTime()

const byArrivalThenTrains = (a: RailApiRouteItem, b: RailApiRouteItem) =>
  epochMs(a.arrivalTime) - epochMs(b.arrivalTime) || a.trains.length - b.trains.length

// A train running straight through the station stays one leg.
const throughTrain = (off: Train, on: Train): Train => ({
  ...on,
  orignStation: off.orignStation,
  originPlatform: off.originPlatform,
  originPlatformChanged: off.originPlatformChanged,
  departureTime: off.departureTime,
  freeSeats: Math.min(off.freeSeats, on.freeSeats),
  trainPosition: off.trainPosition,
  stopStations: [
    ...off.stopStations,
    {
      stationId: on.orignStation,
      arrivalTime: off.arrivalTime,
      departureTime: on.departureTime,
      platform: on.originPlatform,
      platformChanged: on.originPlatformChanged,
      crowded: on.crowded,
    },
    ...on.stopStations,
  ],
})

export const stitchViaTravels = (toVia: RailApiRouteItem[], onward: RailApiRouteItem[]): RailApiRouteItem[] =>
  toVia
    .flatMap((first) => {
      const alighting = first.trains[first.trains.length - 1]
      const [next] = onward
        .filter(({ departureTime, trains: [boarding] }) => {
          const wait = epochMs(departureTime) - epochMs(first.arrivalTime)
          const stayingAboard = boarding.trainNumber === alighting.trainNumber
          const sameFace = onTheSameFace(boarding.orignStation, alighting.destPlatform, boarding.originPlatform)
          const minWait = stayingAboard ? 0 : CONNECTION_LIMITS.minAt(boarding.orignStation, sameFace)
          return wait >= minWait && wait <= CONNECTION_LIMITS.maxMs
        })
        .sort(byArrivalThenTrains)
      if (!next) return []

      const [boarding, ...onwardTrains] = next.trains
      const trains =
        boarding.trainNumber === alighting.trainNumber
          ? [...first.trains.slice(0, -1), throughTrain(alighting, boarding), ...onwardTrains]
          : [...first.trains, ...next.trains]

      return [
        {
          ...first,
          arrivalTime: next.arrivalTime,
          freeSeats: Math.min(first.freeSeats, next.freeSeats),
          travelMessages: [...(first.travelMessages ?? []), ...(next.travelMessages ?? [])],
          trains,
        },
      ]
    })
    .sort((a, b) => epochMs(a.departureTime) - epochMs(b.departureTime) || a.trains.length - b.trains.length)

// Once the two legs are in, how much longer the next day's timetable may take: it was started with them, and a
// connection after midnight is rarely the one wanted, so a slow answer is not worth keeping the search waiting.
const NEXT_DAY_GRACE_MS = 3_000

// Every change-station search looks for a train leaving around its hour (the picker, a route's refresh, a ride's
// lookup), and no train ride here takes five hours, so only one leaving this late can reach the change station in
// time for a connection after midnight (CONNECTION_LIMITS.maxMs, 70 minutes). Earlier searches skip the next day's
// timetable: before, every daytime search made the third request for nothing, a live ride's every minute.
const NEXT_DAY_FROM_MINUTES = 18 * 60

type ViaOptions = {
  /** Look in the next day's timetable for connections after midnight, when the search is late enough to need it. */
  pastMidnight?: boolean
  /** The deadlines of each rail API request. */
  timing?: RailRequestTiming
  /** Gives the search up early, for a caller that no longer needs the answer. */
  signal?: AbortSignal
  /** Answer each leg from our own cache when it is fresh enough (requests/rail-cache.ts). */
  cached?: boolean
}

/** Aborts with `signal` too: a controller of the caller's own that the caller's signal also stops. */
const linkedController = (signal?: AbortSignal) => {
  const controller = new AbortController()
  if (signal?.aborted) controller.abort(signal.reason)
  signal?.addEventListener("abort", () => controller.abort(signal.reason), { once: true })
  return controller
}

/** The next day's travels from the change station, or none if they fail or are late: they are never worth failing the search over. */
const nextDayLegs = (
  search: RailTimetableSearch,
  viaStation: number,
  { timing, signal, cached }: Pick<ViaOptions, "timing" | "signal" | "cached">,
) => {
  const nextDay = dayjs(search.date).add(1, "day")
  const controller = linkedController(signal)
  // The hour doesn't narrow the answer (the whole day is listed), and noon is the hour it is most likely cached at.
  const travels = searchTimetableOnRailApi(
    { ...search, fromStation: viaStation, date: nextDay.format("YYYY-MM-DD"), hour: "12:00" },
    { timing, signal: controller.signal, cached },
  ).then(
    (result) => result.result?.travels ?? [],
    (error) => {
      if (!controller.signal.aborted) logger.warn(logNames.railApi.viaNextDayFailed, { error, search, viaStation })
      return []
    },
  )

  return {
    startsAt: nextDay.valueOf(),
    // Not waited for after all: stop the request rather than let it run to its deadline (a pending request keeps a
    // ride's Durable Object awake).
    cancel: () => controller.abort(),
    // Called once the legs are in.
    travels: async (): Promise<RailApiRouteItem[]> => {
      let timer: ReturnType<typeof setTimeout> | undefined
      const late = new Promise<RailApiRouteItem[]>((resolve) => {
        timer = setTimeout(() => {
          logger.warn(logNames.railApi.viaNextDayFailed, { error: "out of time", search, viaStation })
          controller.abort()
          resolve([])
        }, NEXT_DAY_GRACE_MS)
      })
      try {
        return await Promise.race([travels, late])
      } finally {
        clearTimeout(timer)
      }
    },
  }
}

export const searchViaOnRailApi = async (
  search: RailTimetableSearch,
  viaStation: number,
  { pastMidnight = true, timing, signal, cached }: ViaOptions = {},
): Promise<RailApiGetRoutesResult> => {
  if (viaStation === search.fromStation || viaStation === search.toStation) {
    return searchTimetableOnRailApi(search, { timing, signal, cached })
  }

  // A late arrival can connect after midnight, which only the next day's timetable lists. That lookup starts with the
  // legs instead of after them, where a change-station search took two rail API deadlines. An hour that isn't `HH:mm`
  // counts as late, to keep the connections rather than guess.
  const late = (hourMinutes(search.hour) ?? Infinity) >= NEXT_DAY_FROM_MINUTES
  const nextDay = pastMidnight && late ? nextDayLegs(search, viaStation, { timing, signal, cached }) : undefined

  const [toVia, onward] = await Promise.all([
    searchTimetableOnRailApi({ ...search, toStation: viaStation }, { timing, signal, cached }),
    searchTimetableOnRailApi({ ...search, fromStation: viaStation }, { timing, signal, cached }),
  ]).catch((error) => {
    nextDay?.cancel()
    throw error
  })
  const firstLegs = toVia.result?.travels
  let onwardLegs = onward.result?.travels
  // Not the same as a leg without trains: joined, it would read as no way through the change station.
  if (!Array.isArray(firstLegs) || !Array.isArray(onwardLegs)) {
    nextDay?.cancel()
    throw new Error("Israel Railways API answered without travels")
  }

  const lastArrival = Math.max(...firstLegs.map((travel) => epochMs(travel.arrivalTime)))
  if (nextDay && lastArrival + CONNECTION_LIMITS.maxMs >= nextDay.startsAt) {
    onwardLegs = [...onwardLegs, ...(await nextDay.travels())]
  } else {
    nextDay?.cancel()
  }

  return withStartFromIndex({ ...toVia, result: { ...toVia.result, travels: stitchViaTravels(firstLegs, onwardLegs) } }, search)
}
