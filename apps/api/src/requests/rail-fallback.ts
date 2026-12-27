import { getActiveFeed } from "../db"
import { israelDateAndHour } from "../utils/israel-time"
import { RailRequestTiming, lastRailAnswerAt, searchTimetableOnRailApi } from "./rail-api"
import { Outage, claimRetry, isDown, readOutage, recordFailure, recordSuccess } from "./rail-outage"

/**
 * Under `RAIL_DATA_SOURCE=rail`, a timetable search the Israel Railways API fails is answered from the GTFS timetable
 * instead. While the API is down (requests/rail-outage.ts) searches go straight to GTFS, and one a minute also checks on it.
 */

/** For asking an API known to be down: a rider waits on it. */
const DOWN_TIMING: RailRequestTiming = { timeoutMs: 5_000 }

/**
 * Whether the API answers again. Always the same busy search: a rider's own can be one it takes 7-13 seconds over even
 * when it works, while this one is quick from the second time on, since it caches an answer nobody waited for.
 */
const isBack = async (): Promise<boolean> => {
  const { date } = israelDateAndHour(new Date().toISOString())
  const search = {
    fromStation: 3700,
    toStation: 2300,
    date,
    hour: "12:00",
    scheduleType: "ByDeparture",
    languageId: "Hebrew",
  } as const
  try {
    return Array.isArray((await searchTimetableOnRailApi(search, { timing: DOWN_TIMING }))?.result?.travels)
  } catch {
    return false
  }
}

const checkOnApi = async (outage: Outage) => {
  if (Date.now() < outage.retryAt || !(await claimRetry(outage))) return
  if (await isBack()) await recordSuccess(outage)
}

type Search<T> = {
  /** The searched service date, `YYYY-MM-DD`. */
  date: string
  /** Asks the rail API, with its usual deadlines unless given others. */
  rail: (timing?: RailRequestTiming) => Promise<T>
  gtfs: () => Promise<T>
  /** What is wrong with an answer, for the searches that answer a failure instead of throwing it. */
  failureOf: (answer: T) => string | undefined
}

type Outcome<T> = { failure?: string; result: () => T }

const attempt = async <T>(ask: () => Promise<T>, failureOf: Search<T>["failureOf"]): Promise<Outcome<T>> => {
  try {
    const answer = await ask()
    return { failure: failureOf(answer), result: () => answer }
  } catch (error) {
    return {
      failure: error instanceof Error ? error.message : String(error),
      result: () => {
        throw error
      },
    }
  }
}

/** The feed lists about ten days. Past them GTFS finds no trains, which would read as no service. */
const assertInFeed = async (date: string) => {
  const feed = await getActiveFeed()
  if (!feed) throw new Error("No active GTFS feed")
  if ((feed.feedStartDate && date < feed.feedStartDate) || (feed.feedEndDate && date > feed.feedEndDate)) {
    throw new Error(`The GTFS feed doesn't cover ${date}`)
  }
}

export const withGtfsFallback = async <T>({ date, rail, gtfs, failureOf }: Search<T>): Promise<T> => {
  const askGtfs = () =>
    attempt(async () => {
      await assertInFeed(date)
      return gtfs()
    }, failureOf)

  const startedAt = Date.now()
  const outage = await readOutage()
  if (isDown(outage)) {
    const [fromGtfs] = await Promise.all([askGtfs(), checkOnApi(outage)])
    return fromGtfs.failure === undefined ? fromGtfs.result() : rail(DOWN_TIMING)
  }

  const fromRail = await attempt(() => rail(), failureOf)
  if (fromRail.failure === undefined) {
    // An answer from our own cache doesn't show that the rail API works.
    if (outage && lastRailAnswerAt() >= startedAt) await recordSuccess(outage)
    return fromRail.result()
  }

  await recordFailure(fromRail.failure)
  const fromGtfs = await askGtfs()
  return (fromGtfs.failure === undefined ? fromGtfs : fromRail).result()
}
