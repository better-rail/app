/**
 * watcher.ts — the station alerts check.
 *
 * Every cycle it takes the service status the app's screens show and, for every
 * subscribed station, judges it the way the station card does (derive.ts); a
 * change worth telling goes out as a push (notify.ts). In the evening, works
 * planned for the next day go out ahead of time (upcoming.ts). What each device was
 * told is kept beside the subscriptions (store.ts), so a restart neither
 * repeats nor forgets.
 *
 * One task of the alerts Durable Object (alerts/alerts-do.ts), on its alarm.
 * Like ride tracking it is opt-in (STATION_ALERTS_ENABLED — see config.ts):
 * it pages real riders.
 */
import { logNames, logger } from "../logs"
import { getAnnouncementsState } from "../service-status/state"
import { naiveNowMs } from "../siri/correlate"
import { getStationDepartures } from "../status/departures"
import { linesInForce } from "../status/lines"
import { getServiceStatus } from "../status/service-status"
import type { StationDepartures } from "../types/station-departures"
import { currentDayType } from "./day-type"
import {
  type AlertMemory,
  type AlertPush,
  type StationAlertState,
  decideAlert,
  deriveStationAlertState,
  standingMemory,
  trainsOf,
} from "./derive"
import { type SentAlert, recordAlerts } from "./history"
import { alertMessage, upcomingMessage } from "./message"
import { sendStationAlert, sendUpcomingNotice } from "./notify"
import type { StationAlertStore } from "./store"
import { noticeEvening, rememberNotice, upcomingNotice, upcomingWorks, wasForetold } from "./upcoming"

export type CheckSummary = { subscriptions: number; stations: number; pushed: number; dropped: number }

const subjectOf = (push: AlertPush, signature: string): string =>
  push.type === "trains"
    ? trainsOf(push)
        .map((t) => t.trainNumber)
        .join(",")
    : signature

/** One check over every subscription. */
export const runStationAlertsCheck = async (stationAlertStore: StationAlertStore): Promise<CheckSummary> => {
  const subscriptions = await stationAlertStore.readSubscriptions()
  const summary: CheckSummary = { subscriptions: subscriptions.length, stations: 0, pushed: 0, dropped: 0 }
  if (subscriptions.length === 0) return summary

  const [snapshot, memories] = await Promise.all([getServiceStatus(), stationAlertStore.readMemories()])
  if (!snapshot) return summary

  // The next trains of every subscribed station, once each (the derivation caches the day's trips).
  const stationIds = [...new Set(subscriptions.flatMap((s) => s.stations.map((c) => c.stationId)))]
  summary.stations = stationIds.length
  const departures = new Map<string, StationDepartures | null>()
  for (const stationId of stationIds) {
    try {
      departures.set(stationId, await getStationDepartures(stationId))
    } catch (error) {
      logger.warn(logNames.stationDepartures.failed, { stationId, error })
      departures.set(stationId, null)
    }
  }

  const nowMs = Date.now()
  const nowNaive = naiveNowMs()
  const dayType = currentDayType(nowNaive)
  const evening = noticeEvening(nowNaive)
  const works = evening ? upcomingWorks((await getAnnouncementsState())?.disruptions ?? [], nowNaive) : []

  const alerts: SentAlert[] = []
  for (const subscription of subscriptions) {
    const { token, provider, locale } = subscription
    const memory = memories.get(token) ?? {}
    const next: Record<string, AlertMemory> = {}
    let changed = false
    let unregistered = false

    const stations = subscription.stations.map((choice) => {
      // A line the device chose may have left the catalogue since it registered.
      const lineIds = linesInForce(choice.lineIds, choice.stationId)
      const watched = !choice.dayTypes || choice.dayTypes.includes(dayType)
      const state: StationAlertState | undefined = watched
        ? deriveStationAlertState({
            snapshot,
            departures: departures.get(choice.stationId) ?? null,
            stationId: choice.stationId,
            lineIds,
            nowNaiveMs: nowNaive,
          })
        : undefined
      return { choice, lineIds, state }
    })

    for (const { choice, lineIds, state } of stations) {
      let before = memory[choice.stationId]

      // Tomorrow's works, once an evening. They go by the day of the works, so today need not be a day asked for.
      if (evening && works.length > 0 && !unregistered && before?.upcoming?.evening !== evening) {
        const notice = upcomingNotice(works, { ...choice, lineIds }, nowNaive)
        if (notice) {
          const message = upcomingMessage(notice, choice.stationId, locale, lineIds !== null)
          const result = await sendUpcomingNotice(token, provider, choice.stationId, message, notice.at - nowNaive)
          const signature = `planned:${notice.headline.id}`
          const sent = { stationId: choice.stationId, push: "upcoming", level: notice.level }
          if (result !== "unregistered") {
            alerts.push({ ...sent, subject: signature, provider, locale, message, delivered: result === "sent" })
          }
          if (result === "sent") {
            before = { ...before, upcoming: rememberNotice(before, notice, evening, nowNaive) }
            changed = true
            summary.pushed += 1
            logger.info(logNames.stationAlerts.pushed, {
              provider,
              ...sent,
              kind: "planned",
              signature,
            })
          } else if (result === "unregistered") {
            unregistered = true
          }
        }
      }

      // Outside the days asked for: nothing is said, and what was said stands until the station is watched again.
      if (!state) {
        next[choice.stationId] = standingMemory(before)
        if (JSON.stringify(before ?? {}) !== JSON.stringify(next[choice.stationId])) changed = true
        continue
      }
      const others = stations
        .filter((s) => s.choice.stationId !== choice.stationId)
        .map((s) => ({ memory: next[s.choice.stationId] ?? memory[s.choice.stationId] ?? {}, state: s.state }))
      const decision = decideAlert(before, state, nowMs, others)
      next[choice.stationId] = decision.memory
      if (JSON.stringify(before ?? {}) !== JSON.stringify(decision.memory)) changed = true
      if (!decision.push || unregistered) continue
      // Told of the evening before: their start is not news.
      if (decision.push.type === "disruption" && wasForetold(before, state, nowNaive)) continue

      const message = alertMessage(decision.push, state, choice.stationId, locale, lineIds !== null)
      const result = await sendStationAlert(token, provider, choice.stationId, message, decision.push)
      if (result === "unregistered") {
        unregistered = true
        continue
      }
      const sent = { stationId: choice.stationId, push: decision.push.type, level: state.level }
      const subject = subjectOf(decision.push, state.signature)
      alerts.push({ ...sent, subject, provider, locale, message, delivered: result === "sent" })
      if (result === "sent") {
        summary.pushed += 1
        logger.info(logNames.stationAlerts.pushed, { provider, ...sent, kind: state.kind, signature: subject })
      } else {
        next[choice.stationId] = before ?? {}
      }
    }

    if (unregistered) {
      await stationAlertStore.removeSubscription(token)
      summary.dropped += 1
      logger.info(logNames.stationAlerts.dropped, { provider })
    } else if (changed || Object.keys(memory).length !== Object.keys(next).length) {
      await stationAlertStore.writeMemory(token, next)
    }
  }

  await recordAlerts(alerts, nowMs)
  return summary
}
