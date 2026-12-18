import { useEffect, useId, useMemo, useRef, useState } from "react"
import { useQuery } from "@tanstack/react-query"
import { Bus, ChevronLeft, ChevronRight, Search, Star, X } from "lucide-react"
import type { Train } from "@/lib/api/types"
import { BUSES_REFETCH_INTERVAL_MS, stationBusesQueryOptions } from "@/lib/api/station-buses"
import {
  askTime,
  badgeColors,
  inlineBuses,
  myLines,
  searchBuses,
  stopSections,
  toggleSaved,
  type BusChip,
  type BusLine,
  type BusStop,
  type SavedBusLine,
  type StationBuses,
} from "@/lib/buses"
import { formatClock, naiveNow, toIsoWithOffset } from "@/lib/time"
import { stationNameById } from "@/data/stations"
import { useSavedBusLines } from "@/hooks/use-stored"
import { trackEvent } from "@/lib/analytics"
import { useLocale, useT } from "@/i18n"
import { cn } from "@/lib/cn"

/** A bus time (a real instant) on Israel's clock, as the timetable's times read. */
const clock = (ms: number) => formatClock(naiveNow(new Date(ms)))

/**
 * The buses leaving the station the journey ends at, under its row in the route details: a small tray in the change
 * block's colours, its bus node on the timeline's rule. Until the rider chose lines it only offers to choose; then it
 * lists theirs, two to a row, each with its number and next departure. It opens a panel with every line, where the
 * star on a line keeps it. The native apps have the same element (iOS `RouteBusesBlock`); unlike theirs, nothing here
 * opens another app.
 */
export function RouteBuses({ train }: { train: Train }) {
  const t = useT()
  const locale = useLocale()
  const stationId = train.destinationStationId
  const [saved, setSaved] = useSavedBusLines(stationId)
  const [open, setOpen] = useState(false)

  // The buses the rider can catch: from when the train gets there, with its delay. Known only in the browser, whose
  // clock decides whether that is worth asking about, so the server render has no tray.
  const arrival = Date.parse(toIsoWithOffset(train.arrivalTime)) + train.delay * 60_000
  const [time, setTime] = useState<number | null>(null)
  useEffect(() => {
    const update = () => setTime(askTime(arrival, Date.now()))
    update()
    const interval = setInterval(update, 60_000)
    return () => clearInterval(interval)
  }, [arrival])

  const query = useQuery({
    ...stationBusesQueryOptions({ stationId, time: time ?? 0, locale }),
    enabled: time !== null,
    refetchInterval: BUSES_REFETCH_INTERVAL_MS,
  })
  const buses = time === null ? null : (query.data ?? null)
  const state = inlineBuses(buses, saved)
  if (state.kind === "hidden" || time === null) return null

  const around = clock(buses?.time ?? Math.max(time, Date.now()))
  const Chevron = locale === "he" ? ChevronLeft : ChevronRight
  const toggle = (line: BusLine) => {
    const next = toggleSaved(saved, line)
    setSaved(next)
    trackEvent(next.length > saved.length ? "bus_line_saved" : "bus_line_removed", { line: line.line })
  }

  return (
    <>
      {/*
        On the timeline's columns: the tray starts so its node sits on the rule (the station card's padding, clock
        and gap come to 68px, and the rule runs down the middle of the 22px column after them), and what it says
        starts where the station's name does.
      */}
      <button
        type="button"
        onClick={() => {
          trackEvent("buses_sheet_opened")
          setOpen(true)
        }}
        aria-haspopup="dialog"
        aria-label={state.kind === "lines" ? t("buses.title") : undefined}
        className="-mt-1 ms-[59px] flex max-w-[calc(100%_-_59px)] items-center gap-[9px] self-start rounded-[20px] bg-secondary-soft py-1.5 pe-2.5 ps-1.5 text-start transition-opacity hover:opacity-85 active:opacity-70"
      >
        <span
          aria-hidden="true"
          className="inline-flex size-7 shrink-0 items-center justify-center rounded-full bg-secondary text-white"
        >
          <Bus className="size-[15px]" />
        </span>
        <span className="min-w-0">
          {state.kind === "prompt" && <span className="text-[14.5px] font-medium">{t("buses.choose")}</span>}
          {state.kind === "lines" && (
            <span className="grid grid-cols-[auto_auto] justify-start gap-x-4 gap-y-1.5">
              {state.chips.map((chip) => (
                <Chip key={chip.id} chip={chip} />
              ))}
            </span>
          )}
          {state.kind === "noDepartures" && (
            <span className="text-[13.5px] text-text-2">{t("buses.noDepartures", { time: around })}</span>
          )}
        </span>
        <Chevron aria-hidden="true" className="size-4 shrink-0 text-dim" />
      </button>

      {open && (
        <BusesDialog
          buses={buses}
          isLoading={query.isPending}
          stationName={stationNameById(stationId, locale)}
          around={around}
          saved={saved}
          onToggle={toggle}
          onClose={() => setOpen(false)}
        />
      )}
    </>
  )
}

