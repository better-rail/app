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

/** Saturday's trains start once Shabbat is over, which the announcements' windows have at 16:00: "מוצאי שבת". */
const isSaturdayEvening = (iso: string): boolean =>
  new Date(`${iso}Z`).getUTCDay() === 6 && iso.slice(11, 16) >= SATURDAY_EVENING_FROM

const SATURDAY_EVENING_FROM = "16:00"

/** Up to 04:00 an end is the end of the day before, as in the apps. */
const SERVICE_DAY_END_MS = 4 * 60 * 60_000

/** The days of a change still to come. A period that ends before the morning service ends the day before. */
const datesOf = ({ from, to }: ServiceUpdate["validity"], locale: AlertLocale): string | undefined => {
  if (from === null) return undefined
  const format = (options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat(locale, { ...options, timeZone: "UTC" })
  const first = Date.parse(`${from.slice(0, 10)}T00:00:00Z`)
  const day = format({ day: "numeric", month: "long" })
  if (to === null) return t("fromDate", locale, { date: day.format(first) })
  const last = Date.parse(`${to}Z`) - SERVICE_DAY_END_MS - 1
  if (last >= first + 86_400_000) return day.formatRange(first, last)
  return format({ weekday: "long", day: "numeric", month: "long" })
    .formatToParts(first)
    .map(({ type, value }) => (type === "weekday" && isSaturdayEvening(from) ? t("saturdayEvening", locale) : value))
    .join("")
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
 * The day the works reach the rider, with the hours when they do not take up the whole of it and Israel Railways gave
 * them. The day goes by its name, not "tomorrow": the notice may only be read the next morning.
 */
const upcomingDay = ({ at, window }: UpcomingNotice, locale: AlertLocale): string => {
  const dateOf = (ms: number) => new Date(ms).toISOString().slice(0, 10)
  const startsThen = Date.parse(`${window.from}Z`) === at
  const isEvening = startsThen && isSaturdayEvening(window.from)
  const day = isEvening
    ? t("saturdayEvening", locale)
    : new Intl.DateTimeFormat(locale, { weekday: "long", timeZone: "UTC" }).format(at)
  const from = startsThen && isHourGiven(window.from, window.fromTimeGiven) ? window.from.slice(11, 16) : undefined
  const isOvernight =
    window.toTimeGiven === true &&
    window.to !== null &&
    window.to.startsWith(dateOf(at + 86_400_000)) &&
    Date.parse(`${window.to}Z`) % 86_400_000 <= NIGHT_UNTIL_MINUTES * 60_000
  // Of a whole day, "until 04:00" would read as that morning's
  const endsThen = window.to?.startsWith(dateOf(at)) || (isOvernight && (from !== undefined || isEvening))
  const to = window.to && endsThen && isHourGiven(window.to, window.toTimeGiven) ? window.to.slice(11, 16) : undefined
  if (from && to) return t("dayFromTo", locale, { day, from, to })
  if (from) return t("dayFrom", locale, { day, from })
  if (to) return t("dayUntil", locale, { day, to })
  return day
}

/**
 * What was read before the hours were told apart as given does not say. Those that stand for a whole day (from the first
 * trains, until 23:59) and for Saturday evening are then taken not to be.
 */
const isHourGiven = (iso: string, given: boolean | undefined): boolean => {
  if (given !== undefined) return given
  const hour = iso.slice(11, 16)
  return hour !== FIRST_TRAINS && hour < "23:30" && !(isSaturdayEvening(iso) && hour === SATURDAY_EVENING_FROM)
}

const FIRST_TRAINS = "04:30"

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
