/**
 * notices.ts — the record of what Israel Railways told passengers.
 *
 * Its data never says why a train was late or cancelled; only its notices do, in
 * free text. They are kept word for word (notice_history in D1), so a cause can be
 * looked up, or read out of them again, long after they are gone from its site.
 *
 * Three sources: the service updates with their pages, the pop-ups of its site's
 * home page (announcements.ts also has a model read both for the status), and the
 * messages its timetable search puts on trains. None needs a model here, so the
 * record does not depend on Claude.
 *
 * Beside them, what the apps' Updates tab made of the first two (update_history):
 * the changes as Claude worded and placed them, to check against the original.
 *
 * One task of the gatherer Durable Object (status-do.ts), on its alarm.
 */
import { applySchema, db } from "../db"
import { naiveNowMs } from "../siri/correlate"
import type { ServiceUpdate } from "../types/service-status"
import type { AnnouncementItem } from "./extraction"
import { type AnnouncementsState, areOfOneFeed } from "./state"
import type { TimetableCheck } from "./timetable"
import { updatesAt } from "./updates"

export type Notice = {
  source: "updates" | "popup" | "timetable"
  updateId: string | null
  title: string
  content: string
  titleEn: string | null
  contentEn: string | null
  stationIds: string[]
  trainNumbers: string | null
}

export const noticesOf = (updates: AnnouncementItem[], messages: TimetableCheck["messages"]): Notice[] => [
  ...updates.map(
    (item): Notice => ({
      source: item.popup ? "popup" : "updates",
      updateId: item.id,
      title: item.he.header,
      // The feed often says only that there are changes, and the page which
      content: [item.he.content, item.details].filter(Boolean).join("\n\n"),
      titleEn: item.en?.header || null,
      contentEn: item.en?.content || null,
      stationIds: item.stationIds,
      trainNumbers: null,
    }),
  ),
  ...messages
    .filter((m) => m.title || m.message)
    .map(
      (m): Notice => ({
        source: "timetable",
        updateId: null,
        title: m.title,
        content: m.message,
        titleEn: null,
        contentEn: null,
        stationIds: [],
        trainNumbers: m.trainNumbers || null,
      }),
    ),
]

const sha256 = async (text: string): Promise<string> => {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("")
}

/** The Hebrew only: the English is not always there, and coming or going makes no new notice. */
const fingerprintOf = (notice: Notice): Promise<string> =>
  sha256([notice.source, notice.updateId ?? "", notice.title, notice.content].join("\t"))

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

/** A change as the apps have it, and the announcements it was read from. */
type ShownUpdate = ServiceUpdate & { noticeIds: string[] }

/** What the Updates tab shows at `nowNaiveMs`, put together as the status response is. */
export const shownUpdates = (state: AnnouncementsState | null, nowNaiveMs: number): ShownUpdate[] => {
  if (!state?.updates) return []
  const sources = new Map(state.updates.map((u) => [u.id, u.sourceIds]))
  return updatesAt(state.updates, state.disruptions, nowNaiveMs, areOfOneFeed(state)).map((u) => ({
    ...u,
    noticeIds: sources.get(u.id) ?? [],
  }))
}

/** Put down the changes that are new or shown otherwise than before, and that the others are still there. */
const writeShownUpdates = async (updates: ShownUpdate[], now: Date, database = db()): Promise<void> => {
  if (updates.length === 0) return
  await applySchema(database)
  const seenAt = now.toISOString()
  const statements = await Promise.all(
    updates.map(async (u) => {
      const row = [
        u.id,
        JSON.stringify(u.noticeIds),
        u.category,
        JSON.stringify(u.title),
        u.reason ? JSON.stringify(u.reason) : null,
        JSON.stringify(u.summary),
        JSON.stringify(u.details),
        JSON.stringify(u.lineIds),
        JSON.stringify(u.closures),
        JSON.stringify(u.closedStationIds),
        u.validity.from,
        u.validity.to,
        u.link ?? null,
      ]
      return database
        .prepare(
          `INSERT INTO update_history (fingerprint, update_id, notice_ids, category, title, reason, summary, details, line_ids,
                                       closures, closed_station_ids, valid_from, valid_to, link, first_seen_at, last_seen_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT (fingerprint) DO UPDATE SET last_seen_at = excluded.last_seen_at`,
        )
        .bind(await sha256(JSON.stringify(row)), ...row, seenAt, seenAt)
    }),
  )
  await database.batch(statements)
}

/**
 * One cycle. The messages, and what the apps show, are kept also when the updates cannot be fetched, which then fails the
 * cycle.
 */
export const recordNotices = async (
  timetable: () => Promise<TimetableCheck | null>,
  announcements: () => Promise<AnnouncementsState | null>,
  fetchUpdates: () => Promise<AnnouncementItem[]>,
): Promise<{ notices: number; shown: number }> => {
  const messages = noticesOf([], (await timetable())?.messages ?? [])
  await writeNotices(messages, new Date())
  const shown = shownUpdates(await announcements(), naiveNowMs())
  await writeShownUpdates(shown, new Date())
  const updates = noticesOf(await fetchUpdates(), [])
  await writeNotices(updates, new Date())
  return { notices: messages.length + updates.length, shown: shown.length }
}
