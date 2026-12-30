/**
 * watcher.ts — the station alerts check.
 *
 * Every cycle it takes the service status the app's screens show and tells each
 * device of two things only, for the lines and stations it follows:
 *
 * - severe delays: several trains of a line badly late or cancelled at once (severe.ts);
 * - what Israel Railways announces, its pop-ups included, when it is published
 *   (announced.ts), and the evening before works on a followed line (upcoming.ts).
 *
 * What each device was told is kept beside the subscriptions (store.ts), so a
 * restart neither repeats nor forgets.
 *
 * One task of the alerts Durable Object (alerts/alerts-do.ts), on its alarm.
 * Like ride tracking it is opt-in (STATION_ALERTS_ENABLED — see config.ts):
 * it pages real riders.
 */
import { getActiveFeed } from "../db"
import { logNames, logger } from "../logs"
import { type TripData, loadTripsAround } from "../requests/gtfs-route-api"
import { getAnnouncementsState } from "../service-status/state"
import { naiveNowMs } from "../siri/correlate"
import { linesInForce } from "../status/lines"
import { getServiceStatus } from "../status/service-status"
import { type ServiceStatusLevel, compareLevels } from "../types/service-status"
import {
  type Announcement,
  type Followed,
  announcementsNow,
  canTellNow,
  forgetOld,
  newPeriod,
  rememberSeen,
  rememberTold,
  stationConcerned,
  updateDuring,
  wasJustTold,
} from "./announced"
import { currentDayType } from "./day-type"
import { type SentAlert, recordAlerts } from "./history"
import { type AlertMessage, announcementMessage, severeMessage, upcomingMessage } from "./message"
import { sendStationAlert } from "./notify"
import { type SevereDelays, decideSevere, frequentLines, severeDelaysOn } from "./severe"
import type { StationAlertStore, SubscriptionMemory } from "./store"
import { noticeEvening, upcomingNotice, upcomingWorks } from "./upcoming"

export type CheckSummary = { subscriptions: number; stations: number; pushed: number; dropped: number }

/** An announcement can be read hours later, unlike the state of the trains. */
const ANNOUNCEMENT_TTL_MS = 12 * 60 * 60_000

const levelOf = ({ update }: Announcement): ServiceStatusLevel =>
  update.category !== "disruption" ? "goodService" : update.closures.length > 0 ? "partSuspended" : "minorDelays"

