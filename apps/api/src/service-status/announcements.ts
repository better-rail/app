/**
 * announcements.ts — the announcements poll of the service-status gatherer.
 *
 * The old app showed Israel Railways' "railupdates" feed as a list of notices;
 * the status screens want it as disruptions on the map. Every cycle the feed
 * is fetched and fingerprinted; when it changed, the LLM (extraction.ts) reads
 * the whole list again — all at once, so repeated notices about the same works
 * fold into one disruption — and the result is published (state.ts). An
 * unchanged feed costs no model call, and neither does a restart: the stored
 * fingerprint is compared first.
 *
 * The feed's text is often a summary ("temporary changes on the coastal line"), and
 * the update's page has the rest: which stations, which lines, until when. The pages
 * come from the content endpoint its site is built on, by the feed's own ids. The
 * pop-ups of the home page ("PopUpMessages") are read along with them: that is where
 * it tells of an incident while it lasts, which the updates often never mention.
 *
 * The model reads it all twice over: the disruptions for the map (extraction.ts),
 * and every change in passengers' words for the Updates tab (updates.ts).
 *
 * One task of the gatherer Durable Object (status-do.ts), on its alarm.
 */
import { config } from "../config"
import { logNames, logger } from "../logs"
import { isRailApiConfigured, railApiFetch } from "../requests/rail-api"
import { htmlToText } from "../requests/station-info"
import { claudeBinding } from "../runtime"
import { naiveNowMs } from "../siri/correlate"
import { withAddedStops } from "./added-stops"
import { type AnnouncementItem, type Extractor, extractDisruptions, normalizeExtraction } from "./extraction"
import { ANNOUNCEMENTS_MAX_AGE_MS, type AnnouncementExtras, type AnnouncementsState, updatesFingerprintOf } from "./state"
import { type AnnouncedUpdate, type UpdatesExtractor, extractUpdates, normalizeUpdates } from "./updates"

/** Whether there is a model and a rail API to read the updates with. */
export const isAnnouncementsConfigured = () => Boolean(config.anthropicApiKey || claudeBinding()) && isRailApiConfigured()

// --- the feed ------------------------------------------------------------------------

/** One entry of the Israel Railways "railupdates" feed, as the API returns it. */
type RailUpdate = {
  updateId: string
  date: string
  updateHeader: string
  updateContent: string
  updateLink: string | null
  stations: string[]
  linkText: string
  updateType: string
}

type RailUpdatesEnvelope = { result: RailUpdate[] | null }

const fetchUpdates = async (language: "Hebrew" | "English"): Promise<RailUpdate[]> => {
  const response = await railApiFetch(`/common/api/v1/railupdates/?LanguageId=${language}&SystemType=1`, { retries: 2 })
  if (!response.ok) throw new Error(`railupdates ${language}: HTTP ${response.status}`)
  const body = (await response.json()) as RailUpdatesEnvelope
  return body.result ?? []
}

const clean = (text: string): string => text.replace(/\s+/g, " ").trim()

/** One entry of "PopUpMessages", as the API returns it. */
type PopUpMessage = {
  id: number
  title: string | null
  /** HTML */
  messageBody: string | null
  /** Israel wall-clock, "2026-12-30T07:08:07.743" */
  startDate: string | null
  endDate: string | null
}

const popupTime = (value: string | null): string | null => /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/.exec(value ?? "")?.[0] ?? null

const isShown = (item: AnnouncementItem, nowNaiveMs: number): boolean =>
  !item.popup?.to || Date.parse(`${item.popup.to}Z`) > nowNaiveMs

