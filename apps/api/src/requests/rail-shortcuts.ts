import { logNames, logger } from "../logs"
import { RailApiGetRoutesResult, RailApiRouteItem } from "../types/rail-response"
import { RailRequestTiming, RailTimetableSearch, withStartFromIndex } from "./rail-api"
import { searchViaOnRailApi } from "./rail-via"

/**
 * Changes the Israel Railways API never offers, added to its answers.
 *
 * Pa'ate Modi'in: out of Jerusalem-Yitzhak Navon, the xx:03 Modi'in train
 * reaches Pa'ate Modi'in at xx:18, and the Modi'in-Center train to the coast and
 * the north leaves there at xx:25. The rail API only offers the xx:26 and xx:56
 * via Tel Aviv, so someone who missed the xx:56 is told to wait half an hour,
 * when the xx:03 gets them there at the same time or soon after. The opposite
 * direction gains nothing: the rail API already finds the best way back to
 * Jerusalem.
 *
 * Rishon LeZion-Moshe Dayan: once an hour, the Be'er Sheva-Herzliya train by the
 * western Negev runs from Moshe Dayan straight to Tel Aviv-HaHagana, past Bat Yam
 * and Holon, and the Moshe Dayan-Herzliya local that stops there leaves Moshe
 * Dayan a few minutes after it arrives. The rail API never changes there: between
 * Be'er Sheva and Bat Yam-Yoseftal it offers the 06:40 by Lod (a change at
 * HaHagana, 08:27) and then the 07:34 (09:02), when the 07:12 changes at Moshe
 * Dayan for 08:48. The same goes the other way, the local into Moshe Dayan and
 * the fast train south.
 */

type Shortcut = {
  /** The station the rail API never changes at. */
  viaStation: number
  appliesTo: (search: RailTimetableSearch) => boolean
}

const JERUSALEM_NAVON = 680
const PAATE_MODIIN = 300

const paateModiin: Shortcut = {
  viaStation: PAATE_MODIIN,
  appliesTo: ({ fromStation, toStation }) =>
    fromStation === JERUSALEM_NAVON && toStation !== PAATE_MODIIN && toStation !== JERUSALEM_NAVON,
}

const MOSHE_DAYAN = 9800
// The stations the fast train skips between Moshe Dayan and HaHagana.
const BAT_YAM_HOLON = new Set([
  4690, // Bat Yam-Komemiyut
  4680, // Bat Yam-Yoseftal
  4660, // Holon-Wolfson
  4640, // Holon Junction
])
// The Be'er Sheva-Herzliya train's stations south of Moshe Dayan, by the western Negev.
const WESTERN_NEGEV_LINE = new Set([
  9000, // Yavne-West
  5800, // Ashdod-Ad Halom
  5900, // Ashkelon
  9600, // Sderot
  9650, // Netivot
  9700, // Ofakim
  7300, // Be'er Sheva-North/University
  7320, // Be'er Sheva-Center
])

const mosheDayan: Shortcut = {
  viaStation: MOSHE_DAYAN,
  appliesTo: ({ fromStation, toStation }) =>
    (WESTERN_NEGEV_LINE.has(fromStation) && BAT_YAM_HOLON.has(toStation)) ||
    (BAT_YAM_HOLON.has(fromStation) && WESTERN_NEGEV_LINE.has(toStation)),
}

const SHORTCUTS = [paateModiin, mosheDayan]

const shortcutFor = (search: RailTimetableSearch) => SHORTCUTS.find((shortcut) => shortcut.appliesTo(search))

// The extra search starts with the rail API's own, and once that one answers, the
// extra one gets at most this much longer. A search a client is waiting on gives
// it a small slice of the client's patience (the website gives a whole search 12
// seconds). Past it, the rail API's own answer goes out unchanged.
const SHORTCUT_BUDGET_MS = 3_000
// Looking up a ride the rider already chose is another matter: a ride on one of
// these changes can only be found in the extra search, so giving up on it fails
// the ride. There it gets more than a rail API request's own 10-second deadline.
// Starting a ride caps it further, to what the main search left of the lookup's
// budget (requests/route-api.ts `RIDE_START_BUDGET`), so both fit inside the 30
// seconds the app waits.
export const RIDE_LOOKUP_SHORTCUT_BUDGET_MS = 15_000

const epochMs = (time: string) => new Date(time).getTime()

/** Leaves no earlier, arrives no later, with no more trains. */
const beats = (a: RailApiRouteItem, b: RailApiRouteItem) =>
  epochMs(a.departureTime) >= epochMs(b.departureTime) &&
  epochMs(a.arrivalTime) <= epochMs(b.arrivalTime) &&
  a.trains.length <= b.trains.length

