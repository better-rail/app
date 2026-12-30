/**
 * message.ts — the words of an alert, in the device's language.
 */
import catalogue from "../../../../packages/catalogue/lines.json"
import { stationNameIn } from "../data/stations"
import { LanguageCode, translate } from "../locales/i18n"
import type { LocalizedText, ServiceUpdate } from "../types/service-status"
import type { AlertLocale } from "../types/station-alerts"
import { NIGHT_UNTIL_MINUTES } from "./day-type"
import type { SevereDelays } from "./severe"
import type { AlertHeadline, UpcomingNotice } from "./upcoming"

export type AlertMessage = { title: string; body: string }

const lineNames = new Map<string, LocalizedText>(catalogue.lines.map((line) => [line.id, line.name]))

const localized = (text: LocalizedText, locale: AlertLocale): string => text[locale] || text.en || text.he

const lineNameIn = (lineId: string, locale: AlertLocale): string => {
  const name = lineNames.get(lineId)
  return name ? localized(name, locale) : ""
}

const t = (key: string, locale: AlertLocale, options?: Record<string, string | number>): string =>
  translate(`stationAlerts.${key}`, locale as LanguageCode, options)

/** Longer lists get cut off on the lock screen. */
const MAX_LINES_LISTED = 3

/** Every line in severe trouble, a row each: the alert takes the place of the one before it. */
export const severeMessage = (lines: SevereDelays[], locale: AlertLocale): AlertMessage => {
  const rows = lines.slice(0, MAX_LINES_LISTED).map(({ lineId, cancelled, maxDelayMinutes }) => {
    const parts = [
      ...(maxDelayMinutes > 0 ? [t("lateUpTo", locale, { minutes: maxDelayMinutes })] : []),
      ...(cancelled > 0 ? [t("cancelledCount", locale, { count: cancelled })] : []),
    ]
    return t("onLine", locale, { line: lineNameIn(lineId, locale), text: parts.join(locale === "ar" ? "، " : ", ") })
  })
  if (lines.length > rows.length) rows.push(t("moreLines", locale, { count: lines.length - rows.length }))
  return { title: t("severeTitle", locale), body: rows.join("\n") }
}

/** The days of a change still to come. A period that ends before the morning service ends the day before. */
const datesOf = ({ from, to }: ServiceUpdate["validity"], locale: AlertLocale): string | undefined => {
  if (from === null) return undefined
  const format = (options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat(locale, { ...options, timeZone: "UTC" })
  const first = Date.parse(`${from.slice(0, 10)}T00:00:00Z`)
  const day = format({ day: "numeric", month: "long" })
  if (to === null) return t("fromDate", locale, { date: day.format(first) })
  const last = Date.parse(`${to}Z`) - NIGHT_UNTIL_MINUTES * 60_000
  return last < first + 86_400_000
    ? format({ weekday: "long", day: "numeric", month: "long" }).format(first)
    : day.formatRange(first, last)
}

/** The announcement's title leaves its dates out, and they matter as long as it has not begun. */
export const announcementMessage = (update: ServiceUpdate, locale: AlertLocale): AlertMessage => {
  const text = localized(update.summary, locale)
  const dates = update.status === "upcoming" ? datesOf(update.validity, locale) : undefined
  return { title: localized(update.title, locale), body: dates ? t("dated", locale, { dates, text }) : text }
}

/** What announced works do on the line: no trains on a stretch, or trains passing stations by. */
const announcedWhat = ({ kind, section }: AlertHeadline, locale: AlertLocale): string => {
  const from = stationNameIn(section.fromStationId, locale)
  if (kind === "skippedStops") {
    const station = section.stationIds.map((id) => stationNameIn(id, locale)).join(locale === "ar" ? "، " : ", ")
    return t("notStopping", locale, { station })
  }
  if (section.fromStationId === section.toStationId) return t("noServiceAt", locale, { station: from })
  return t("noServiceBetween", locale, { from, to: stationNameIn(section.toStationId, locale) })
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
export const upcomingMessage = (notice: UpcomingNotice, locale: AlertLocale): AlertMessage => {
  const { headline } = notice
  const what = announcedWhat(headline, locale)
  const day = upcomingDay(notice, locale)
  const body = headline.reason
    ? t("upcomingWithReason", locale, { day, what, reason: localized(headline.reason, locale) })
    : t("upcoming", locale, { day, what })
  return { title: lineNameIn(headline.lineId, locale), body }
}