/** A bus line's number on its operator's brand colour. Every badge is one width, so what follows lines up. */
function LineBadge({ line, color, small }: { line: string; color: string | null | undefined; small?: boolean }) {
  const t = useT()
  const colors = badgeColors(color)
  return (
    <span
      // A long number ("142א") is set smaller rather than widening the badge
      className={cn(
        "tabular inline-flex shrink-0 items-center justify-center rounded-md font-bold leading-none ring-1 ring-inset ring-black/10 dark:ring-white/15",
        small ? "h-[21px] w-[38px]" : "h-[26px] w-[46px]",
        small ? (line.length > 3 ? "text-[11px]" : "text-[13px]") : line.length > 3 ? "text-[13px]" : "text-[16px]",
        !colors && "bg-[#555555] text-white dark:bg-[#8e8e93]",
      )}
      style={colors ? { backgroundColor: colors.background, color: colors.text } : undefined}
    >
      <span className="sr-only">{t("buses.line", { line })}</span>
      <span aria-hidden="true">{line}</span>
    </span>
  )
}

/** One of the rider's lines in the tray: only the number and the next departure. */
function Chip({ chip }: { chip: BusChip }) {
  return (
    <span className="flex items-center gap-1.5">
      <LineBadge line={chip.line} color={chip.color} small />
      <span className="tabular text-[14.5px] font-semibold" dir="ltr">
        {clock(chip.time)}
      </span>
    </span>
  )
}

/**
 * Every line leaving the station's stops around the train's arrival: the rider's own first, then all of them by stop,
 * with a search. A native modal `<dialog>`: the browser keeps focus inside it, closes it on Escape and hides the page
 * behind it from assistive technology. A sheet from the bottom edge on a phone, a centred panel on a wider screen.
 */