/**
 * The rail API's travels with the changes at `viaStation` it missed. A change is
 * added only as one train there and one train on, and only when nothing the rail
 * API offers leaving at the same time already beats it.
 *
 * A change that a later rail API journey beats is still added: it is another
 * train the rider can catch, and the apps mark it "better to wait" for the later
 * one. In the December 2026 timetable the peak-hour xx:33 from Jerusalem-Yitzhak
 * Navon to Modi'in reaches Tel Aviv after the xx:41 direct train, and someone on
 * the platform at xx:30 should see both.
 *
 * Nothing the rail API offers is ever removed, even a journey an added change
 * beats: apps look up a ride the rider already chose in these same results, by
 * its exact trains, and it has to still be there.
 */
export const mergeShortcutTravels = (
  railTravels: RailApiRouteItem[],
  viaTravels: RailApiRouteItem[],
  viaStation: number,
): RailApiRouteItem[] => {
  const added = viaTravels.filter(
    (via) =>
      via.trains.length === 2 &&
      via.trains[0].destinationStation === viaStation &&
      via.trains[1].orignStation === viaStation &&
      !railTravels.some((travel) => epochMs(travel.departureTime) === epochMs(via.departureTime) && beats(travel, via)),
  )
  if (added.length === 0) return railTravels

  // Ties by arrival: an added change often leaves on the same train as a slower rail API journey (Be'er Sheva-Center
  // -> Holon Junction on train 646, changing at Moshe Dayan for 13:56 or at Ashdod for 14:11), and a recurring
  // ride auto-starts the first journey at its departure time (devices/auto-start.ts `findTravel`).
  return [...railTravels, ...added].sort(
    (a, b) =>
      epochMs(a.departureTime) - epochMs(b.departureTime) ||
      epochMs(a.arrivalTime) - epochMs(b.arrivalTime) ||
      a.trains.length - b.trains.length,
  )
}

/**
 * The changes the rail API misses for `search`, if any, looked for right away so
 * the search runs alongside the rail API's own instead of after it: on a date
 * nobody has searched yet, each rail API request takes about two seconds, and one
 * after the other they ran past the budget, so the changes went missing from
 * searches for the coming days.
 *
 * Skips the via search's look into the next day's timetable, a third request
 * made after the first two. A change is only added as one train to the change
 * station and one train on: from Jerusalem-Yitzhak Navon the last train to
 * Pa'ate Modi'in arrives well before the last one on leaves (21:18 and 22:55 in
 * the November 2026 timetable), and a change at Moshe Dayan after midnight is a
 * night train nobody is waiting to be offered.
 *
 * `addTo` returns `railResult` with the changes added. If finding them fails or
 * takes too long, `railResult` is returned as is: the extra options are never
 * worth failing the search over. Either way the search is stopped then, and
 * `cancel` stops it when the rail API's own search failed and `addTo` won't run:
 * a request left running keeps a ride's Durable Object awake to its deadline.
 */
export const shortcutChanges = (
  search: RailTimetableSearch,
  { budgetMs = SHORTCUT_BUDGET_MS, timing, cached }: { budgetMs?: number; timing?: RailRequestTiming; cached?: boolean } = {},
) => {
  const controller = new AbortController()
  const shortcut = shortcutFor(search)
  const via = shortcut
    ? searchViaOnRailApi(search, shortcut.viaStation, { pastMidnight: false, timing, signal: controller.signal, cached })
    : undefined
  // Left unawaited when the rail API's own search fails, so a failure here must not go unhandled.
  via?.catch(() => {})

  return {
    cancel: () => controller.abort(),
    addTo: async (railResult: RailApiGetRoutesResult): Promise<RailApiGetRoutesResult> => {
      const travels = railResult?.result?.travels
      if (!shortcut || !via || !Array.isArray(travels)) {
        controller.abort()
        return railResult
      }

      let timer: ReturnType<typeof setTimeout> | undefined
      const outOfTime = new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new DOMException("The change-station search ran out of time", "TimeoutError")), budgetMs)
      })
      try {
        const viaResult = await Promise.race([via, outOfTime])
        const merged = mergeShortcutTravels(travels, viaResult.result?.travels ?? [], shortcut.viaStation)
        if (merged === travels) return railResult
        // The added changes move the travels the rail API's `startFromIndex` counted.
        return withStartFromIndex({ ...railResult, result: { ...railResult.result, travels: merged } }, search)
      } catch (error) {
        logger.warn(logNames.railApi.shortcutFailed, { error, search, viaStation: shortcut.viaStation })
        controller.abort()
        return railResult
      } finally {
        clearTimeout(timer)
      }
    },
  }
}
