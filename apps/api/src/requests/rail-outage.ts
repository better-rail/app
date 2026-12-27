import { dataCentre } from "../runtime"
import { logNames, logger } from "../logs"
import { reportOutage } from "../sentry"
import { deleteShared, edgeCache, readShared, writeShared } from "../utils/edge-cache"

/**
 * Whether the Israel Railways API is down, shared by a data centre's isolates so that a new one doesn't have to find
 * out for itself. Sentry hears of an outage twice, when it starts and when it ends, both on one issue per day and data
 * centre. A warning rather than an error, which the high-priority alert would post to Discord a second time.
 * Only from Israel: the API refuses requests from abroad on any day, and those riders just get GTFS.
 */
export type Outage = {
  /** When the first failure was, epoch ms. */
  since: number
  /** Failures in a row. */
  failures: number
  /** When one search may try the API again. */
  retryAt: number
}

/** It times out now and then on a normal day, so it takes this many failures in a row to call it down. */
export const FAILURES_TO_BE_DOWN = 3
/** How long searches skip the API while it is down, before one tries it again. */
export const RETRY_AFTER_MS = 60_000

const KEY = "rail-outage"
const KEPT_SECONDS = 24 * 60 * 60

let known: Outage | undefined

export const isDown = (outage: Outage | undefined): outage is Outage => (outage?.failures ?? 0) >= FAILURES_TO_BE_DOWN

const isSkipped = (outage: Outage | undefined): outage is Outage => isDown(outage) && Date.now() < outage.retryAt

/** The current run of failures, if any. */
export const readOutage = async (): Promise<Outage | undefined> => {
  if (isSkipped(known) || !edgeCache()) return known
  const shared = await readShared<Outage>(KEY)
  // Another search may have claimed the retry meanwhile, which this read is too old to show.
  if (!isSkipped(known)) known = shared
  return known
}

const save = async (outage: Outage) => {
  known = outage
  await writeShared(KEY, outage, KEPT_SECONDS)
}

/**
 * Whether this search is the one to try the API again, which keeps the others off it. Exact within an isolate. Two
 * isolates that read the outage within the same few milliseconds both try: not worth a lock across them.
 */
export const claimRetry = async (outage: Outage): Promise<boolean> => {
  if (isSkipped(known)) return false
  await save({ ...outage, retryAt: Date.now() + RETRY_AFTER_MS })
  return true
}

const ISRAELI_DATA_CENTRES = ["TLV", "HFA"]

const report = ({ since }: Outage, level: "warning" | "info", message: string) => {
  const start = new Date(since).toISOString()
  logger.warn(message, { since: start })
  if (!ISRAELI_DATA_CENTRES.includes(dataCentre())) return
  reportOutage({ alert: logNames.railApi.outage.alert, issue: `${start.slice(0, 10)} ${dataCentre()}`, message, level })
}

export const recordFailure = async (failure: string) => {
  const before = await readOutage()
  const now = Date.now()
  const outage = { since: before?.since ?? now, failures: (before?.failures ?? 0) + 1, retryAt: now + RETRY_AFTER_MS }
  await save(outage)
  if (isDown(before) || !isDown(outage)) return
  report(outage, "warning", `${logNames.railApi.outage.started} (${dataCentre()}): ${failure}`)
}

export const recordSuccess = async (outage: Outage) => {
  known = undefined
  await deleteShared(KEY)
  if (!isDown(outage)) return
  const minutes = Math.round((Date.now() - outage.since) / 60_000)
  report(outage, "info", `${logNames.railApi.outage.ended} (${dataCentre()}) after ${minutes} min`)
}

/** Tests: what a new isolate knows. */
export const forgetOutage = () => {
  known = undefined
}
