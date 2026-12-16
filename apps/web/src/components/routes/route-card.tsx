import { memo, type MouseEvent } from "react"
import type { RouteItem } from "@/lib/api/types"
import { formatClock } from "@/lib/time"
import { formatDuration } from "@/lib/format"
import { useLocale, useT } from "@/i18n"
import { cn } from "@/lib/cn"
import { BetterToWaitBadge, CancelledBadge, DelayBadge, ShortRouteBadge, SlowTrainBadge, useChangesText } from "./route-badges"

/**
 * A plain anchor rather than the router's `Link`, and memoised: a day lists a couple of hundred of these, and a
 * `Link` apiece meant every one of them re-rendered, rebuilt its location and preloaded the route on hover for
 * each trip picked. The href comes ready-made from the list, and a plain click hands the trip back to it.
 */
export const RouteCard = memo(function RouteCard({
  route,
  href,
  selected,
  isPast,
  onSelect,
  describedBy,
  departureStation,
  arrivalStation,
}: {
  route: RouteItem
  href: string
  selected: boolean
  isPast: boolean
  onSelect: (route: RouteItem, selected: boolean) => void
  /** The header of the box an alternative trip sits in, which says the station it runs from or to */
  describedBy?: string
  /** An alternative trip's open station, named above the departure time when it leaves from one */
  departureStation?: string
  /** An alternative trip's open station, named above the arrival time when it gets to one */
  arrivalStation?: string
}) {
  const t = useT()
  const locale = useLocale()
  const changesText = useChangesText()
  const changes = route.trains.length - 1

  // Modified and non-primary clicks are the browser's (a new tab, say), as they would be on any link.
  const handleClick = (event: MouseEvent<HTMLAnchorElement>) => {
    if (event.defaultPrevented || event.button !== 0) return
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    onSelect(route, selected)
  }

  return (
    <a
      href={href}
      onClick={handleClick}
      aria-current={selected ? "true" : undefined}
      aria-describedby={describedBy}
      data-past={(isPast && !selected) || undefined}
      data-route-id={route.id}
      data-departure={route.departureTime}
      className={cn(
        "group relative block rounded-card border bg-surface px-4 py-3 shadow-card transition-[box-shadow,border-color,transform] duration-200 ease-out-expo hover:shadow-card-hover active:scale-[0.985]",
        selected ? "border-brand ring-2 ring-brand/25" : "border-line/60 hover:border-line-strong",
        route.isCancelled && "border-danger/40",
      )}
    >
      {/* The greyed-out times are all that marks a trip gone by; this says it out loud. */}
      {isPast && <span className="sr-only">{t("a11y.departed")}, </span>}
      {/* A grid rather than three columns, so a label naming an alternative trip's station can run past its time
          toward the duration and be cut short just before it. Spans and offsets keep the layout of the columns it
          replaced: each time a little above the dashed line, the changes or badges beside its lower half. */}
      <div className="grid grid-cols-[64px_minmax(0,1fr)_minmax(0,max-content)_minmax(0,1fr)_64px] gap-y-1">
        <TimeLabel
          label={t("routes.departure")}
          stationPrefix={t("routes.departureFromStation")}
          station={departureStation}
          align="start"
        />
        <Time time={formatClock(route.departureTime)} cancelled={route.isCancelled} align="start" />

        <span className="col-3 row-1 px-2 text-center text-[15px] font-semibold text-text-2 group-data-past:text-muted">
          {formatDuration(route.durationMs, locale)}
        </span>
        <div className="col-[2/5] row-2 mx-3 flex h-1 items-center gap-1" aria-hidden="true">
          <span className="h-[3px] flex-1 rounded-full bg-[repeating-linear-gradient(90deg,var(--color-line-strong)_0_6px,transparent_6px_11px)]" />
          {changes > 0 && <span className="size-2 rounded-full border-2 border-line-strong bg-surface" />}
          <span className="h-[3px] flex-1 rounded-full bg-[repeating-linear-gradient(90deg,var(--color-line-strong)_0_6px,transparent_6px_11px)]" />
        </div>
        <div className="col-[2/5] row-3 mx-3 flex min-w-0 justify-center text-center">
          <RouteIndicators route={route} changesText={changesText(changes)} />
        </div>

        <TimeLabel
          label={t("routes.arrival")}
          stationPrefix={t("routes.arrivalAtStation")}
          station={arrivalStation}
          align="end"
        />
        <Time time={formatClock(route.arrivalTime)} cancelled={route.isCancelled} align="end" />
      </div>
    </a>
  )
})

/** "Departure" or "Arrival" above a time, or, on an alternative trip's changed side, the station it really uses. */
function TimeLabel({
  label,
  stationPrefix,
  station,
  align,
}: {
  label: string
  stationPrefix: string
  station?: string
  align: "start" | "end"
}) {
  return (
    <span
      className={cn(
        "row-1 mb-0.5 flex min-w-0 self-end whitespace-nowrap text-[12px] font-medium leading-[14px] text-muted",
        align === "start" ? "col-[1/3]" : "col-[4/6] justify-end",
      )}
    >
      {station ? (
        <>
          {/* `pre` keeps the space before the name, which a flex row would drop */}
          <span className="shrink-0 whitespace-pre">{`${stationPrefix} `}</span>
          <span className="min-w-0 truncate text-warning-text">{station}</span>
        </>
      ) : (
        label
      )}
    </span>
  )
}

function Time({ time, cancelled, align }: { time: string; cancelled: boolean; align: "start" | "end" }) {
  return (
    <span
      className={cn(
        "tabular row-[2/4] -mt-[3px] self-start text-[24px] font-bold leading-none tracking-tight",
        align === "start" ? "col-1 justify-self-start" : "col-5 justify-self-end",
        cancelled ? "line-through opacity-60" : "group-data-past:text-muted",
      )}
      dir="ltr"
    >
      {time}
    </span>
  )
}

function RouteIndicators({ route, changesText }: { route: RouteItem; changesText: string }) {
  if (route.isCancelled) return <CancelledBadge />
  const badges = []
  // A later train arrives sooner: say so instead of anything else about the route
  if (route.overtakenBy) badges.push(<BetterToWaitBadge key="wait" />)
  else if (route.isMuchLonger) badges.push(<SlowTrainBadge key="slow" />)
  else if (route.isMuchShorter) badges.push(<ShortRouteBadge key="short" />)
  const delay = Math.max(route.delay, route.arrivalDelay)
  if (delay > 0) badges.push(<DelayBadge key="delay" minutes={delay} />)
  if (badges.length === 0) return <span className="text-[13.5px] text-muted">{changesText}</span>
  return <div className="flex flex-wrap items-center justify-center gap-1.5">{badges}</div>
}