/** The pop-ups shown now. Hebrew only: the other languages have the same entries with no text. */
export const fetchPopups = async (nowNaiveMs = naiveNowMs()): Promise<AnnouncementItem[]> => {
  const path = "/common/api/v1/PopUpMessages?PageTypeId=MainPage&LanguageId=Hebrew&SystemTypeId=Web"
  const response = await railApiFetch(path, { retries: 2 })
  if (!response.ok) throw new Error(`PopUpMessages: HTTP ${response.status}`)
  const { result } = (await response.json()) as { result: PopUpMessage[] | null }
  return (result ?? [])
    .map((popup): AnnouncementItem => {
      return {
        id: `popup-${popup.id}`,
        date: "",
        link: /<a\b[^>]*\bhref\s*=\s*["'](https?:\/\/[^"']+)/i.exec(popup.messageBody ?? "")?.[1].replace(/&amp;/g, "&") ?? null,
        stationIds: [],
        he: { header: clean(htmlToText(popup.title)), content: clean(htmlToText(popup.messageBody)) },
        popup: { from: popupTime(popup.startDate), to: popupTime(popup.endDate) },
      }
    })
    .filter((item) => (item.he.header || item.he.content) && isShown(item, nowNaiveMs))
}

// --- the updates' pages ------------------------------------------------------------------

/** An element of a page: text under one or more of these, HTML or plain. The other kinds (images, videos) have none. */
type PageElement = { title?: string | { text?: string | null } | null; text?: string | null; description?: string | null }

/** The site's content, as far as it is read here. */
type SiteContents = {
  railWeb: {
    contents: {
      contentTypeAlias: string
      updates?: {
        /** The feed's `updateId`. */
        id: string
        updatePage: { isNotPublishedPage?: boolean; elements?: PageElement[] | null } | null
      }[]
    }[]
  }
}

const pageText = (elements: PageElement[]): string =>
  elements
    .flatMap((e) => [typeof e.title === "string" ? e.title : e.title?.text, e.text, e.description])
    .filter((part): part is string => typeof part === "string")
    .map(htmlToText)
    .filter(Boolean)
    .join("\n\n")

/**
 * The text of the updates' pages, by update id. Hebrew only: a page is reused for the next works, and the other
 * languages may still be about the last ones.
 */
export const fetchPages = async (): Promise<Record<string, string>> => {
  const path = "/content/api/RailWeb/GetUmbracoContentsByLanguage?culture=he"
  // Asked for JSON, it answers with the JSON inside a JSON string
  const response = await railApiFetch(path, { retries: 2, headers: { Accept: "text/plain" } })
  if (!response.ok) throw new Error(`GetUmbracoContentsByLanguage: HTTP ${response.status}`)
  const { railWeb } = (await response.json()) as SiteContents
  const updates = railWeb.contents.find((c) => c.contentTypeAlias === "updates")?.updates
  if (!updates) throw new Error("GetUmbracoContentsByLanguage: no updates in the site's content")
  const pages: Record<string, string> = {}
  for (const { id, updatePage } of updates) {
    const text = updatePage && !updatePage.isNotPublishedPage ? pageText(updatePage.elements ?? []) : ""
    if (text) pages[id] = text
  }
  return pages
}

// --- all of it ---------------------------------------------------------------------------

/** The pages come with the whole site's content, over 4 MB of it: not every poll, unless the feed changed. */
const PAGES_MAX_AGE_MS = 30 * 60_000

/** How long a pop-up that gives no end is still there for when they cannot be fetched: it may have been taken down. */
const OPEN_POPUP_MAX_AGE_MS = 60 * 60_000

export type Announcements = { items: AnnouncementItem[]; extras: AnnouncementExtras }

/**
 * Everything announced: the updates with their pages, then the pop-ups. Only the feed has to answer (the pop-ups were
 * gone for months in 2026): what cannot be fetched beside it is stood in for by `last`, so that one failed request
 * does not take anything down and pay for another reading.
 */
export const fetchAnnouncements = async (last?: AnnouncementExtras): Promise<Announcements> => {
  let popupsAt: string | undefined = new Date().toISOString()
  const [updates, popups] = await Promise.all([
    fetchServiceUpdates(),
    fetchPopups().catch((error) => {
      logger.warn(logNames.announcements.popupsFailed, { error })
      popupsAt = last?.popupsAt
      const now = naiveNowMs()
      const isRecent = popupsAt !== undefined && Date.now() - Date.parse(popupsAt) < OPEN_POPUP_MAX_AGE_MS
      return (last?.popups ?? []).filter((item) => (item.popup?.to || isRecent) && isShown(item, now))
    }),
  ])
  const pages = await pagesOf(updates, last)
  const items = [...updates.map((item) => (pages.pages[item.id] ? { ...item, details: pages.pages[item.id] } : item)), ...popups]
  return { items, extras: { ...pages, popups, popupsAt } }
}

type Pages = Omit<AnnouncementExtras, "popups" | "popupsAt">

/**
 * The pages of these updates: the last ones fetched while they are recent and the feed is the same. When they cannot be
 * fetched, an update that changed since goes without: Israel Railways reuses them for the next works, and the page wins
 * over the feed when read.
 */
const pagesOf = async (updates: AnnouncementItem[], last?: AnnouncementExtras): Promise<Pages> => {
  const pagesFor = Object.fromEntries(await Promise.all(updates.map(async (item) => [item.id, await fingerprintOf([item])])))
  const known: Pages = { pages: last?.pages ?? {}, pagesAt: last?.pagesAt ?? null, pagesFor: last?.pagesFor ?? null }
  const unchanged = Object.keys(pagesFor).filter((id) => known.pagesFor?.[id] === pagesFor[id])
  const isSameFeed = unchanged.length === updates.length && unchanged.length === Object.keys(known.pagesFor ?? {}).length
  if (isSameFeed && known.pagesAt && Date.now() - Date.parse(known.pagesAt) < PAGES_MAX_AGE_MS) return known
  try {
    const all = await fetchPages()
    const pages = Object.fromEntries(updates.flatMap(({ id }) => (all[id] ? [[id, all[id]]] : [])))
    return { pages, pagesAt: new Date().toISOString(), pagesFor }
  } catch (error) {
    logger.warn(logNames.announcements.pagesFailed, { error })
    const of = <T>(all: Record<string, T>) => Object.fromEntries(unchanged.flatMap((id) => (id in all ? [[id, all[id]]] : [])))
    return { pages: of(known.pages), pagesAt: known.pagesAt, pagesFor: of(known.pagesFor ?? {}) }
  }
}

/**
 * The updates in both languages, merged by update id. English is optional: the API does not always have it, and when
 * an update is reused for the next works its English can stay about the last ones, which its link gives away.
 */
const fetchServiceUpdates = async (): Promise<AnnouncementItem[]> => {
  const [he, en] = await Promise.all([
    fetchUpdates("Hebrew"),
    fetchUpdates("English").catch((error) => {
      logger.warn(logNames.announcements.fetchFailed, { language: "English", error })
      return [] as RailUpdate[]
    }),
  ])
  const english = new Map(en.map((u) => [u.updateId, u]))
  return he
    .filter((u) => u.updateHeader || u.updateContent)
    .map((u) => {
      const item: AnnouncementItem = {
        id: u.updateId,
        date: u.date,
        link: u.updateLink || null,
        stationIds: (u.stations ?? []).map(String),
        he: { header: clean(u.updateHeader ?? ""), content: clean(u.updateContent ?? "") },
      }
      const e = english.get(u.updateId)
      if (e && (e.updateLink || null) === item.link)
        item.en = { header: clean(e.updateHeader ?? ""), content: clean(e.updateContent ?? "") }
      return item
    })
}

/** Changes when any update's text, page or link changes, whatever the order the API lists them in. */
export const fingerprintOf = async (items: AnnouncementItem[]): Promise<string> => {
  const parts = items
    .map((i) =>
      [i.id, i.he.header, i.he.content, i.link ?? "", i.details ?? "", i.popup?.from ?? "", i.popup?.to ?? ""].join("\t"),
    )
    .sort()
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(parts.join("\n")))
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("")
}

