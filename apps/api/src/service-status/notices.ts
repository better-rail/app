/**
 * notices.ts — the record of what Israel Railways told passengers.
 *
 * Its data never says why a train was late or cancelled; only its notices do, in
 * free text. They are kept word for word (notice_history in D1), so a cause can be
 * looked up, or read out of them again, long after they are gone from its site.
 *
 * Two sources: the service updates, which announcements.ts also has a model read
 * for the status, and the messages its timetable search puts on trains. Neither
 * needs a model here, so the record does not depend on ANTHROPIC_API_KEY.
 *
 * One task of the gatherer Durable Object (status-do.ts), on its alarm.
 */
import { applySchema, db } from "../db"
import { fetchAnnouncements } from "./announcements"
import type { AnnouncementItem } from "./extraction"
import type { TimetableCheck } from "./timetable"

export type Notice = {
  source: "updates" | "timetable"
  updateId: string | null
  title: string
  content: string
  titleEn: string | null
  contentEn: string | null
  stationIds: string[]
  trainNumbers: string | null
}

export const noticesOf = (updates: AnnouncementItem[], messages: TimetableCheck["messages"]): Notice[] => [
  ...updates.map((item): Notice => ({
    source: "updates",
    updateId: item.id,
    title: item.he.header,
    content: item.he.content,
    titleEn: item.en?.header || null,
    contentEn: item.en?.content || null,
    stationIds: item.stationIds,
    trainNumbers: null,
  })),
  ...messages
    .filter((m) => m.title || m.message)
    .map((m): Notice => ({
      source: "timetable",
      updateId: null,
      title: m.title,
      content: m.message,
      titleEn: null,
      contentEn: null,
      stationIds: [],
      trainNumbers: m.trainNumbers || null,
    })),
]

/** The Hebrew only: the English is not always there, and coming or going makes no new notice. */
const fingerprintOf = async (notice: Notice): Promise<string> => {
  const text = [notice.source, notice.updateId ?? "", notice.title, notice.content].join("\t")
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("")
}

/** Put down the notices that are new, and that the others are still there. */
export const writeNotices = async (notices: Notice[], now: Date, database = db()): Promise<void> => {
  if (notices.length === 0) return
  await applySchema(database)
  const seenAt = now.toISOString()
  const statements = await Promise.all(
    notices.map(async (n) =>
      database
        .prepare(
          `INSERT INTO notice_history (fingerprint, source, update_id, title, content, title_en, content_en, station_ids,
                                       train_numbers, first_seen_at, last_seen_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT (fingerprint) DO UPDATE SET
             title_en = coalesce(excluded.title_en, title_en),
             content_en = coalesce(excluded.content_en, content_en),
             train_numbers = coalesce(excluded.train_numbers, train_numbers),
             last_seen_at = excluded.last_seen_at`,
        )
        .bind(
          await fingerprintOf(n),
          n.source,
          n.updateId,
          n.title,
          n.content,
          n.titleEn,
          n.contentEn,
          n.stationIds.length > 0 ? JSON.stringify(n.stationIds) : null,
          n.trainNumbers,
          seenAt,
          seenAt,
        ),
    ),
  )
  await database.batch(statements)
}

/** One cycle. The messages are kept also when the updates cannot be fetched, which then fails the cycle. */
export const recordNotices = async (
  timetable: () => Promise<TimetableCheck | null>,
  fetchUpdates = fetchAnnouncements,
): Promise<{ notices: number }> => {
  const messages = noticesOf([], (await timetable())?.messages ?? [])
  await writeNotices(messages, new Date())
  const updates = noticesOf(await fetchUpdates(), [])
  await writeNotices(updates, new Date())
  return { notices: messages.length + updates.length }
}
