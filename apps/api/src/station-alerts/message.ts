/**
 * message.ts — the words of a station alert, in the device's language.
 *
 * The title is the station; the body says what is wrong there (or that it no
 * longer is), the way the station card on the app's status screen puts it. A
 * device that asked about particular lines gets the line named first, so a
 * rider who only cares about one of them knows at a glance.
 */
import { stationNameIn } from "../data/stations"
import { LanguageCode, translate } from "../locales/i18n"
import { railLineById, type RailLineId } from "../status/lines"
import type { LocalizedText } from "../types/service-status"
import type { AlertLocale } from "../types/station-alerts"
import { NIGHT_UNTIL_MINUTES } from "./day-type"
import type { AlertHeadline, StationAlertState } from "./derive"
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

/** What is wrong, without the line. */
const trouble = (state: StationAlertState, stationId: string, locale: AlertLocale): string => {
  const { headline, trains } = state
  const station = stationNameIn(stationId, locale)
  if (headline) {
    const from = headline.section ? stationNameIn(headline.section.fromStationId, locale) : ""
    const to = headline.section ? stationNameIn(headline.section.toStationId, locale) : ""
    const stretch = headline.section && headline.section.fromStationId !== headline.section.toStationId
    if (headline.source === "announcement") {
      const what = announcedWhat(headline, stationId, locale)
      return headline.reason
        ? t("plannedWithReason", locale, { what, reason: localized(headline.reason, locale) })
        : t("planned", locale, { what })
    }
    switch (headline.kind) {
      case "suspension":
        return stretch ? t("noServiceBetween", locale, { from, to }) : t("noServiceAt", locale, { station })
      case "curtailment":
        return stretch ? t("terminatingEarly", locale, { from, to }) : t("terminatingEarlyAt", locale, { station })
      case "cancellations":
        return stretch ? t("cancellationsBetween", locale, { from, to }) : t("cancellationsAt", locale, { station })
      case "skippedStops":
        return t("notStopping", locale, { station })
      default:
        break
    }
  }
  if (trains.cancelled >= 2) return t("cancelledTrains", locale, { count: trains.cancelled })
  if (trains.cancelled === 1) return t("cancelledTrain", locale)
  if (trains.late > 0) {
    const key = state.level === "severeDelays" ? "severeDelays" : "delays"
    return t(key, locale, { minutes: trains.maxDelayMinutes })
  }
  return t("disruption", locale)
}

/**
 * The alert's words. `specificLines` is whether the device asked about particular lines, in which
 * case the line the trouble is on leads the body.
 */
export const alertMessage = (
  push: "disruption" | "cleared",
  state: StationAlertState,
  stationId: string,
  locale: AlertLocale,
  specificLines: boolean,
): AlertMessage => {
  const title = stationNameIn(stationId, locale)
  if (push === "cleared") return { title, body: t("resumed", locale) }

  let body = trouble(state, stationId, locale)
  const lineId = state.headline?.lineId ?? (state.trains.lineIds.length === 1 ? state.trains.lineIds[0] : undefined)
  const line = specificLines && lineId ? lineNameIn(lineId, locale) : undefined
  if (line) body = t("onLine", locale, { line, text: body })
  return { title, body }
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
