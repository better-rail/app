import { CONNECTION_LIMITS } from "./gtfs-route-api"
import { logNames, logger } from "../logs"
import { RailApiGetRoutesResult, RailApiRouteItem } from "../types/rail-response"
import { RailRequestTiming, RailTimetableSearch, searchTimetableOnRailApi, withStartFromIndex } from "./rail-api"
import { searchViaOnRailApi, stitchViaTravels } from "./rail-via"

/**
 * Changes the Israel Railways API doesn't offer, added to its answers.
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
 *
 * Haifa-Hof HaCarmel: the Eastern Line (Hof HaCarmel - Hadera-East - Shomron-Tayyiba
 * - Tira-Kokhav Ya'ir - Rosh Ha'Ayin-North) leaves Hof HaCarmel at xx:11, and every
 * train from the north stops there first. The rail API never changes onto it: from
 * Bat Galim to Hadera-East it offers the 08:28 by Tel Aviv University and Rosh
 * Ha'Ayin-North, two changes and 10:32, when the 08:57 changes at Hof HaCarmel for
 * 09:33. Coming back is worse: Hadera-East to Haifa Center at 09:33 arrives 12:00,
 * and the 09:32 to Hof HaCarmel has the rider there at 10:14.
 *
 * Tel Aviv-HaHagana, between Be'er Sheva and Modi'in: the rail API does change here, but lists only the last train
 * that makes each connection. From Be'er Sheva-Center it offers the 14:28 (16:40) and the 15:06 (17:10), and a rider
 * on the platform watches the 14:12 and the 14:40 leave for the same two trains to Modi'in. Those are added, and the
 * apps mark them better to wait. They save no time, but the 14:40 has 34 minutes for the change, the 15:06 only six.
 */

