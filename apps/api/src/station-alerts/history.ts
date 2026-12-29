/**
 * history.ts — the record of what was sent, to judge the alerts by (alert_history in db/schema.sql).
 *
 * A row per wording per station per check, with how many devices it went to: nothing says which.
 */
import { applySchema, db } from "../db"
import { logNames, logger } from "../logs"
import type { ServiceStatusLevel } from "../types/service-status"
import type { AlertLocale, AlertProvider } from "../types/station-alerts"
import type { AlertMessage } from "./message"

export type SentAlert = {
  stationId: string
  /** disruption / trains / cleared / upcoming */
  push: string
  level: ServiceStatusLevel
  /** What it was about: the state's signature, or the numbers of the trains. */
  subject: string
  provider: AlertProvider
  locale: AlertLocale
  message: AlertMessage
  delivered: boolean
}

type Row = Omit<SentAlert, "delivered"> & { devices: number; failed: number }

/** Alerts alike but for the device, counted. */
export const groupAlerts = (alerts: SentAlert[]): Row[] => {
  const rows = new Map<string, Row>()
  for (const { delivered, ...alert } of alerts) {
    const key = JSON.stringify([alert.stationId, alert.push, alert.subject, alert.provider, alert.locale, alert.message])
    const row = rows.get(key) ?? { ...alert, devices: 0, failed: 0 }
    row[delivered ? "devices" : "failed"] += 1
    rows.set(key, row)
  }
  return [...rows.values()]
}

let schemaApplied = false

/** Record a check's alerts. They have gone out by now, so a failure here is only logged. */
export const recordAlerts = async (alerts: SentAlert[], sentAt: number): Promise<void> => {
  if (alerts.length === 0) return
  try {
    const database = db()
    // Otherwise the table would only appear with the next new GTFS feed (ingest/load.ts)
    if (!schemaApplied) {
      await applySchema(database)
      schemaApplied = true
    }
    const insert = database.prepare(
      `INSERT INTO alert_history (sent_at, station_id, push, level, subject, provider, locale, title, body, devices, failed)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    const at = new Date(sentAt).toISOString()
    await database.batch(
      groupAlerts(alerts).map((row) =>
        insert.bind(
          at,
          row.stationId,
          row.push,
          row.level,
          row.subject,
          row.provider,
          row.locale,
          row.message.title,
          row.message.body,
          row.devices,
          row.failed,
        ),
      ),
    )
  } catch (error) {
    logger.error(logNames.stationAlerts.recordFailed, { error })
  }
}
