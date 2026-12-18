# Better Rail Web

The better-rail.co.il website and the web version of the Better Rail timetable, built with
[TanStack Start](https://tanstack.com/start) (React 19, TanStack Router + Query, Tailwind v4) and deployed to Cloudflare Workers.

## What's here

- **Trip planner & timetable** — `/`, `/routes/<from>/<to>`. Server-rendered for SEO, then
  live-updating (60s polling) in the browser. Hebrew at the root, English under `/en`.
- **Buses from the destination station** — under the last station of a trip's details: the rider's starred bus lines
  with their next departures, and a panel with every line by stop and a search. Loaded in the browser only, through a
  server function over the API's `/stations/:id/buses` (`src/lib/api/station-buses.ts`, `src/lib/buses.ts`); the starred
  lines are kept in localStorage. Unlike the apps, nothing in it links to another app.
- **Marketing / legal pages** ported from the old static site — `/about`, `/press`, `/contact`, `/terms`,
  `/image-attributions`, `/israel-railways-lawsuit`, `/privacy-policy` (+ `/en/privacy-policy`), `/thank-you`.
  `public/gtfs-siri-issues.html` is kept as a standalone document.
- **SEO** — per-page titles/descriptions, canonical + hreflang, Open Graph/Twitter cards, JSON-LD
  (`BreadcrumbList`, `FAQPage`, `TrainTrip` lists, `TrainStation`), a sitemap index at `/sitemap.xml` covering every
  ordered station pair (~4.7k route pages × 2 languages), and CDN cache headers per route.
- **Link previews** — a route page's Open Graph image is rendered on demand at `/og/routes/<from>/<to>.jpg`: the origin
  station's photo captioned with the route, or with the departure/arrival times of the journey a shared link selects
  (`?trip=`). `src/lib/og/hero.ts` lays the picture out as SVG; `src/lib/og/render.ts` rasterises it on the Worker with
  resvg (WebAssembly) and jpeg-js, reading the photo through the assets binding. The page's title/description follow
  the same rule (`src/lib/route-seo.ts`).

Better Rail Live, notifications, widgets and the tip jar are intentionally not part of the web app.

## Development

```bash
bun install           # from the repo root
bun run web:dev       # http://localhost:3000
bun run web:test      # unit tests (bun test)
bun run web:compile   # tsc --noEmit
bun run web:build     # production build (Cloudflare Workers adapter)
```

`bun run preview` (in `apps/web`) serves the production build in a local workerd, which is the closest thing to the deployed
Worker: edge caching and the `_headers` rules are active there but not in `dev`.

Timetable data comes from the Better Rail server (`https://api.better-rail.co.il`) through a server function
(`src/lib/api/find-routes.ts`), so the browser never talks to the API directly. A branch preview calls the API preview
of the same branch when there is one (`src/lib/api/api-base.ts`). Override the base URL with `RAIL_API_BASE` when
pointing at a staging server. Locally the Worker runs in workerd, which does not see the shell's
environment: put the variable in `apps/web/.dev.vars` (gitignored), or run with `CLOUDFLARE_INCLUDE_PROCESS_ENV=true`.

### Station data & photos

Stations and their photos live in the shared `@better-rail/stations` workspace package. The web copies
(`public/stations/*.webp` + `public/stations/og/*.jpg`) are generated with `sharp` before every `dev` and `build`, are
gitignored, and only re-render when a source photo changed. Run `bun run build:images` to refresh them by hand.

## Layout

```
src/
  routes/            file-based routes ({-$locale} = optional /en prefix, _site = Hebrew-only pages, sitemaps)
  components/        planner, routes (cards, details, actions), stations, layout
  lib/api/           timetable server function, response normalisation, query options
  lib/               time (Israel wall-clock helpers), format, seo, sitemap, storage, calendar
  data/stations.ts   slugs, lookups, hubs & popular routes on top of @better-rail/stations
  i18n/              he/en dictionaries + locale helpers
public/              static assets (fonts, images, press logos, generated station photos)
```

## Deployment

The site is a single Cloudflare Worker (`wrangler.jsonc`, name `web`): `@cloudflare/vite-plugin` bundles the
TanStack Start server entry as the Worker and uploads `dist/client` as its static assets. `src/server.ts` wraps the default
handler to add the security headers to server-rendered responses and to cache them at the edge (Cache API) according to
each route's `CDN-Cache-Control` header (`s-maxage` fresh, then `stale-while-revalidate` served stale while a background
render refreshes it). `public/_headers` covers static assets only.

Builds run on [Workers Builds](https://developers.cloudflare.com/workers/ci-cd/builds/) from the GitHub repo:

| Setting                              | Value                                                                        |
| ------------------------------------ | ---------------------------------------------------------------------------- |
| Root directory                       | `apps/web`                                                                   |
| Build command                        | `bun run build`                                                              |
| Deploy command                       | `bunx wrangler deploy`                                                       |
| Non-production branch deploy command | `npx wrangler preview`                                                       |
| Build variable                       | `BUN_VERSION` = `1.3.9` (the image's default Bun is older than our lockfile) |
| Build watch paths (include)          | `apps/web/*` (pushes that don't touch this folder skip the build)            |

Pushes to the production branch (`main`) deploy production. With **Builds for Preview branches** enabled (Settings →
Builds → Previews Base), every other branch gets a preview at `https://<branch>-web.<account>.workers.dev`, and
Cloudflare comments the URL on the pull request. The Cache API is inert on `workers.dev` hosts, so previews always
render fresh.

A preview searches the API preview of its own branch (`https://<branch>-api.<account>.workers.dev`) when that exists,
and production otherwise: the API is only built for branches that touch `apps/api`, and its build finishes a few minutes
after the web one, so a fresh preview may call production for its first minute or two. The same holds on the URL of a
single deployment (`https://<deployment id>-web.<account>.workers.dev`): the build stamps the branch it was made from,
and the API preview is looked up by that name. Builds of a branch other than `main` add the
`global_fetch_strictly_public` compatibility flag (`vite.config.ts`), without which a Worker cannot fetch another Worker
of the account on `workers.dev`.

Manual deploy from a machine that has run `bunx wrangler login`: `bun run deploy`.
