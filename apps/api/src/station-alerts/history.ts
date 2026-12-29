import { applySchema, db } from "../db"
import { logNames, logger } from "../logs"
import type { ServiceStatusLevel } from "../types/service-status"
import type { AlertLocale, AlertProvider } from "../types/station-alerts"
import type { AlertMessage } from "./message"

export type SentAlert = {
  stationId: string
  push: string
  level: ServiceStatusLevel
  subject: string
  provider: AlertProvider
  locale: AlertLocale
  message: AlertMessage
  delivered: boolean
}

type Row = Omit<SentAlert, "delivered"> & { devices: number; failed: number }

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

/** Delivery has already happened, so a logging failure must never trigger a retry. */
export const recordAlerts = async (alerts: SentAlert[], sentAt: number): Promise<void> => {
  if (alerts.length === 0) return
  try {
    const database = db()
    // GTFS ingestion may not have installed the new schema yet.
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
