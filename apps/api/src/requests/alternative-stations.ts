import dayjs from "dayjs"

import { logNames, logger } from "../logs"
import { RailApiGetRoutesResult, RailApiRouteItem, Train } from "../types/rail-response"

/**
 * Some stations close for the night while another station in the same city stays open: the night line
 * (Nahariya – Haifa – Tel Aviv Savidor – Ben Gurion Airport – Modi'in Center) stops at only one or two stations per
 * city. A search from or to a closed station finds no trains until the morning, so the search also lists the open
 * station's trains for those hours, which the apps show apart from the asked station's own.
 */
export const ALTERNATIVE_STATIONS: Readonly<Record<number, number>> = {
  4600: 3700, // Tel Aviv - HaShalom → Tel Aviv - Savidor Center
  3600: 3700, // Tel Aviv - University → Tel Aviv - Savidor Center
  4900: 3700, // Tel Aviv - HaHagana → Tel Aviv - Savidor Center
  2200: 2100, // Haifa - Bat Galim → Haifa Center - HaShmona
  1220: 2100, // HaMifrats Central Station → Haifa Center - HaShmona
  1300: 2100, // Hutzot HaMifratz → Haifa Center - HaShmona
  3310: 3300, // Netanya - Sapir → Netanya
  3900: 3100, // Hadera - East → Hadera - West
  300: 400, // Pa'ate Modi'in → Modi'in - Center
}

/** Only a gap in the asked station's trains at least this long is filled. Daytime headways are well under it. */
export const MIN_GAP_MS = 90 * 60_000

/**
 * An alternative train is left out when the asked station has a train this soon after it: the rider is better off
 * waiting at their own station (Savidor's first train on a Saturday night, 25 minutes before HaShalom's). One soon
 * before it stays: after the asked station's last train, the open station's later one is still a way to go.
 * Also how much later an asked travel may arrive on an alternative's own train before the alternative is worth
 * listing next to it (`gapFillingTravels`).
 */
export const OWN_TRAIN_SOON_MS = 30 * 60_000

/** Waits this much longer for the alternative search once the asked one is in: it's never worth slowing a search for. */
export const ALTERNATIVE_GRACE_MS = 3_000

/** The open stations' trains, sent next to `result.travels`. Absent when there are none to add. */
export type AlternativeTravels = {
  /** The origin of `travels`: the asked one, or the open station that replaces it. */
  fromStation: number
  /** The destination of `travels`: the asked one, or the open station that replaces it. */
  toStation: number
  /** Only the travels that leave in a gap of the asked search's travels, by departure. */
  travels: RailApiRouteItem[]
}

export type RailApiGetRoutesResultWithAlternative = RailApiGetRoutesResult & {
  result: RailApiGetRoutesResult["result"] & { alternative?: AlternativeTravels }
}

/** The stations to search instead of the asked ones, or undefined when neither has an alternative. */
export const alternativeSearch = (fromStation: number, toStation: number) => {
  const from = ALTERNATIVE_STATIONS[fromStation] ?? fromStation
  const to = ALTERNATIVE_STATIONS[toStation] ?? toStation
  if ((from === fromStation && to === toStation) || from === to) return undefined
  return { fromStation: from, toStation: to }
}

const epochMs = (time: string) => new Date(time).getTime()

// Train numbers repeat every day, so a train that passes both stations is the same number within a few hours.
const SAME_RUN_MS = 6 * 60 * 60_000
const sameRun = (a: Train, b: Train) =>
  a.trainNumber === b.trainNumber && Math.abs(epochMs(a.departureTime) - epochMs(b.departureTime)) < SAME_RUN_MS

const sharesRun = (a: RailApiRouteItem, b: RailApiRouteItem) =>
  a.trains.some((train) => b.trains.some((other) => sameRun(train, other)))

/**
 * The alternative travels of the asked `date` that leave inside a gap of at least `MIN_GAP_MS` between the asked
 * travels' departures and not just before an asked one (`OWN_TRAIN_SOON_MS`), leaving out a train the asked travels
 * already take. A gap before the asked day's first train
 * counts from midnight: the evening before is another day's list. None when the asked stations have no train that
 * day: the apps then look at the next day, and a station closed all day isn't what the alternative stations are for.
 *
 * A train the asked travels take stays when each of them arrives more than `OWN_TRAIN_SOON_MS` after it: the 04:01
 * from Hadera West reaches Savidor at 04:32, and the travel to HaShalom on it waits there 38 minutes for a two-minute
 * ride. Such an asked travel is no train of the asked station's own, so it doesn't close the gap either.
 */