// --- one poll ------------------------------------------------------------------------

export type PollDeps = {
  fetch: (last?: AnnouncementExtras) => Promise<Announcements>
  extract: Extractor
  extractUpdates: UpdatesExtractor
  /** Finds the trains of announced extra stops in the timetable; `previous` are the updates of the last poll. */
  addedStops: (updates: AnnouncedUpdate[], previous?: AnnouncedUpdate[]) => Promise<AnnouncedUpdate[]>
  /** The stored state (the gatherer's storage). */
  previous: () => Promise<AnnouncementsState | null>
  write: (state: AnnouncementsState) => Promise<void>
  nowNaiveMs: () => number
  nowReal: () => Date
}

const defaultDeps: Omit<PollDeps, "previous" | "write"> = {
  fetch: fetchAnnouncements,
  extract: extractDisruptions,
  extractUpdates,
  addedStops: withAddedStops,
  nowNaiveMs: naiveNowMs,
  nowReal: () => new Date(),
}

/**
 * Fetch the feed; when its fingerprint differs from the stored state's, have the model read it
 * and store the result; otherwise just refresh the state's timestamp (and TTL). Each of the two
 * readings is stored when it succeeds, whatever becomes of the other; the failed one then fails
 * the poll, and is the only one the next poll does again. Until it succeeds the last one stands in,
 * for what is still announced and not for longer than ANNOUNCEMENTS_MAX_AGE_MS.
 */
