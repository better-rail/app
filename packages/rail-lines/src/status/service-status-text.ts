/**
 * What the Service Status screens say, as the RN app's i18n keys (`serviceStatus.*`) and their parameters
 * rather than finished text: each app looks the key up in its own string catalogue. Pure, for the tests;
 * the apps format the dates and join the station names in their own language.
 */
import { getRailLine, type LanguageCode } from "../lines"
import type { AffectedTrain, Disruption, LineStatus, LocalizedText, ServiceStatusLevel, TravelAlternative } from "./api"
import type { OpenState } from "./station-hours"

/** An i18n key and the values for its `%{name}` placeholders. Station ids stay ids: the app names them. */
export type Message = { key: string; params?: Record<string, string | number | string[]> }

/** The line's name in `locale`, falling back to what the server sent (Hebrew, else English). */
export const lineName = (lineStatus: Pick<LineStatus, "lineId" | "line">, locale: LanguageCode): string =>
  getRailLine(lineStatus.lineId)?.name[locale] ?? (locale === "he" ? lineStatus.line.name.he : lineStatus.line.name.en)

export const levelLabelKey = (level: ServiceStatusLevel): string => `serviceStatus.levels.${level}`

export const levelDescriptionKey = (level: ServiceStatusLevel): string => `serviceStatus.levelDescriptions.${level}`

/**
 * What is wrong on the line, worst first, each once (shown joined: "Part suspended, Minor delays"), or its
 * level alone. Extra trains are a good-service card; they are not what is wrong with the line.
 */
export const lineLevels = (lineStatus: Pick<LineStatus, "level" | "disruptions">): ServiceStatusLevel[] => {
  const levels = [...new Set(lineStatus.disruptions.map((d) => d.level).filter((level) => level !== "goodService"))]
  return levels.length > 0 ? levels : [lineStatus.level]
}

export const disruptionTitleKey = (disruption: Disruption): string => `serviceStatus.disruptions.${disruption.kind}`

/** One sentence on what the disruption means for the line, when there is a stretch to name. */
export const disruptionSummary = (disruption: Disruption): Message | undefined => {
  const { section } = disruption
  if (!section) return undefined
  if (disruption.kind === "skippedStops") return { key: "serviceStatus.notStoppingAt", params: { stations: section.stationIds } }
  const params = { from: section.fromStationId, to: section.toStationId }
  if (disruption.kind === "suspension" || disruption.kind === "curtailment" || disruption.kind === "cancellations") {
    return { key: "serviceStatus.noServiceBetween", params }
  }
  return { key: "serviceStatus.affectedStretch", params }
}

/** "HH:mm" of a naive wall-clock ISO string from the timetable ("2026-09-10T08:30:00"). */
export const clockTime = (naiveIso: string): string => naiveIso.slice(11, 16)

/** The one-line consequence for a train: late by, cancelled, terminates early, skips stops, added. */
export const trainConsequence = (train: AffectedTrain): Message => {
  switch (train.status) {
    case "cancelled":
      return { key: "serviceStatus.cancelled" }
    case "curtailed":
      return {
        key: "serviceStatus.terminatesAt",
        params: { station: train.actualDestinationStationId ?? train.destinationStationId },
      }
    case "skippingStops":
      return { key: "serviceStatus.skipsStations", params: { stations: train.skippedStationIds ?? [] } }
    case "added":
      return { key: "serviceStatus.addedTrain", params: { time: clockTime(train.departureTime) } }
    default:
      return { key: "serviceStatus.minutesLate", params: { minutes: train.delayMinutes } }
  }
}

/** The text in `locale`, or English, or whatever there is. */
export const localizedText = (text: LocalizedText, locale: LanguageCode): string =>
  text[locale] || text.en || text.he || text.ru || text.ar

/** Why the disruption is happening, when the announcement said. */
export const disruptionReason = (disruption: Disruption, locale: LanguageCode): string | undefined =>
  disruption.reason ? localizedText(disruption.reason, locale) : undefined

/** "Shuttle buses · free of charge": the kind of alternative (`serviceStatus.modes.*`), and whether it is free. */
export const alternativeLabelKeys = (alternative: TravelAlternative): string[] =>
  alternative.free
    ? [`serviceStatus.modes.${alternative.mode}`, "serviceStatus.free"]
    : [`serviceStatus.modes.${alternative.mode}`]

/**
 * When an announced disruption ends, as `serviceStatus.until` with the naive end time (the app formats it as
 * "Sun, 23 Aug 04:00"); nothing when open-ended or unreadable.
 */
export const disruptionUntil = (disruption: Disruption): Message | undefined => {
  const to = disruption.validity?.to
  if (!to || Number.isNaN(new Date(to).getTime())) return undefined
  return { key: "serviceStatus.until", params: { time: to } }
}

/**
 * When an open state changes next: "until 22:30" while open, "opens at 05:00" (today) or "opens Sun 05:00"
 * while closed (`day` is 1 = Sunday … 7 = Saturday, for the app to name); nothing when there is no time to name.
 */
export const openStateDetail = (state: OpenState, today: number): Message | null => {
  if (state.state === "open") return state.until ? { key: "serviceStatus.station.until", params: { time: state.until } } : null
  if (state.state !== "closed" || !state.opensAt) return null
  const { day, time } = state.opensAt
  return day === today
    ? { key: "serviceStatus.station.opensAt", params: { time } }
    : { key: "serviceStatus.station.opensOn", params: { day, time } }
}