export const gapFillingTravels = (
  date: string,
  asked: RailApiRouteItem[],
  alternative: RailApiRouteItem[],
): RailApiRouteItem[] => {
  const dayStart = epochMs(`${date}T00:00:00`)
  const dayEnd = epochMs(`${dayjs(date).add(1, "day").format("YYYY-MM-DD")}T00:00:00`)
  const departures = asked.map((travel) => epochMs(travel.departureTime)).sort((a, b) => a - b)
  // With no train on the asked date (a station closed on Fridays, Saturdays or a holiday), the rail API lists the next
  // service day instead, whose trains say nothing about the asked day's gaps
  if (!departures.some((time) => time >= dayStart && time < dayEnd)) return []

  return alternative.filter((travel) => {
    const departure = epochMs(travel.departureTime)
    if (departure < dayStart || departure >= dayEnd) return false
    const onItsTrains = asked.filter((askedTravel) => sharesRun(travel, askedTravel))
    const arrival = epochMs(travel.arrivalTime)
    if (onItsTrains.some((askedTravel) => epochMs(askedTravel.arrivalTime) - arrival <= OWN_TRAIN_SOON_MS)) return false
    const own =
      onItsTrains.length === 0
        ? departures
        : asked
            .filter((askedTravel) => !onItsTrains.includes(askedTravel))
            .map((askedTravel) => epochMs(askedTravel.departureTime))
            .sort((a, b) => a - b)
    const previous = Math.max(dayStart, ...own.filter((time) => time < departure))
    // An own train leaving at the same time closes the gap too
    const next = own.find((time) => time >= departure) ?? Infinity
    return next - previous >= MIN_GAP_MS && next - departure > OWN_TRAIN_SOON_MS
  })
}

type Reply = { status: number; body: unknown }

/**
 * Runs `askedSearch` and, when one of its stations has an alternative, the same search between the alternative
 * stations alongside it, and adds the alternative travels that fill the asked travels' gaps as `result.alternative`.
 * The alternative search can only add to the answer: when it fails or is late, the asked answer goes out as it is.
 */
export const withAlternativeTravels = async (
  { fromStation, toStation, date }: { fromStation: number; toStation: number; date: string },
  askedSearch: () => Promise<Reply>,
  searchBetween: (fromStation: number, toStation: number, signal: AbortSignal) => Promise<RailApiGetRoutesResult>,
): Promise<Reply> => {
  const stations = alternativeSearch(fromStation, toStation)
  if (!stations) return askedSearch()

  const controller = new AbortController()
  const alternative = searchBetween(stations.fromStation, stations.toStation, controller.signal).then(
    (result) => result?.result?.travels ?? [],
    (error) => {
      if (!controller.signal.aborted) logger.warn(logNames.railApi.alternativeFailed, { error, fromStation, toStation })
      return []
    },
  )

  let reply: Reply
  try {
    reply = await askedSearch()
  } catch (error) {
    controller.abort()
    throw error
  }
  const body = reply.body as RailApiGetRoutesResultWithAlternative | undefined
  const asked = body?.result?.travels
  if (reply.status !== 200 || !body || !Array.isArray(asked) || asked.length === 0) {
    controller.abort()
    return reply
  }

  let timer: ReturnType<typeof setTimeout> | undefined
  const late = new Promise<RailApiRouteItem[]>((resolve) => {
    timer = setTimeout(() => {
      logger.warn(logNames.railApi.alternativeFailed, { error: "out of time", fromStation, toStation })
      controller.abort()
      resolve([])
    }, ALTERNATIVE_GRACE_MS)
  })
  const alternativeTravels = await Promise.race([alternative, late]).finally(() => clearTimeout(timer))
  let travels: RailApiRouteItem[]
  try {
    travels = gapFillingTravels(date, asked, alternativeTravels)
  } catch (error) {
    // A malformed alternative answer must not fail the asked search
    logger.warn(logNames.railApi.alternativeFailed, { error, fromStation, toStation })
    return reply
  }
  if (travels.length === 0) return reply

  return { ...reply, body: { ...body, result: { ...body.result, alternative: { ...stations, travels } } } }
}
