import { getStationById, stationNameById } from "@/data/stations"
import { translate, type Locale } from "@/i18n"
import { stationLabelName } from "@/lib/station-label"
import { formatTravels } from "./route-format"
import type { AlternativeStations, ApiAlternativeTravels, RouteItem } from "./types"

/**
 * At night only one or two stations per city stay open (the night line), so a search from or to another station in
 * the city finds nothing until the morning. The timetable API adds the open station's trains for those hours as
 * `result.alternative`, and the list shows them at their place among the asked trains, in a box that names the station.
 * Which trains those are is the API's call: here they are only read, merged and labelled.
 */

/** The asked stations of a search. */
type SearchStations = Pick<AlternativeStations, "originId" | "destinationId">

/** The alternative trips in a search's answer: none when it has none, or names no station we know in place of an asked one. */
export function formatAlternativeTravels(
  alternative: ApiAlternativeTravels | undefined,
  asked: SearchStations,
  requestedDate: string,
): RouteItem[] {
  if (!alternative || !Array.isArray(alternative.travels)) return []
  const origin = getStationById(alternative.fromStation)
  const destination = getStationById(alternative.toStation)
  if (!origin || !destination || origin.id === destination.id) return []
  if (origin.id === asked.originId && destination.id === asked.destinationId) return []

  const stations: AlternativeStations = { originId: origin.id, destinationId: destination.id }
  // Formatted on their own, so the asked trips are never weighed against journeys between other stations. A handful
  // of night trains is no measure of a "much longer" one either, and the slow-trains filter must not hide the only
  // trains in the gap: they get no duration flags, and none is overtaken.
  return formatTravels(alternative.travels, requestedDate).map((route) => ({
    ...route,
    isMuchLonger: false,
    isMuchShorter: false,
    overtakenBy: undefined,
    alternative: stations,
  }))
}

/**
 * The asked trips and the alternative ones in one list, by departure, each run of alternative trips in one piece. Ids
 * are the URL's key: a clash keeps the asked trip.
 *
 * An asked trip can ride one of the open station's trains and wait long for its connection: the 04:01 from Hadera West
 * is at Savidor at 04:32, and the trip to HaShalom on it leaves Savidor at 05:10. By departure alone it would cut the
 * run in two before its last train, so it follows the run instead. Any other asked trip ends a run: the asked station
 * has a train of its own then.
 */
export function mergeAlternativeRoutes(routes: RouteItem[], alternative: RouteItem[]): RouteItem[] {
  if (alternative.length === 0) return routes
  const ids = new Set(routes.map((route) => route.id))
  // The open station's trip goes first on a tie, so a trip that rides its train comes after
  const sorted = [...alternative.filter((route) => !ids.has(route.id)), ...routes].sort(
    (a, b) => a.departureTime - b.departureTime,
  )
  const merged: RouteItem[] = []
  for (let index = 0; index < sorted.length; ) {
    const stations = sorted[index].alternative
    if (!stations) {
      merged.push(sorted[index++])
      continue
    }
    const isInRun = (route: RouteItem) => route.alternative !== undefined && sameStations(route.alternative, stations)
    const runTrains = new Set(
      sorted
        .slice(index)
        .filter(isInRun)
        .flatMap((route) => route.trains.map((train) => train.trainNumber)),
    )
    const riders: RouteItem[] = []
    for (; index < sorted.length; index++) {
      const route = sorted[index]
      if (isInRun(route)) merged.push(route)
      else if (!route.alternative && route.trains.some((train) => runTrains.has(train.trainNumber))) riders.push(route)
      else break
    }
    merged.push(...riders)
  }
  return merged
}

/** The trips between the stations asked for, leaving out the alternative ones. */
export const askedRoutes = (routes: RouteItem[]) => routes.filter((route) => !route.alternative)

export type RouteListEntry =
  | { kind: "route"; route: RouteItem }
  | { kind: "alternative"; stations: AlternativeStations; routes: RouteItem[] }

const sameStations = (a: AlternativeStations, b: AlternativeStations) =>
  a.originId === b.originId && a.destinationId === b.destinationId

/** The list's entries: the asked trips one by one, and each run of alternative trips together, to share one header. */
export function groupRouteList(routes: RouteItem[]): RouteListEntry[] {
  const entries: RouteListEntry[] = []
  for (const route of routes) {
    const last = entries[entries.length - 1]
    if (!route.alternative) entries.push({ kind: "route", route })
    else if (last?.kind === "alternative" && sameStations(last.stations, route.alternative)) last.routes.push(route)
    else entries.push({ kind: "alternative", stations: route.alternative, routes: [route] })
  }
  return entries
}

export type ReplacedStations = "origin" | "destination" | "both"

/** Which of the asked stations the alternative trips stand in for. */
export function replacedStations(asked: SearchStations, alternative: AlternativeStations): ReplacedStations {
  const origin = alternative.originId !== asked.originId
  const destination = alternative.destinationId !== asked.destinationId
  return origin && destination ? "both" : origin ? "origin" : "destination"
}

/**
 * The station each alternative card names above its departure or arrival time, for the side that differs from the
 * picked one: the header says it once for the box, and this keeps it on every trip in it.
 */
export function alternativeStationLabels(
  locale: Locale,
  asked: SearchStations,
  alternative: AlternativeStations,
): { departure?: string; arrival?: string } {
  const label = (openId: string, pickedId: string) =>
    stationLabelName(stationNameById(openId, locale), stationNameById(pickedId, locale))
  const replaced = replacedStations(asked, alternative)
  return {
    departure: replaced === "destination" ? undefined : label(alternative.originId, asked.originId),
    arrival: replaced === "origin" ? undefined : label(alternative.destinationId, asked.destinationId),
  }
}

/** The alternative trips' header: the station they leave from or get to, and that the one picked has no trains then. */
export function alternativeHeader(
  locale: Locale,
  asked: SearchStations,
  alternative: AlternativeStations,
): { title: string; subtitle: string } {
  const name = (id: string) => stationNameById(id, locale)
  switch (replacedStations(asked, alternative)) {
    case "origin":
      return {
        title: translate(locale, "routes.alternativeFrom", { station: name(alternative.originId) }),
        subtitle: translate(locale, "routes.alternativeNoneFrom", { station: name(asked.originId) }),
      }
    case "destination":
      return {
        title: translate(locale, "routes.alternativeTo", { station: name(alternative.destinationId) }),
        subtitle: translate(locale, "routes.alternativeNoneTo", { station: name(asked.destinationId) }),
      }
    case "both":
      return {
        title: translate(locale, "routes.alternativeBetween", {
          origin: name(alternative.originId),
          destination: name(alternative.destinationId),
        }),
        subtitle: translate(locale, "routes.alternativeNoneBetween"),
      }
  }
}