function BusesDialog({
  buses,
  isLoading,
  stationName,
  around,
  saved,
  onToggle,
  onClose,
}: {
  buses: StationBuses | null
  isLoading: boolean
  stationName: string
  around: string
  saved: SavedBusLine[]
  onToggle: (line: BusLine) => void
  onClose: () => void
}) {
  const t = useT()
  const ref = useRef<HTMLDialogElement>(null)
  const titleRef = useRef<HTMLHeadingElement>(null)
  const titleId = useId()
  const [query, setQuery] = useState("")
  const searching = query.trim() !== ""

  useEffect(() => {
    const dialog = ref.current
    if (dialog && !dialog.open) dialog.showModal()
    // The browser would put focus on the first control, the close button, and draw its focus ring round it as the
    // panel opens. The title takes it instead: read out by a screen reader, with Tab going on to the controls.
    titleRef.current?.focus({ preventScroll: true })
    // The page behind stays put while the panel scrolls
    const previous = document.body.style.overflow
    document.body.style.overflow = "hidden"
    return () => {
      document.body.style.overflow = previous
    }
  }, [])

  const savedIds = useMemo(() => new Set(saved.map((line) => line.id)), [saved])
  const stops = useMemo(() => new Map((buses?.stops ?? []).map((stop) => [stop.code, stop])), [buses])
  const mine = useMemo(() => myLines(buses, saved), [buses, saved])
  const sections = useMemo(() => (buses ? stopSections(searchBuses(buses, query)) : []), [buses, query])

  return (
    <dialog
      ref={ref}
      aria-labelledby={titleId}
      onClose={onClose}
      // A click on the backdrop lands on the dialog itself; one inside lands on its content
      onClick={(event) => {
        if (event.target === event.currentTarget) event.currentTarget.close()
      }}
      className="animate-sheet-up m-0 mt-auto outline-none h-[88dvh] max-h-none w-full max-w-none rounded-t-[24px] bg-surface p-0 text-text shadow-pop backdrop:bg-overlay sm:animate-pop sm:m-auto sm:h-[min(80dvh,44rem)] sm:w-[30rem] sm:rounded-[24px]"
    >
      <div className="flex h-full flex-col">
        <header className="shrink-0 px-4 pb-3 pt-4 sm:px-5">
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <h2 ref={titleRef} id={titleId} tabIndex={-1} className="text-[22px] font-bold leading-tight outline-none">
                {t("buses.title")}
              </h2>
              <p className="mt-0.5 text-[14.5px] text-muted">
                {stationName} · {t("buses.around", { time: around })}
              </p>
            </div>
            <button
              type="button"
              onClick={() => ref.current?.close()}
              className="icon-btn -me-2 -mt-1.5 shrink-0"
              aria-label={t("nav.close")}
            >
              <X className="size-5" />
            </button>
          </div>
          <label className="relative mt-3 block">
            <span className="sr-only">{t("buses.search")}</span>
            <Search
              aria-hidden="true"
              className="pointer-events-none absolute start-3 top-1/2 size-[18px] -translate-y-1/2 text-dim"
            />
            <input
              type="search"
              inputMode="search"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder={t("buses.search")}
              className="h-11 w-full rounded-xl bg-surface-2 pe-3 ps-10 text-[16px] outline-none ring-brand placeholder:text-dim focus-visible:ring-2"
            />
          </label>
        </header>

        <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 pb-[max(env(safe-area-inset-bottom),20px)] sm:px-5">
          {/* A search looks through every line, the rider's among them */}
          {!searching && (
            <section>
              <SectionTitle>{t("buses.myLines")}</SectionTitle>
              {saved.length === 0 ? (
                <MyLinesSlot />
              ) : (
                <LineList>
                  {mine.map((line) => (
                    <LineRow
                      key={line.id}
                      line={line}
                      stopName={stops.get(line.stopCode)?.name}
                      saved
                      loaded={buses !== null}
                      onToggle={() => onToggle(line)}
                    />
                  ))}
                </LineList>
              )}
            </section>
          )}

          {buses === null ? (
            <Message>{t(isLoading ? "buses.loading" : "buses.unavailable")}</Message>
          ) : sections.length === 0 ? (
            <Message>{t(searching ? "buses.noResults" : "buses.noBuses")}</Message>
          ) : (
            <section aria-live={searching ? "polite" : undefined}>
              {!searching && <SectionTitle>{t("buses.allLines")}</SectionTitle>}
              {sections.map(({ stop, lines }) => (
                <div key={stop.code} className="mb-4">
                  <StopHeader stop={stop} />
                  <LineList>
                    {lines.map((line) => (
                      <LineRow key={line.id} line={line} saved={savedIds.has(line.id)} loaded onToggle={() => onToggle(line)} />
                    ))}
                  </LineList>
                </div>
              ))}
            </section>
          )}
        </div>
      </div>
    </dialog>
  )
}

/**
 * Where the rider's lines will be, before they chose any: an empty line row, dashed, whose star sits where the rows'
 * stars are and fills now and then, which shows the tap better than a sentence explains it.
 */