type Shortcut = {
  /** The station the rail API misses changes at. */
  viaStation: number
  /**
   * The rail API changes here too, so its own answer has the trains on, and only the trains to the change station are
   * searched. A search out of HaHagana takes 11-14 seconds uncached (January 2027 dates), past `SHORTCUT_BUDGET_MS`; a
   * search to it takes about two.
   */
  railListsOnward?: boolean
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

const HOF_HACARMEL = 2300
// The stations the Eastern Line reaches only from Hof HaCarmel: nothing else stops there.
const EASTERN_LINE = new Set([
  3900, // Hadera-East
  4300, // Shomron-Tayyiba
  4310, // Tira-Kokhav Ya'ir
])
// Its last station, which the Tel Aviv trains reach too, so the change there only pays from some of the north.
const ROSH_HAAYIN_NORTH = 8800
// The stations whose trains reach Hof HaCarmel without a change, and gain from changing there (December 2026
// timetable). Karmiel's trains run on through Haifa, but to Rosh Ha'Ayin-North they never beat the coastal line.
const KARMIEL_LINE = new Set([
  1820, // Ahihud
  1840, // Karmiel
])
const TO_ROSH_HAAYIN_NORTH_BY_HOF_HACARMEL = new Set([
  2200, // Haifa-Bat Galim
  2100, // Haifa Center-HaShmona
  1300, // Hutzot HaMifratz
  1220, // HaMifrats Central Station
  700, // Kiryat Hayim
  1400, // Kiryat Motzkin
  1500, // Akko
  1600, // Nahariya
  1240, // Yokne'am-Kfar Yehoshu'a
  1250, // Migdal Ha'emek-Kfar Barukh
  1260, // Afula R.Eitan
  1280, // Beit She'an
  2500, // Atlit
])
const TO_EASTERN_LINE_BY_HOF_HACARMEL = new Set([
  ...TO_ROSH_HAAYIN_NORTH_BY_HOF_HACARMEL,
  ...KARMIEL_LINE,
  2800, // Binyamina
])

const changesAtHofHaCarmel = (a: number, b: number) =>
  (TO_EASTERN_LINE_BY_HOF_HACARMEL.has(a) && EASTERN_LINE.has(b)) ||
  (TO_ROSH_HAAYIN_NORTH_BY_HOF_HACARMEL.has(a) && b === ROSH_HAAYIN_NORTH)

const hofHaCarmel: Shortcut = {
  viaStation: HOF_HACARMEL,
  appliesTo: ({ fromStation, toStation }) =>
    changesAtHofHaCarmel(fromStation, toStation) || changesAtHofHaCarmel(toStation, fromStation),
}

const HAHAGANA = 4900
const BEER_SHEVA = new Set([
  7300, // Be'er Sheva-North/University
  7320, // Be'er Sheva-Center
])
const MODIIN = new Set([
  PAATE_MODIIN,
  400, // Modi'in-Center
])

const haHagana: Shortcut = {
  viaStation: HAHAGANA,
  railListsOnward: true,
  appliesTo: ({ fromStation, toStation }) =>
    (BEER_SHEVA.has(fromStation) && MODIIN.has(toStation)) || (MODIIN.has(fromStation) && BEER_SHEVA.has(toStation)),
}

const SHORTCUTS = [paateModiin, mosheDayan, hofHaCarmel, haHagana]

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
// budget (requests/route-api.ts `RIDE_START_BUDGET`), so both fit inside the 20
// seconds the app waits.
export const RIDE_LOOKUP_SHORTCUT_BUDGET_MS = 15_000

const epochMs = (time: string) => new Date(time).getTime()

/** Leaves no earlier, arrives no later, with no more trains. */
const beats = (a: RailApiRouteItem, b: RailApiRouteItem) =>
  epochMs(a.departureTime) >= epochMs(b.departureTime) &&
  epochMs(a.arrivalTime) <= epochMs(b.arrivalTime) &&
  a.trains.length <= b.trains.length

/**
 * The added changes another added one doesn't beat, the rail API's own changes being listed that way: of the trains
 * to the change station that make one connection, only the last. Seven trains an hour run from Haifa Center to Hof
 * HaCarmel, all for the one Eastern Line train an hour; listed, each would be marked better to wait for the last of
 * them. Of two alike, the first stays.
 */
const unbeaten = (travels: RailApiRouteItem[]) =>
  travels.filter(
    (travel, index) =>
      !travels.some((other, otherIndex) => {
        if (otherIndex === index || !beats(other, travel)) return false
        const alike = beats(travel, other)
        return !alike || otherIndex < index
      }),
  )

/** The trains on from `viaStation` in the rail API's travels, each as a travel of its own. */
const onwardLegs = (railTravels: RailApiRouteItem[], viaStation: number): RailApiRouteItem[] =>
  railTravels.flatMap((travel) => {
    const train = travel.trains[travel.trains.length - 1]
    if (train.orignStation !== viaStation) return []
    const { departureTime, arrivalTime, freeSeats } = train
    // The travel's messages may be about its first train.
    return [{ departureTime, arrivalTime, freeSeats, travelMessages: [], trains: [train] }]
  })

/**
 * The change made of a ride's own two trains, by number. A ride already chosen keeps them whatever the list would offer
 * now: a platform change moves the shortest change allowed, so the first train may now be listed with another train on.
 */
const rideOnTrains = (toVia: RailApiRouteItem[], onward: RailApiRouteItem[], [first, second]: number[]): RailApiRouteItem[] =>
  toVia.flatMap((travel) => {
    if (travel.trains.length !== 1 || travel.trains[0].trainNumber !== first) return []
    const next = onward.find(({ departureTime, trains: [train] }) => {
      const wait = epochMs(departureTime) - epochMs(travel.arrivalTime)
      return train.trainNumber === second && wait >= 0 && wait <= CONNECTION_LIMITS.maxMs
    })
    return next ? [{ ...travel, arrivalTime: next.arrivalTime, trains: [...travel.trains, ...next.trains] }] : []
  })

/**
 * The rail API's travels with the changes at `viaStation` it missed. A change is
 * added only as one train there and one train on, only when nothing the rail
 * API offers leaving at the same time already beats it, and only when no other
 * added change beats it.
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
 *
 * Each added change is marked `isAdded`. The proxy decides whether a search was asked after the last train on the rail
 * API's own travels, before this runs (routes/proxy.ts `atCacheFriendlyHour`), and the native apps reuse an answer for
 * another hour only where that decision would be the same, so they have to tell the two apart. A ride's own change
 * (`rideOnTrains`) goes unmarked: a ride lookup stays on the server.
 */
export const mergeShortcutTravels = (
  railTravels: RailApiRouteItem[],
  viaTravels: RailApiRouteItem[],
  viaStation: number,
): RailApiRouteItem[] => {
  const added = unbeaten(
    viaTravels.filter(
      (via) =>
        via.trains.length === 2 &&
        via.trains[0].destinationStation === viaStation &&
        via.trains[1].orignStation === viaStation &&
        !railTravels.some((travel) => epochMs(travel.departureTime) === epochMs(via.departureTime) && beats(travel, via)),
    ),
  )
  if (added.length === 0) return railTravels

  // Ties by arrival: an added change often leaves on the same train as a slower rail API journey (Be'er Sheva-Center
  // -> Holon Junction on train 646, changing at Moshe Dayan for 13:56 or at Ashdod for 14:11), and a recurring
  // ride auto-starts the first journey at its departure time (devices/auto-start.ts `findTravel`).
  return [...railTravels, ...added.map((travel) => ({ ...travel, isAdded: true }))].sort(
    (a, b) =>
      epochMs(a.departureTime) - epochMs(b.departureTime) ||
      epochMs(a.arrivalTime) - epochMs(b.arrivalTime) ||
      a.trains.length - b.trains.length,
  )
}

/**
 * The later day the rail API lists instead of the asked one, if it does: asked for a
 * day with no train between the two stations (a Friday or Saturday on the Eastern
 * Line), it answers with the next day that has one.
 */
export const dayListedInstead = (travels: RailApiRouteItem[], date: string): string | undefined => {
  if (travels.length === 0 || travels.some((travel) => travel.departureTime.startsWith(date))) return undefined
  const listed = travels[0].departureTime.slice(0, 10)
  return listed > date ? listed : undefined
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
 * When the rail API lists a later day than the one asked (`dayListedInstead`),
 * the changes are looked for again on that day, within the same budget: the
 * asked day's search can't find them. Asked on a Friday or a Saturday, the rail
 * API lists Sunday from Haifa to Hadera-East, while the leg to Hof HaCarmel still
 * lists Friday's trains and the Eastern Line's lists Sunday's, which never meet.
 *
 * `addTo` returns `railResult` with the changes added. If finding them fails or
 * takes too long, `railResult` is returned as is: the extra options are never
 * worth failing the search over. Either way the search is stopped then, and
 * `cancel` stops it when the rail API's own search failed and `addTo` won't run:
 * a request left running keeps a ride's Durable Object awake to its deadline.
 *
 * `trains` are the ride's own, when looking one up (`rideOnTrains`).
 */
export const shortcutChanges = (
  search: RailTimetableSearch,
  {
    budgetMs = SHORTCUT_BUDGET_MS,
    timing,
    cached,
    trains,
  }: { budgetMs?: number; timing?: RailRequestTiming; cached?: boolean; trains?: number[] } = {},
) => {
  const controller = new AbortController()
  const shortcut = shortcutFor(search)
  /** A search `controller` stops, which `stop` stops on its own. It finds what `withChanges` takes. */
  const searchVia = ({ viaStation, railListsOnward }: Shortcut, asked: RailTimetableSearch) => {
    const own = new AbortController()
    const stop = () => own.abort()
    controller.signal.addEventListener("abort", stop, { once: true })
    const options = { timing, signal: own.signal, cached }
    const result = railListsOnward
      ? searchTimetableOnRailApi({ ...asked, toStation: viaStation }, options)
      : searchViaOnRailApi(asked, viaStation, { ...options, pastMidnight: false })
    // Left unawaited when the rail API's own search fails, so a failure here must not go unhandled.
    result.catch(() => {})
    return { result, stop }
  }
  /** `travels` with the changes added, from what `searchVia` found: the changes, or only the trains to the change station. */
  const withChanges = (travels: RailApiRouteItem[], found: RailApiRouteItem[], { viaStation, railListsOnward }: Shortcut) => {
    if (!railListsOnward) return mergeShortcutTravels(travels, found, viaStation)
    const onward = onwardLegs(travels, viaStation)
    if (trains) return [...travels, ...rideOnTrains(found, onward, trains)]
    return mergeShortcutTravels(travels, stitchViaTravels(found, onward), viaStation)
  }
  const via = shortcut ? searchVia(shortcut, search) : undefined

  return {
    cancel: () => controller.abort(),
    addTo: async (railResult: RailApiGetRoutesResult): Promise<RailApiGetRoutesResult> => {
      const travels = railResult?.result?.travels
      if (!shortcut || !via || !Array.isArray(travels)) {
        controller.abort()
        return railResult
      }

      const listedDay = dayListedInstead(travels, search.date)
      let changes = via.result
      if (listedDay) {
        via.stop()
        // The hour doesn't narrow the answer (the whole day is listed), and noon is the hour it is most likely cached at.
        changes = searchVia(shortcut, { ...search, date: listedDay, hour: "12:00" }).result
      }

      let timer: ReturnType<typeof setTimeout> | undefined
      const outOfTime = new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new DOMException("The change-station search ran out of time", "TimeoutError")), budgetMs)
      })
      try {
        const viaResult = await Promise.race([changes, outOfTime])
        const merged = withChanges(travels, viaResult.result?.travels ?? [], shortcut)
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
