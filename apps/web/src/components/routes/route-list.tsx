import { Fragment, useCallback, useId, useMemo, ViewTransition, type ReactNode } from "react"
import { useNavigate, useRouter } from "@tanstack/react-router"
import { Flag, Moon } from "lucide-react"
import { useLocale, useT } from "@/i18n"
import type { AlternativeStations, RouteItem } from "@/lib/api/types"
import { isRouteInThePast } from "@/lib/api/route-format"
import { alternativeHeader, alternativeStationLabels, groupRouteList } from "@/lib/api/alternative-routes"
import type { NaiveTime } from "@/lib/time"
import { useLocaleParam } from "../locale-link"
import { RouteCard } from "./route-card"

const ROUTES_PATH = "/{-$locale}/routes/$from/$to"

/** Where the list marks the arrival time asked for: after the trip that makes it, or before them all when none does. */
export interface ArriveByLine {
  time: string
  afterId: string | null
}

export function RouteList({
  routes,
  from,
  to,
  date,
  time,
  arrive,
  arriveBy,
  selectedId,
  now,
  day,
}: {
  routes: RouteItem[]
  from: string
  to: string
  /** The page's own `date`, `time` and `arrive` search params, which every card's link carries along */
  date?: string
  time?: string
  arrive?: string
  arriveBy?: ArriveByLine
  selectedId?: string
  now: NaiveTime
  /** Set on the appended days, so a card's link says which day's trip it selects */
  day?: string
}) {
  const router = useRouter()
  const locale = useLocaleParam()
  const language = useLocale()
  const navigate = useNavigate({ from: ROUTES_PATH })

  // Each card links to this page with itself as the trip. Built here, once per list rather than per card per
  // render: the links depend on the day and the requested time, not on which trip is selected, so picking one
  // leaves them as they are. The open station's trips at night are picked on this page too, beside the asked ones;
  // their details then run between their own stations.
  const hrefs = useMemo(() => {
    const params = { locale, from, to }
    return new Map(
      routes.map((route) => {
        const location = router.buildLocation({
          to: ROUTES_PATH,
          params,
          search: { date, time, arrive, trip: route.id, day },
        })
        return [route.id, router.history.createHref(location.publicHref)]
      }),
    )
  }, [router, locale, from, to, date, time, arrive, day, routes])

  const onSelect = useCallback(
    (route: RouteItem, selected: boolean) =>
      navigate({ search: (prev) => ({ ...prev, trip: route.id, day }), replace: selected, resetScroll: false }),
    [navigate, day],
  )

  const entries = useMemo(() => groupRouteList(routes), [routes])

  const renderRoute = (route: RouteItem, alternative?: { headerId: string; departure?: string; arrival?: string }) => (
    <Fragment key={route.id}>
      <ViewTransition default="route-card">
        <li>
          <RouteCard
            route={route}
            href={hrefs.get(route.id) ?? ""}
            selected={route.id === selectedId}
            isPast={isRouteInThePast(route, now)}
            onSelect={onSelect}
            describedBy={alternative?.headerId}
            departureStation={alternative?.departure}
            arrivalStation={alternative?.arrival}
          />
        </li>
      </ViewTransition>
      {arriveBy?.afterId === route.id && <ArriveByMarker time={arriveBy.time} />}
    </Fragment>
  )

  return (
    <ol data-day={day} className="flex flex-col gap-3">
      {arriveBy?.afterId === null && <ArriveByMarker time={arriveBy.time} />}
      {/* Animates only in a React transition — the page's deferred slow-trains filter; see `routes.$from.$to.tsx`. */}
      {entries.map((entry) => {
        if (entry.kind === "route") return renderRoute(entry.route)
        const asked = { originId: from, destinationId: to }
        const labels = alternativeStationLabels(language, asked, entry.stations)
        return (
          <ViewTransition key={`alternative-${entry.routes[0].id}`} default="route-card">
            <li>
              <AlternativeGroup stations={entry.stations} asked={asked}>
                {(headerId) => entry.routes.map((route) => renderRoute(route, { headerId, ...labels }))}
              </AlternativeGroup>
            </li>
          </ViewTransition>
        )
      })}
    </ol>
  )
}

/**
 * A run of the open station's trips at night, in one box headed with the station they leave from or get to, so they
 * are never taken for trains at the station the rider picked. Each card inside points its description at the header.
 */
function AlternativeGroup({
  stations,
  asked,
  children,
}: {
  stations: AlternativeStations
  asked: { originId: string; destinationId: string }
  children: (headerId: string) => ReactNode
}) {
  const locale = useLocale()
  const id = useId()
  const titleId = `${id}-title`
  const headerId = `${id}-header`
  const { title, subtitle } = alternativeHeader(locale, asked, stations)

  // A solid banner in the buttons' blue, so the station it names is the first thing seen in the box: as a line of
  // text it went unnoticed. The frame in the same blue makes banner and cards one unit; its 2px plus 4px of padding
  // keeps the cards within 6px of the regular ones' edges, so the times still line up, and the banner's 21px lines its
  // text up with theirs. The subtitle's 95% white is as faint as it gets and still passes AA on the blue.
  return (
    <section
      data-alternative-group
      aria-labelledby={titleId}
      className="flex flex-col rounded-[16px] border-2 border-brand-fill bg-brand-soft"
    >
      <div id={headerId} className="relative overflow-hidden rounded-t-[14px] bg-brand-fill px-[21px] py-3 text-white">
        {/* Only a crescent of a big moon shows, tucked into the end corner and opening toward the text: the banner
            clips the rest. It sits far enough into the corner to clear the English title and subtitle at phone width,
            and is drawn first, so a longer title would still paint over it. */}
        <Moon
          className="pointer-events-none absolute -end-[42px] -top-[52px] size-[104px] rotate-45 fill-current opacity-20 ltr:-rotate-45 ltr:-scale-x-100"
          aria-hidden="true"
        />
        <h3 id={titleId} className="relative text-[18px] font-bold leading-6">
          {title}
        </h3>
        <p className="relative mt-0.5 text-[14px] leading-[19px] text-white/95">{subtitle}</p>
      </div>
      <ul className="flex flex-col gap-2 px-1 py-2">{children(headerId)}</ul>
    </section>
  )
}

/** The arrival time asked for, drawn across the list: the trips above it get there in time, the ones below don't. */
function ArriveByMarker({ time }: { time: string }) {
  const t = useT()
  const label = t("routes.arriveBy", { time })
  return (
    <ViewTransition default="route-card">
      <li
        data-arrive-by
        role="separator"
        aria-label={label}
        className="-my-0.5 flex items-center gap-2.5 text-[13px] font-semibold text-brand-text"
      >
        <span className="h-0 flex-1 border-t-[1.5px] border-dashed border-brand/50" />
        <span className="flex items-center gap-1.5">
          <Flag className="size-3.5" aria-hidden="true" />
          <span className="tabular">{label}</span>
        </span>
        <span className="h-0 flex-1 border-t-[1.5px] border-dashed border-brand/50" />
      </li>
    </ViewTransition>
  )
}
