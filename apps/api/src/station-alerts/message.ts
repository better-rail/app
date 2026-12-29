/**
 * message.ts — the words of a station alert, in the device's language.
 *
 * The title is the station; the body names the trains that are cancelled or late
 * by their time and destination, as a rider knows them, or says where the line is
 * closed (or that it no longer is). A device that asked about particular lines
 * gets the line named before a closure, so a rider who only cares about one of
 * them knows at a glance; a train's destination says that already.
 */
import { stationNameIn } from "../data/stations"
import { LanguageCode, translate } from "../locales/i18n"
import { railLineById, type RailLineId } from "../status/lines"
import { type LocalizedText, MINOR_DELAY_MINUTES } from "../types/service-status"
import type { AlertLocale } from "../types/station-alerts"
import { NIGHT_UNTIL_MINUTES } from "./day-type"
import type { AlertHeadline, AlertPush, AlertTrain, StationAlertState } from "./derive"
import type { UpcomingNotice } from "./upcoming"

export type AlertMessage = { title: string; body: string }

/** The catalogue names lines in Hebrew and English; the other languages get English. */
const lineNameIn = (lineId: string, locale: AlertLocale): string | undefined => {
  const line = railLineById.get(lineId as RailLineId)
  if (!line) return undefined
  return locale === "he" ? line.name.he : line.name.en
}

const localized = (text: LocalizedText, locale: AlertLocale): string => text[locale] || text.en || text.he

const t = (key: string, locale: AlertLocale, options?: Record<string, string | number>): string =>
  translate(`stationAlerts.${key}`, locale as LanguageCode, options)

/** What announced works do at the station: no trains on a stretch, or trains passing it by. */
const announcedWhat = (headline: AlertHeadline, stationId: string, locale: AlertLocale): string => {
  const { section } = headline
  const station = stationNameIn(stationId, locale)
  if (headline.kind === "skippedStops") return t("notStopping", locale, { station })
  if (!section || section.fromStationId === section.toStationId) return t("noServiceAt", locale, { station })
  return t("noServiceBetween", locale, {
    from: stationNameIn(section.fromStationId, locale),
    to: stationNameIn(section.toStationId, locale),
  })
}

/** What a closure is, without the line. */
const closure = (headline: AlertHeadline, stationId: string, locale: AlertLocale): string => {
  if (headline.source === "announcement") {
    const what = announcedWhat(headline, stationId, locale)
    return headline.reason
      ? t("plannedWithReason", locale, { what, reason: localized(headline.reason, locale) })
      : t("planned", locale, { what })
  }
  const station = stationNameIn(stationId, locale)
  const early = headline.kind === "curtailment"
  if (!headline.section || headline.section.fromStationId === headline.section.toStationId) {
    return t(early ? "terminatingEarlyAt" : "noServiceAt", locale, { station })
  }
  return t(early ? "terminatingEarly" : "noServiceBetween", locale, {
    from: stationNameIn(headline.section.fromStationId, locale),
    to: stationNameIn(headline.section.toStationId, locale),
  })
}

/** Cancelled trains up to this many get a sentence each. */
const MAX_TRAIN_SENTENCES = 2
/** The most trains listed together: more would be cut off on the lock screen. */
const MAX_TRAINS_LISTED = 4

const trainWords = (train: AlertTrain, locale: AlertLocale) => ({
  time: train.time.slice(11, 16),
  destination: stationNameIn(train.destinationStationId, locale),
})

const cancelledTrains = (trains: AlertTrain[], locale: AlertLocale): string[] => {
  if (trains.length <= MAX_TRAIN_SENTENCES) {
    return trains.map((train) =>
      t(train.partlyCancelled ? "trainNotFromHere" : "trainCancelled", locale, trainWords(train, locale)),
    )
  }
  const listed = trains.slice(0, MAX_TRAINS_LISTED).map((train) => t("trainInList", locale, trainWords(train, locale)))
  if (trains.length > listed.length) listed.push("…")
  return [t("trainsCancelled", locale, { count: trains.length, trains: listed.join(", ") })]
}

/**
 * The alert's words. `specificLines` is whether the device asked about particular lines, in which
 * case the line the trouble is on leads the body.
 */
export const alertMessage = (
  push: AlertPush,
  state: StationAlertState,
  stationId: string,
  locale: AlertLocale,
  specificLines: boolean,
): AlertMessage => {
  const title = stationNameIn(stationId, locale)
  const onLine = (text: string, lineId: string | undefined): string => {
    const line = specificLines && lineId ? lineNameIn(lineId, locale) : undefined
    return line ? t("onLine", locale, { line, text }) : text
  }
  if (push.type === "trains") {
    const { cancelled, running, late, severeDelays } = push
    const back = running.map((train) =>
      t(train.delayMinutes >= MINOR_DELAY_MINUTES ? "trainRunningLate" : "trainRunning", locale, {
        ...trainWords(train, locale),
        minutes: train.delayMinutes,
      }),
    )
    const delays = severeDelays
      ? [
          onLine(
            t("severeDelays", locale, { minutes: severeDelays.maxDelayMinutes }),
            severeDelays.lineIds.length === 1 ? severeDelays.lineIds[0] : undefined,
          ),
        ]
      : late.map((train) => t("trainLate", locale, { ...trainWords(train, locale), minutes: train.delayMinutes }))
    return { title, body: [...cancelledTrains(cancelled, locale), ...back, ...delays].join("\n") }
  }
  if (push.type === "cleared" || !state.headline) return { title, body: t("resumed", locale) }
  return { title, body: onLine(closure(state.headline, stationId, locale), state.headline.lineId) }
}

/**
 * The day the works reach the rider, with the hours when they do not take up the whole of it. The
 * day goes by its name, not "tomorrow": the notice may only be read the next morning.
 */
const upcomingDay = ({ at, window }: UpcomingNotice, locale: AlertLocale): string => {
  const date = new Date(at).toISOString().slice(0, 10)
  const day = new Intl.DateTimeFormat(locale, { weekday: "long", timeZone: "UTC" }).format(at)
  const isMidService = (at % 86_400_000) / 60_000 !== NIGHT_UNTIL_MINUTES
  const from = window.from.startsWith(date) && isMidService ? window.from.slice(11, 16) : undefined
  const end = window.to?.startsWith(date) ? window.to.slice(11, 16) : undefined
  // "Until 23:59" is the whole day
  const to = end && end < "23:30" ? end : undefined
  if (from && to) return t("dayFromTo", locale, { day, from, to })
  if (from) return t("dayFrom", locale, { day, from })
  if (to) return t("dayUntil", locale, { day, to })
  return day
}

/** The words of the evening-before notice (upcoming.ts). */
export const upcomingMessage = (
  notice: UpcomingNotice,
  stationId: string,
  locale: AlertLocale,
  specificLines: boolean,
): AlertMessage => {
  const { headline } = notice
  const what = announcedWhat(headline, stationId, locale)
  const day = upcomingDay(notice, locale)
  const text = headline.reason
    ? t("upcomingWithReason", locale, { day, what, reason: localized(headline.reason, locale) })
    : t("upcoming", locale, { day, what })
  const line = specificLines ? lineNameIn(headline.lineId, locale) : undefined
  return { title: stationNameIn(stationId, locale), body: line ? t("onLine", locale, { line, text }) : text }
}
