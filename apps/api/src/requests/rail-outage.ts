import { dataCentre } from "../runtime"
import { logNames, logger } from "../logs"
import { reportOutage } from "../sentry"
import { deleteShared, edgeCache, readShared, writeShared } from "../utils/edge-cache"

// Whether the Israel Railways API is down, shared by a data centre's isolates.

export type Outage = {
  since: number
  failures: number
  retryAt: number
}

/** In a row: the API times out now and then on a normal day. */
export const FAILURES_TO_BE_DOWN = 3
export const RETRY_AFTER_MS = 60_000

const KEY = "rail-outage"
const KEPT_SECONDS = 24 * 60 * 60

let known: Outage | undefined

export const isDown = (outage: Outage | undefined): outage is Outage => (outage?.failures ?? 0) >= FAILURES_TO_BE_DOWN

const isSkipped = (outage: Outage | undefined): outage is Outage => isDown(outage) && Date.now() < outage.retryAt

export const readOutage = async (): Promise<Outage | undefined> => {
  if (isSkipped(known) || !edgeCache()) return known
  const shared = await readShared<Outage>(KEY)
  // Another search may have claimed the retry since this read started.
  if (!isSkipped(known)) known = shared
  return known
}

const save = async (outage: Outage) => {
  known = outage
  await writeShared(KEY, outage, KEPT_SECONDS)
}

const clear = async () => {
  known = undefined
  await deleteShared(KEY)
}

/** Whether this search is the one to check on the API. Two isolates may both get it, which isn't worth a lock. */
export const claimRetry = async (outage: Outage): Promise<boolean> => {
  if (isSkipped(known)) return false
  await save({ ...outage, retryAt: Date.now() + RETRY_AFTER_MS })
  return true
}

// The API refuses requests from abroad on any day, so an outage is only reported from Israel.
const ISRAELI_DATA_CENTRES = ["TLV", "HFA"]

const report = ({ since }: Outage, level: "warning" | "info", message: string) => {
  const start = new Date(since).toISOString()
  logger.warn(message, { since: start })
  if (!ISRAELI_DATA_CENTRES.includes(dataCentre())) return
  reportOutage({ alert: logNames.railApi.outage.alert, issue: `${start.slice(0, 10)} ${dataCentre()}`, message, level })
}

/** `isAnswering` checks on the API itself: a few slow searches at once time out together while it works for everyone else. */
export const recordFailure = async (failure: string, isAnswering: () => Promise<boolean>) => {
  const before = await readOutage()
  const now = Date.now()
  const outage = { since: before?.since ?? now, failures: (before?.failures ?? 0) + 1, retryAt: now + RETRY_AFTER_MS }
  if (isDown(before) || !isDown(outage)) return save(outage)

  if (await isAnswering()) return clear()
  // During the check, another search may have reported the outage, or succeeded and ended this run of failures.
  await readOutage()
  if (known?.since !== outage.since || isDown(known)) return
  await save({ ...outage, retryAt: Date.now() + RETRY_AFTER_MS })
  // An error would also set off the high-priority alert, a second Discord message.
  report(outage, "warning", `${logNames.railApi.outage.started} (${dataCentre()}): ${failure}`)
}

export const recordSuccess = async (seen: Outage) => {
  // It may have gone down since the search that succeeded read it.
  const outage = (await readOutage()) ?? seen
  await clear()
  if (!isDown(outage)) return
  const minutes = Math.round((Date.now() - outage.since) / 60_000)
  report(outage, "info", `${logNames.railApi.outage.ended} (${dataCentre()}) after ${minutes} min`)
}

/** Tests: start as a new isolate. */
export const forgetOutage = () => {
  known = undefined
}
