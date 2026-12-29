/** The contract of GET /api/v1/train-history, mirrored in the apps. */
export type TrainHistoryDay = {
  /** "2026-12-29" */
  date: string
  /** On arrival where the rider gets off; null when not known, or when it didn't stop there */
  delayMinutes: number | null
  /** It didn't stop where the rider gets on or off */
  cancelled: boolean
}

export type TrainHistory = {
  schemaVersion: 1
  /** When it is due by its usual timetable, "08:57"; null without a recorded day */
  arrivalTime: string | null
  /** The oldest first, up to the last recorded one; empty when there is none */
  days: TrainHistoryDay[]
}