export const pollAnnouncements = async (
  overrides: Pick<PollDeps, "previous" | "write"> & Partial<PollDeps>,
): Promise<AnnouncementsState> => {
  const deps = { ...defaultDeps, ...overrides }
  const previous = await deps.previous()
  const { items, extras } = await deps.fetch(previous?.extras)
  const fingerprint = await fingerprintOf(items)
  const model = config.anthropicModel
  const updatesFingerprint = updatesFingerprintOf(model, fingerprint)
  const fetchedAt = deps.nowReal().toISOString()
  const nowNaiveMs = deps.nowNaiveMs()
  const readByModel = <T extends { sourceIds: string[]; link: string | null }>(read: T[]) =>
    read.map((r) => withOwnLink(r, items))

  const [disruptionsRead, updatesRead] = await Promise.allSettled([
    previous?.fingerprint === fingerprint && previous.model === model
      ? undefined
      : deps.extract(items, nowNaiveMs).then((extraction) => {
          const disruptions = normalizeExtraction({ disruptions: readByModel(extraction.disruptions) }, nowNaiveMs)
          logger.info(logNames.announcements.extracted, {
            items: items.length,
            extracted: extraction.disruptions.length,
            kept: disruptions.length,
            notes: extraction.disruptions.map((d) => `${d.confidence}: ${d.note}`),
          })
          return disruptions
        }),
    previous?.updatesFingerprint === updatesFingerprint
      ? undefined
      : deps.extractUpdates(items, nowNaiveMs).then((extraction) => {
          const tags = new Map(items.map((i) => [i.id, i.stationIds]))
          const updates = normalizeUpdates({ updates: readByModel(extraction.updates) }, nowNaiveMs).map((u) => ({
            ...u,
            taggedStationIds: [...new Set(u.sourceIds.flatMap((id) => tags.get(id) ?? []))],
          }))
          logger.info(logNames.announcements.updatesExtracted, {
            items: items.length,
            extracted: extraction.updates.length,
            kept: updates.length,
            notes: extraction.updates.map((u) => `${u.confidence}: ${u.note}`),
          })
          return updates
        }),
  ])

  if (!previous && disruptionsRead.status === "rejected" && updatesRead.status === "rejected") throw disruptionsRead.reason

  const announcedIds = new Set(items.map((i) => i.id))
  /** Of the last reading, what can still be gone by; without a fingerprint once that is not all of it, to be read again. */
  const standIn = <T extends { sourceIds: string[] }>(last: T[], fingerprint: string | undefined, readAt: string) => {
    const isOld = Date.parse(fetchedAt) - Date.parse(readAt) > ANNOUNCEMENTS_MAX_AGE_MS
    const kept = isOld ? [] : last.filter((d) => d.sourceIds.some((id) => announcedIds.has(id)))
    return { kept, fingerprint: kept.length === last.length ? fingerprint : undefined }
  }

  let disruptions: Omit<AnnouncementsState, "updates" | "updatesFingerprint" | "updatesFetchedAt" | "extras">
  if (disruptionsRead.status === "fulfilled") {
    disruptions = {
      fingerprint,
      fetchedAt,
      extractedAt: disruptionsRead.value || !previous ? fetchedAt : previous.extractedAt,
      model,
      disruptions: disruptionsRead.value ?? previous?.disruptions ?? [],
      items: items.map((i) => ({ id: i.id, header: i.he.header })),
    }
  } else if (previous) {
    const last = standIn(previous.disruptions, previous.fingerprint, previous.fetchedAt)
    const { extractedAt, model, items } = previous
    disruptions = {
      fetchedAt: previous.fetchedAt,
      extractedAt,
      model,
      items,
      disruptions: last.kept,
      fingerprint: last.fingerprint ?? "",
    }
  } else {
    disruptions = { fingerprint: "", fetchedAt, extractedAt: fetchedAt, model, disruptions: [], items: [] }
  }

  let updates: Pick<AnnouncementsState, "updates" | "updatesFingerprint" | "updatesFetchedAt"> = {}
  if (updatesRead.status === "fulfilled") {
    updates = { updates: updatesRead.value ?? previous?.updates, updatesFingerprint, updatesFetchedAt: fetchedAt }
  } else if (previous?.updates) {
    const updatesFetchedAt = previous.updatesFetchedAt ?? previous.fetchedAt
    const last = standIn(previous.updates, previous.updatesFingerprint, updatesFetchedAt)
    updates = { updates: last.kept, updatesFingerprint: last.fingerprint, updatesFetchedAt }
  }

  if (updates.updates) updates.updates = await deps.addedStops(updates.updates, previous?.updates)

  const state: AnnouncementsState = { ...disruptions, ...updates, extras }
  await deps.write(state)
  for (const result of [disruptionsRead, updatesRead]) if (result.status === "rejected") throw result.reason
  return state
}

/** With a link of the items it was read from, whatever the model wrote: it becomes a button in the apps. */
const withOwnLink = <T extends { sourceIds: string[]; link: string | null }>(read: T, items: AnnouncementItem[]): T => {
  if (!read.link) return read
  const links = items.filter((i) => read.sourceIds.includes(i.id)).flatMap((i) => i.link ?? [])
  return links.includes(read.link) ? read : { ...read, link: links[0] ?? null }
}