function MyLinesSlot() {
  const t = useT()
  return (
    <div className="mb-2 flex items-center gap-3 rounded-xl border border-dashed border-line-strong py-2 pe-1 ps-3">
      <span
        aria-hidden="true"
        className="inline-flex h-[26px] w-[46px] shrink-0 items-center justify-center rounded-md border border-dashed border-line-strong text-dim"
      >
        <Bus className="size-4" />
      </span>
      <p className="min-w-0 flex-1 text-[14.5px] leading-snug text-text-2">{t("buses.myLinesHint")}</p>
      <span aria-hidden="true" className="inline-flex size-10 shrink-0 items-center justify-center">
        <Star className="animate-star-hint size-5 text-warning" />
      </span>
    </div>
  )
}

function SectionTitle({ children }: { children: string }) {
  return <h3 className="px-1 pb-1.5 pt-2 text-[15px] font-semibold text-muted">{children}</h3>
}

function LineList({ children }: { children: React.ReactNode }) {
  return <ul className="mb-2 divide-y divide-line/70 overflow-hidden rounded-xl bg-surface-2">{children}</ul>
}

function Message({ children }: { children: string }) {
  return (
    <p className="py-8 text-center text-[15.5px] text-muted" role="status">
      {children}
    </p>
  )
}

/** The stop's name, how far it is from the train station and the number on its sign. */
function StopHeader({ stop }: { stop: BusStop }) {
  const t = useT()
  const code = t("buses.stopCode", { code: stop.code })
  const details = [
    stop.distance === null ? null : t("buses.distance", { meters: stop.distance }),
    stop.name ? code : null,
  ].filter(Boolean)
  return (
    <div className="px-1 pb-1.5 pt-1">
      <p className="text-[15.5px] font-semibold">{stop.name || code}</p>
      {details.length > 0 && <p className="text-[13.5px] text-muted">{details.join(" · ")}</p>}
    </div>
  )
}

/**
 * A line: its number, where it goes, who runs it, its next departures, and the star that keeps it among the rider's
 * lines. `stopName` is named under the destination for the rider's own lines, which mix stops.
 */
function LineRow({
  line,
  stopName,
  saved,
  loaded,
  onToggle,
}: {
  line: BusLine
  stopName?: string
  saved: boolean
  /** The answer is in, so a line without departures has none soon */
  loaded: boolean
  onToggle: () => void
}) {
  const t = useT()
  // Where it goes; a line the rail API names no destination for is known by its operator
  const title = line.destination || line.operator || t("buses.line", { line: line.line })
  const subtitle = [line.destination ? line.operator : null, stopName].filter(Boolean).join(" · ")
  const [next, ...later] = line.departures
  return (
    <li className="flex items-center gap-3 py-2 pe-1 ps-3">
      <LineBadge line={line.line} color={line.color} />
      <div className="min-w-0 flex-1 leading-snug">
        <p className="text-[15.5px] font-medium">{title}</p>
        {subtitle && <p className="text-[13px] text-muted">{subtitle}</p>}
      </div>
      {next ? (
        <div className="flex shrink-0 flex-col items-end leading-tight">
          <span className="flex items-center gap-1.5">
            {/* The bus is on the road: the time follows its position */}
            {next.live && (
              <span className="size-[7px] rounded-full bg-success">
                <span className="sr-only">{t("buses.live")}</span>
              </span>
            )}
            <span className="tabular text-[16.5px] font-bold" dir="ltr">
              {clock(next.time)}
            </span>
          </span>
          {later.length > 0 && (
            <span className="tabular text-[12.5px] text-muted" dir="ltr">
              {later
                .slice(0, 2)
                .map((departure) => clock(departure.time))
                .join(" · ")}
            </span>
          )}
        </div>
      ) : (
        loaded && <span className="max-w-24 shrink-0 text-end text-[13px] text-muted">{t("buses.noUpcoming")}</span>
      )}
      <button
        type="button"
        onClick={onToggle}
        aria-pressed={saved}
        aria-label={t(saved ? "buses.removeLine" : "buses.addLine", { line: line.line })}
        className="icon-btn size-10 shrink-0"
      >
        <Star className={cn("size-5", saved ? "fill-warning text-warning" : "text-dim")} />
      </button>
    </li>
  )
}