/** One check over every subscription. */
export const runStationAlertsCheck = async (stationAlertStore: StationAlertStore): Promise<CheckSummary> => {
  const subscriptions = await stationAlertStore.readSubscriptions()
  const summary: CheckSummary = { subscriptions: subscriptions.length, stations: 0, pushed: 0, dropped: 0 }
  if (subscriptions.length === 0) return summary
  summary.stations = new Set(subscriptions.flatMap((s) => s.stations.map((c) => c.stationId))).size

  const [snapshot, state, memories] = await Promise.all([
    getServiceStatus(),
    getAnnouncementsState(),
    stationAlertStore.readMemories(),
  ])
  if (!snapshot) return summary

  const nowMs = Date.now()
  const nowNaive = naiveNowMs()
  const dayType = currentDayType(nowNaive)
  const feed = await getActiveFeed()
  const trips = feed ? await loadTripsAround(feed.feedId, nowNaive) : new Map<string, TripData>()
  const frequent = frequentLines(trips.values(), nowNaive)
  const severe = new Map<string, SevereDelays>()
  for (const line of snapshot.lines) {
    const delays = severeDelaysOn(line, frequent.has(line.lineId))
    if (delays) severe.set(line.lineId, delays)
  }
  const announcements = announcementsNow(snapshot.updates, state)?.sort((a, b) => compareLevels(levelOf(b), levelOf(a)))
  const evening = noticeEvening(nowNaive)
  const works = evening ? upcomingWorks(state?.disruptions ?? [], nowNaive) : []

  const alerts: SentAlert[] = []
  for (const { token, provider, locale, stations } of subscriptions) {
    const before: SubscriptionMemory = memories.get(token) ?? {}
    const next: SubscriptionMemory = {}
    let unregistered = false

    const send = async (
      sent: Pick<SentAlert, "stationId" | "push" | "level" | "subject">,
      message: AlertMessage,
      stage: string,
      ttlMs?: number,
    ): Promise<boolean> => {
      const result = await sendStationAlert(token, provider, sent.stationId, message, stage, ttlMs)
      if (result === "unregistered") {
        unregistered = true
        return false
      }
      const isSent = result === "sent"
      alerts.push({ ...sent, provider, locale, message, delivered: isSent })
      if (isSent) {
        summary.pushed += 1
        logger.info(logNames.stationAlerts.pushed, { provider, ...sent })
      }
      return isSent
    }

    const followed = stations.map((choice) => {
      // A line the device chose may have left the catalogue since it registered.
      const chosen = linesInForce(choice.lineIds, choice.stationId)
      const calling = snapshot.lines.filter((l) => l.line.stationIds.includes(choice.stationId)).map((l) => l.lineId)
      const lineIds = chosen ? calling.filter((id) => chosen.includes(id)) : calling
      return { stationId: choice.stationId, dayTypes: choice.dayTypes, lineIds, chosen } satisfies Followed & { chosen: unknown }
    })

    // What Israel Railways announced since the last check. To a new device, what is already up is not news.
    let announced = before.announced
    if (announcements) {
      announced = forgetOld(before.announced ?? {}, nowMs)
      const untold: Announcement[] = []
      for (const a of before.announced ? announcements : []) {
        // One item can hold several changes: the rider hears of the item once, the worst first
        const period = newPeriod(announced, a, nowNaive)
        const stationId = period && stationConcerned(a, period, followed, nowNaive)
        if (!period || !stationId) continue
        const sent = { stationId, push: "announcement", level: levelOf(a), subject: a.update.id }
        const message = announcementMessage(updateDuring(a, period, nowNaive), locale)
        const isTold =
          !unregistered && canTellNow(a, period, nowNaive) && (await send(sent, message, a.update.id, ANNOUNCEMENT_TTL_MS))
        if (isTold) announced = rememberTold(announced, a, nowMs)
        else untold.push(a)
      }
      announced = rememberSeen(announced, announcements, untold, nowMs)
    }
    if (announced) next.announced = announced

    // Tomorrow's works on the lines followed, each once. They go by the day of the works, so today need not be one asked for.
    if (evening) {
      const told = before.evening?.date === evening ? [...before.evening.told] : []
      for (const { stationId, dayTypes, chosen } of followed) {
        while (!unregistered) {
          const untold = works.filter(({ disruption: d }) => ![d.id, ...d.sourceIds].some((id) => told.includes(id)))
          const notice = upcomingNotice(untold, { stationId, dayTypes, lineIds: chosen }, nowNaive)
          if (!notice) break
          const { headline, level, sourceIds } = notice
          if (!wasJustTold(announced ?? {}, sourceIds, nowMs)) {
            const sent = { stationId, push: "upcoming", level, subject: `planned:${headline.id}` }
            const message = upcomingMessage(notice, locale)
            if (!(await send(sent, message, `upcoming-${headline.id}`, notice.at - nowNaive))) break
          }
          told.push(headline.id, ...sourceIds)
        }
      }
      // Kept for the evening, whether or not the works can be read at the next check
      if (told.length > 0) next.evening = { date: evening, told }
    }

    // Severe delays, on the days asked for. The alert lists every line that has them, and comes when one more does.
    const watched = followed.filter((f) => !f.dayTypes || f.dayTypes.includes(dayType))
    const watchedLineIds = new Set(watched.flatMap((f) => f.lineIds))
    const lineIds = [...severe.keys()].filter((id) => watchedLineIds.has(id))
    const { memory, news } = decideSevere(before.severe ?? {}, lineIds, nowMs)
    let { severeStationId } = before
    if (news.length > 0 && !unregistered) {
      // Android replaces an alert only with one of the same station, so they all go by the first one's until it is calm
      const isAnchored = Object.values(memory).some((m) => "toldAt" in m)
      const anchor = isAnchored ? followed.find((f) => f.stationId === before.severeStationId) : undefined
      const { stationId } = anchor ?? watched.find((f) => f.lineIds.some((id) => news.includes(id)))!
      // Lines still to be confirmed wait for their own turn
      const listed = [...news, ...lineIds.filter((id) => "toldAt" in memory[id])]
      const message = severeMessage(
        listed.map((id) => severe.get(id)!),
        locale,
      )
      const sent = { stationId, push: "severe", level: "severeDelays" as const, subject: news.join(",") }
      if (await send(sent, message, "severe")) {
        for (const id of news) memory[id] = { toldAt: nowMs, lastAt: nowMs }
        severeStationId = stationId
      }
    }
    if (Object.keys(memory).length > 0) {
      next.severe = memory
      if (severeStationId) next.severeStationId = severeStationId
    }

    if (unregistered) {
      await stationAlertStore.removeSubscription(token)
      summary.dropped += 1
      logger.info(logNames.stationAlerts.dropped, { provider })
    } else if (JSON.stringify(before) !== JSON.stringify(next)) {
      await stationAlertStore.writeMemory(token, next)
    }
  }

  await recordAlerts(alerts, nowMs)
  return summary
}
