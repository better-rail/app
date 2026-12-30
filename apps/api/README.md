# Better Rail API

The Better Rail backend as one Cloudflare Worker: the timetable (`/api/v1/rail-api/*`), live ride tracking
(`/api/v1/ride/*`), fares (`/api/v1/fares`) and the MOT SIRI realtime pipeline. It replaces the Bun/Express server that
ran on Railway together with its SIRI poller service, two cron jobs, Postgres and redis. Every path, status code and
payload is unchanged: the mobile app, the iOS/watch widgets, the Android widget and the web app only ever needed the base
URL, `https://api.better-rail.co.il/api/v1`.

Built with [Elysia](https://elysiajs.com) (Cloudflare adapter), D1, KV, Durable Objects and a Container, deployed with
Wrangler. TypeScript runs directly; there is no build step.

## What runs where

| Before (Railway)                                           | Now (Cloudflare)                                                                                       |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Express web service                                        | The Worker (`src/app.ts`, Elysia)                                                                      |
| Postgres (GTFS timetable, learned platforms)               | D1 (`src/db/schema.sql`, same tables)                                                                  |
| redis `rides:*` + in-process node-schedule jobs            | One Durable Object per ride (`src/rides/ride-do.ts`), its minute cadence an alarm                      |
| `bun run siri` poller service                              | A singleton Durable Object (`src/siri/poller-do.ts`) polling on an alarm every 30 s                    |
| redis `siri:*` snapshot                                    | The poller object's storage, read over RPC with the same 5 s per-isolate cache                         |
| redis `fares:snapshot`                                     | KV                                                                                                     |
| Railway cron `bun run ingest`                              | Cron trigger → a one-shot Container (`ingest/`) posts the parsed feed to `/internal/ingest`            |
| Railway cron `bun run rail:pull`                           | Cron trigger → `src/fares/sync.ts`                                                                     |
| `apns2` / `firebase-admin`                                 | `src/push/apns.ts` and `src/push/fcm.ts` (fetch + WebCrypto JWTs)                                      |
| apns2's one provider token per process                     | A singleton Durable Object (`src/push/apns-token-do.ts`): one token per 50 min for all isolates        |
| `bun run service-status` (announcements + timetable check) | A singleton Durable Object (`src/service-status/status-do.ts`): both polls as tasks on one alarm       |
| redis `status:*` (announced disruptions, timetable check)  | The gatherer object's storage, read over RPC with a 10 s per-isolate cache                             |
| redis `station-alerts:*` + in-process watcher              | A singleton Durable Object (`src/alerts/alerts-do.ts`): the subscriptions and their check on one alarm |
| redis `station-info:*` cache                               | KV                                                                                                     |
| `@sentry/bun` + winston                                    | `@sentry/cloudflare` + console (Workers Logs)                                                          |
| The poller's registered egress IP, TLS CA                  | [`apps/egress-proxy`](../egress-proxy/README.md): a fixed-IP relay for the MOT SIRI API                |

The one thing that cannot live on Cloudflare is the egress IP: MOT allow-lists a single address for SIRI. The egress
proxy is a ~100-line Bun relay that runs on any fixed-IP host (the old Railway service's IP is already registered); the
Worker sends only the SIRI requests through it. Leave `EGRESS_PROXY_URL` unset and the Worker calls MOT directly. The
Israel Railways API needs no relay: it is reachable from a Worker as long as the request carries a User-Agent (its WAF
answers a request without one with an HTML challenge page, verified from the deployed Worker in October 2026);
`EGRESS_PROXY_RELAY_RAIL=true` routes it through the proxy anyway should that ever change.

### Routes

- `GET /isAlive`
- `POST /api/v1/rail-api/rjpa/api/v1/timetable/searchTrainForMobile` and the legacy `GET …/searchTrainLuzForDateTime`
  — the GTFS journey planner (`src/requests/gtfs-route-api.ts`, ported unchanged), `{ result: { travels } }`.
  Every other `/rail-api/*` path answers the empty legacy envelope (`RAIL_DATA_SOURCE=rail` proxies them upstream instead — which is what production has run since the GTFS
  migration was parked, so the deployed variable is `rail`).
  Under `rail`, a timetable search or ride lookup the rail API fails is answered from GTFS. After three failures in a
  row, the API is asked one busy search it usually has cached, and counts as down only if that fails too: searches then
  skip it, and one a minute (per data centre) also checks on it (`src/requests/rail-fallback.ts`). Sentry gets the start
  and the end of each outage. The other proxied paths have no fallback. A search answered this way has
  `result.source: "gtfs"`, which the native apps show as a notice.
- `POST|DELETE /api/v1/ride`, `PATCH /api/v1/ride/updateToken`, `PUT|DELETE /api/v1/ride/alarm` — ride tracking.
- `GET /api/v1/fares?from=&to=`, `GET /api/v1/fares/profiles`.
- `GET /api/v1/service-status` — the network's health per line for the app's Service Status screens: the GTFS
  timetable laid over with the SIRI snapshot, Israel Railways' announced works and closures (read into the status
  schema by Claude) and their timetable compared with the schedule (`src/status/service-status.ts`; the contract is
  the zod schema in `src/types/service-status.ts`, mirrored in the app). 503 without an active feed.
- `GET /api/v1/catalogue`, `GET /api/v1/catalogue/:part?v=<version>` — the railway catalogue the apps keep a copy of
  (`packages/catalogue`): the manifest of the parts' versions, and the parts (`stations`, `lines`, `network`,
  `serviceLines`, `statusMap`). A part asked for under its current version is cached for good. The parts are built into the Worker,
  so a deploy is what publishes a change: the build's watch paths must include `packages/catalogue` and
  `packages/railways`.
- `GET /api/v1/stations/:id/departures` — the station's next trains per line and direction (`src/status/departures.ts`).
- `GET /api/v1/train-history?from=&to=&departure=&arrival=` — how the train of these times (Israel, ISO) did on its last ten
  days of the same timetable: minutes late at `to`, cancelled, or not known (`src/status/train-history.ts`).
- `GET /api/v1/stations/:id/info?locale=he` — the station's page from the Israel Railways API (entrances and their hours,
  facilities, notices), cached in KV for six hours and served stale for a day; 503 while the rail API is unset.
- `PUT|DELETE /api/v1/station-alerts` — a device's push subscription (its stations and lines). 503 `station_alerts_disabled` while `STATION_ALERTS_ENABLED=false`.
- `GET /api/v1/stations/:id/buses?time=&locale=` — the buses leaving a train station's stops in the hour from
  `time` (epoch ms): the times from the MOT SIRI API, the stops within 550 m and all names from the GTFS feed, nothing
  from Israel Railways. Needs `SIRI_URL` / `SIRI_KEY` and a loaded feed, 503 otherwise.
- `GET /api/v1/siri/{status,raw,unmatched,announcements,timetable,tasks}` — `x-debug-token: $SIRI_DEBUG_TOKEN`
  (404 otherwise).
- `/api/v1/internal/*` — `Authorization: Bearer $INGEST_TOKEN` (404 otherwise): `GET ingest/active`, `POST ingest`
  (the container's upload), `POST ingest/run` (start the container now), `GET ingest/status` (the last run and the job's last report), `POST ingest/report` (the job's report), `POST fares/pull`, `POST fares/snapshot`.

## Development

```bash
bun install                          # from the repo root
cp apps/api/.dev.vars.example apps/api/.dev.vars
bun run api:dev                      # wrangler dev on http://localhost:8787 (local D1/KV/Durable Objects)
bun run api:test                     # bun test (unit) + vitest (inside workerd, test/workers)
bun run api:compile                  # tsc for the Worker and for the Bun entrypoints
```

Point the app at it with `env = "local"` in `apps/mobile/src/config/api-config.ts`. A local D1 is empty: load a feed
with `bun run ingest --gtfs <extracted feed dir> --target http://localhost:8787` (set `INGEST_TOKEN` in `.dev.vars` and
the shell), or `bun run ingest --out feed.json` to only build the payload. Ride tracking is off in `.dev.vars.example`
(`RIDES_ENABLED=false`); switch it on only to test against your own device, since pushes really go out. The station
alert subscriptions are off the same way (`STATION_ALERTS_ENABLED=false`). The service-status
gatherer needs `RAIL_URL` / `RAIL_API_KEY`, and `ANTHROPIC_API_KEY` for the announcements half; without them
`/service-status` still answers from the timetable and SIRI.

Layout:

```
src/
  app.ts, index.ts, scheduled.ts   Elysia app, Worker entry (+ Durable Object exports), cron handler
  routes/                          rail-api (planner + legacy envelope + rail proxy mode), rides, fares, stations, siri-debug, internal
  requests/                        gtfs-route-api (the planner), route-api (ride routes), rail-api, rail-via, station-buses
  rides/                           ride-do (Durable Object), tracker (the schedule logic), notify
  siri/                            poller-do (Durable Object), client, correlate, snapshot, platform-store
  status/                          the Service Status derivation, station departures and the line catalogue
  service-status/                  status-do (Durable Object): announcements (Claude extraction) + the timetable check, history
  alerts/, station-alerts/         alerts-do (Durable Object): push subscriptions and their watcher
  ingest/                          Worker half of the ingest: payload contract, D1 loader, the container's Durable Object
  push/                            APNs + FCM clients
  db/                              D1 helpers + schema.sql
  fares/, locales/, data/, utils/  as before
ingest/                            Bun half of the ingest (download, parse, station match) + Dockerfile
scripts/                           build-station-mapping, verify-mapping, download-feed, rail-pull
test/unit/                         bun test; test/workers/: vitest inside workerd (D1, KV, Durable Objects, SELF)
```

## Deploying

One-time, from `apps/api` with `wrangler login` done:

1. `bunx wrangler d1 create better-rail` → put the id in `wrangler.jsonc`, then
   `bunx wrangler d1 execute better-rail --remote --file=./src/db/schema.sql`.
2. `bunx wrangler kv namespace create KV` → put the id in `wrangler.jsonc`.
3. Variables: set `API_BASE_URL` to the Worker's own public URL (`bunx wrangler deploy --var API_BASE_URL:<url>` once,
   or Settings → Variables in the dashboard; `keep_vars` keeps it across later deploys) — its
   `workers.dev` URL while staging, `https://api.better-rail.co.il` after cutover; the ingest container posts the feed
   back to it. Secrets (`bunx wrangler secret put <NAME>`): `APPLE_BUNDLE_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_KEY_CONTENT`,
   `APN_ENV`, `FIREBASE_ADMIN_AUTH` (both key files may be given base64-encoded: `base64 -w0 AuthKey.p8 | bunx wrangler
   secret put APPLE_KEY_CONTENT`, same for the service-account JSON), `SIRI_URL`, `SIRI_KEY`, `SIRI_DEBUG_TOKEN`, `RAIL_URL`, `RAIL_API_KEY`,
   `EGRESS_PROXY_URL`, `EGRESS_PROXY_TOKEN`, `INGEST_TOKEN` (`openssl rand -hex 32`), `SENTRY_DSN`
   (optionally `ANTHROPIC_MODEL`, `ANTHROPIC_EFFORT`). The values are the
   Railway variables of the same names; `SIRI_CA_PEM` / `SIRI_TLS_INSECURE` (and `PROXY_URL`, if the rail API is ever relayed) move to the egress proxy.
   Claude needs no key: the `CLAUDE` binding signs in by the rule `cloudflare-api` in the Claude Console (Workload
   identity), which names this Worker's id. An `ANTHROPIC_API_KEY` secret would win over it.
4. Deploy the egress proxy (its README) and set `EGRESS_PROXY_URL`/`EGRESS_PROXY_TOKEN` accordingly.
5. `bunx wrangler deploy` — needs Docker for the ingest container image (Workers Builds has it), or
   `--containers-rollout=none` to deploy the Worker alone first. Containers and Durable Objects need the Workers Paid plan.
6. `wrangler.jsonc` routes `api.better-rail.co.il` to the Worker as a custom domain. The hostname must not have a DNS
   record of its own when the domain is first attached (delete the old CNAME, then deploy or add the domain under
   Workers → Settings → Domains & Routes); from then on Cloudflare owns the record and every deploy re-asserts it.
7. Load data: `POST /api/v1/internal/ingest/run` with the token (or wait for the 02:30 UTC cron), and
   `bun run rail:pull --target https://api.better-rail.co.il` (or `POST /api/v1/internal/fares/pull`).

Continuous deployment is Workers Builds, like the web app (Workers & Pages → the Worker → Settings → Builds, connect
`better-rail/app`):

| Setting                              | Value                                                                      |
| ------------------------------------ | -------------------------------------------------------------------------- |
| Production branch                    | `main`                                                                     |
| Root directory                       | `apps/api`                                                                 |
| Build command                        | `bun install --filter @better-rail/api && bun run test && bun run compile` |
| Deploy command                       | `bunx wrangler deploy`                                                     |
| Non-production branch deploy command | `bunx wrangler preview`                                                    |
| Builds for Preview branches          | On (Previews Base). Off, only `main` is built and pull requests get no API |
| Build watch paths (include)          | `apps/api/*`, `bun.lock`, `package.json`, `bunfig.toml`                    |
| Build variable                       | `BUN_VERSION` = `1.3.9`                                                    |

Set these watch paths for both **Production** and **Previews Base** in Cloudflare → Settings → Builds.

Workers Builds has Docker, so the ingest container image is built and rolled out with each deploy. Worker secrets and
the per-deployment variables (`API_BASE_URL`, `RAIL_DATA_SOURCE`) stay on Cloudflare across deploys (`keep_vars`).

### Previews

A push to any other branch (and every pull request) deploys a [Worker Preview](https://developers.cloudflare.com/workers/previews/)
instead: the same Worker, under its own `<branch>-api.<account>.workers.dev` URL, built from the `previews` block of
`wrangler.jsonc` rather than the production settings. The URL needs `preview_urls` (set in `wrangler.jsonc`, applied by
the next production deploy), and the web preview of the same branch calls it instead of production
(`apps/web/src/lib/api/api-base.ts`). What a Preview shares with production and what it does not:

| Resource                              | In a Preview                                                                                                                                    |
| ------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Durable Objects (rides, SIRI, ingest) | Own namespace per Preview, empty on first deploy; only the bindings in `previews.durable_objects` exist there                                   |
| Container (ingest)                    | None: the ingest container is not declared for Previews, so a feed is loaded from outside (below)                                               |
| D1                                    | `better-rail-preview` (empty schema), not the production database                                                                               |
| KV                                    | `api-KV-preview`, not the production namespace                                                                                                  |
| Variables                             | Only `previews.vars`: `NODE_ENV=preview`, `RIDES_ENABLED=false`, `STATION_ALERTS_ENABLED=false`, `RAIL_DATA_SOURCE=rail`, `SIRI_ON_DEMAND=true` |
| Secrets                               | Only those on the Previews base config (see below); none are inherited                                                                          |
| Cron triggers, custom domain          | Production only; a Preview never runs the ingest/fares crons or serves the app                                                                  |

So a Preview can search, serve timetables and fares (from the rail API) and exercise the HTTP surface, but it cannot
push notifications or load a GTFS feed, and nothing it does can reach production data. Secrets a Preview needs are set
once on the base config and copied into each new Preview:

```sh
bunx wrangler preview base-config secret put RAIL_URL
bunx wrangler preview base-config secret put RAIL_API_KEY
bunx wrangler preview base-config secret put SENTRY_DSN     # optional
# Live trains (the service status and departures routes), all four or none:
bunx wrangler preview base-config secret put SIRI_URL
bunx wrangler preview base-config secret put SIRI_KEY
bunx wrangler preview base-config secret put EGRESS_PROXY_URL
bunx wrangler preview base-config secret put EGRESS_PROXY_TOKEN
```

Without both rail secrets every timetable request answers 500 (`RAIL_URL / RAIL_API_KEY are unset`). The base config
is only read when a Preview is created: a Preview that already exists takes a new secret directly, which deploys it
again.

```sh
bunx wrangler preview secret put RAIL_URL --name <branch>
```

No cron runs on a Preview, so nothing would start its SIRI poller. `SIRI_ON_DEMAND=true` does it instead: a read of the
snapshot (a `/service-status` or departures request) starts the poller, and it stops once nobody has read the snapshot
for `SIRI_IDLE_SECONDS` (default 600). The first request after a quiet spell therefore answers without live data and
the next one, a poll cycle later, with it. Every Preview polls through the same egress proxy with the same MOT key as
production, which is why an unwatched one must not poll. The live data also needs a GTFS feed in `better-rail-preview`,
which no Preview loads by itself: `INGEST_TOKEN=… bun run ingest --target https://<branch>-api.<account>.workers.dev`
from a machine that can reach the MOT feed, with the same `INGEST_TOKEN` set on that Preview.

Rides are off on every Preview (`RIDES_ENABLED=false` in `previews.vars`), and a Preview's variables are the same for
all of them. To try rides from a test device against one Preview, give it the push credentials and the secret that
switches it on. The pushes go to Apple's sandbox (`APN_ENV` is unset on a Preview), which is where a build installed
from Xcode registers, and `APPLE_BUNDLE_ID` is that build's own (`il.co.better-rail.native` for the native app's Debug
build), not the store app's:

```sh
bunx wrangler preview secret bulk rides.env --name <branch>   # APPLE_BUNDLE_ID, APPLE_TEAM_ID, APPLE_KEY_ID,
                                                              # APPLE_KEY_CONTENT, PREVIEW_RIDES=true
```

Delete `PREVIEW_RIDES` from the Preview to switch rides off again.

A ride follows its train by the clock on every deployment: it starts only around the train's time and its Live
Activity moves when the train does. `TEST_RIDE_STATES=true` (a variable locally, a secret on a Preview) turns every
ride into a test ride instead, which starts whatever the time and pushes its next state every 15 seconds, to see every
state of the Live Activity in a couple of minutes. Never set it in production.

`bunx wrangler preview` from `apps/api` deploys a Preview by hand (named after the current branch);
`bunx wrangler preview delete` removes one. `wrangler versions upload` is not used: version preview URLs are not
generated for Workers with Durable Objects or containers.

### Cutover

The Worker ran next to the Railway deployment first, with its own D1/KV/secrets, smoke-tested on its `workers.dev` URL.
The switch was the custom domain above: deleting the Railway CNAME for `api.better-rail.co.il` and attaching the
hostname to the Worker (the app needs no release; it has always called this hostname). Rides in flight on Railway finish
there (their redis state is not migrated; a ride started after the switch is a Durable Object), so Railway stays up for
a few hours after the switch. Rollback is the reverse: detach the custom domain and re-create the CNAME. Keep the egress
proxy on the host whose IP MOT registered if GTFS mode is ever enabled.

### Operating

- **Ingest**: nightly cron starts the container; it logs `[ingest] …` lines and the Worker logs the load. Re-run with
  `POST /internal/ingest/run`. `GET /internal/ingest/status` says how the last container run ended (`run`) and what the
  job itself last reported (`lastReport`: the stage it reached and, on failure, the error; null when the job has not
  reported since that run started, i.e. it died before it could), so a failed night is one request to diagnose. The object keeps itself awake on an alarm while the job runs and destroys a run that passes 30
  minutes. When Cloudflare has no container instance to hand out (common for a few minutes after a deploy; `run.state`
  is `waiting-for-instance`), the start is retried every minute for a quarter of an hour. `bun run ingest --target https://api.better-rail.co.il` loads a feed from any machine when the container can't. A feed with an unmapped traversed station is refused and the previous feed stays active
  (same rule as before: add the station to `src/data/rail-stations-geo.json`, rebuild the mapping with
  `bun run build:mapping`).
- **SIRI**: the poller arms itself the first time the minute cron fires after a deploy (on a Preview, the first time
  the snapshot is read: see Previews); `GET /siri/status` shows the cycle state and match rates. `SIRI_POLL_SECONDS` and friends are read at every cycle, so a variable change needs no
  redeploy.
- **Fares**: weekly cron, Monday 03:00 UTC; `POST /internal/fares/pull` for an immediate refresh.
- **Service status**: the gatherer arms itself from the same minute cron once `RAIL_URL` / `RAIL_API_KEY` are set.
  Every `ANNOUNCEMENTS_POLL_SECONDS` (default 300) it fetches what Israel Railways announces: its `railupdates` feed in
  Hebrew and English, the text of each update's page (`GetUmbracoContentsByLanguage`, matched by update id; over 4 MB, so
  only when the feed changed or the last copy is half an hour old) and the pop-ups of its home page (`PopUpMessages`).
  Only when any of it changed, `ANTHROPIC_MODEL` (default `claude-opus-5-5`, structured output) reads it all twice: into
  the disruptions the map shows, each checked against the line catalogue before it is kept
  (`src/service-status/extraction.ts`), and into the list of every announced change, current and upcoming, for the apps'
  Updates tab (`src/service-status/updates.ts`; `updates` in `GET /service-status`). An update in force that no line can
  show is marked `prominent`, and the apps put it above the lines. For the map, each also has the stretches it closes on each
  line (`closures`, taken from the first reading's disruptions out of the same items) and its closed stations. A station's card
  shows the updates that name it (`stationIds`) in place of the page's notices they were read from (`noticeIds`). Israel
  Railways never says which trains get an extra stop for an event, so `src/service-status/added-stops.ts` finds them in the
  GTFS timetable: those that call there only while the update lasts. The feed covers about ten days, so that works near
  the start or the end of the update, and what was found is kept. Israel Railways reuses an update for the next works and
  leaves its other languages behind, so Hebrew is what counts, and English is only used when its link is the same. Every `TIMETABLE_CHECK_SECONDS` (default 300) the trains due within
  `TIMETABLE_WINDOW_MINUTES` (default 120) are looked up in Israel Railways' own timetable with a greedy cover of
  station-pair searches; a scheduled train missing from it is cancelled, one with fewer stops skips them, one the
  schedule lacks is extra, and the result is trusted for `TIMETABLE_STALE_SECONDS` (default 900).
  `GET /siri/announcements`, `GET /siri/timetable` and `GET /siri/tasks` show the stored states and the schedules.
- **Service status history**: those states only hold the latest, so every `STATUS_HISTORY_SECONDS` (default 60) the
  gatherer also derives the status and writes what changed to D1 (`src/service-status/history.ts`). It sends every train
  under way each time, and the SQL passes over the rows it would leave as they are, so they are not billed as written:
  - `line_status_history`: a row per stretch of time a line spent at one level.
  - `disruption_history`: a row per disruption per line, overlapping ones included (kind, stations, reason, worst level).
  - `train_history`: a row per train per service day (worst delay, delay at the destination, cancelled, train type, cars,
    seats). `extra = 1` marks a train run beyond the schedule; a retimed train is both a cancelled scheduled row
    and an extra one.
  - `train_stop_history`: a row per stop of each train once it is past it: the delay, the platform and the train's usual
    platform there, and whether it `called`, `skipped` it, was `cutOff` before it or `cancelled`.
  - `train_car_history`: a row per car of each train.
  - `train_change_history`: a row whenever something about a train became known or changed (cancelled, added, a skipped
    stop, where it ends, a platform, its delay), and in `notice_min` how long before the scheduled departure. It starts as
    far ahead as the timetable check looks (`TIMETABLE_WINDOW_MINUTES`, default 120), so notice longer than that shows as that.
  - `notice_history`: Israel Railways' service updates with their pages, its pop-ups and the messages on its trains, word for word, every
    `NOTICES_POLL_SECONDS` (default 900; `src/service-status/notices.ts`). It gives causes nowhere else, and not for every
    delay. It needs no Claude; the `reason` of an announced disruption does.
  - `update_history`: beside it, every change as the Updates tab of the apps showed it: its texts in the four languages, the
    reason (worded in `src/service-status/reasons.ts`), the lines, and the stretches and stations closed. `notice_ids` are the `update_id`s in `notice_history` it was read from.

  `actual_arrival_time`, of a train and of each stop, is the scheduled time plus the delay there.

  Delays come from SIRI, everything else about a train from the timetable check, an extra train's delays included. SIRI
  keeps predicting cancelled trains, so a delay does not mean that one ran. NULL and the level `unknown` mean nothing could tell, not that all was well, and
  a train that ran wholly while the recorder was down has no row. The recorder creates its tables itself, nothing prunes
  them, and no route serves them: read them with
  `bunx wrangler d1 execute better-rail --remote --command "SELECT …"`.

- **Station alerts**: the alerts object checks every subscription each
  `STATION_ALERTS_CHECK_SECONDS` (default 60) against the service status and pushes (a plain APNs alert, a data-only
  FCM message) for two things only, on the lines and stations the device follows:
  - severe delays, when at least three of a line's trains are 25 minutes late or cancelled at once, or two on a line with
    no more than a train an hour each way, on average over the two hours around then (`src/station-alerts/severe.ts`).
    Trains cancelled on part of their route do not count. A line is told of once, and again only after two hours without
    severe delays; there is no all-clear. One alert names up to three lines and counts the rest;
  - what Israel Railways announces, pop-ups included, once when it is published (`src/station-alerts/announced.ts`), and
    a reminder the evening before works on a followed line (`src/station-alerts/upcoming.ts`). Only a fault or a
    pop-up already in force goes out outside 08:00–22:00. An item of the feed is told of once per period, even when
    it holds several changes. One that names no line or station goes to everyone, unless it is about a station. A
    device's first check takes what is up by then as known.

  A subscription is removed if the push service rejects its token. D1 `alert_history` stores device counts per message,
  station and check without device identifiers.

- **Logs and errors**: Workers Logs (observability is on) and Sentry (`SENTRY_DSN`); push tokens are scrubbed as before.

## Behaviour notes

- Times: the Bun server relied on `TZ=Asia/Jerusalem`; Workers run in UTC, so the ride tracker converts the timetable's
  naive wall-clock strings explicitly (`src/utils/israel-time.ts`). Everything the clients receive is byte-identical.
- The rate limiter keeps its counters per isolate rather than per process (`src/utils/rate-limiter.ts`); the limits are
  generous enough that this is the same protection in practice. It is on for every deployment, Previews included, and
  off only when `NODE_ENV` is `test` or unset: the unit tests, and a local `wrangler dev` whose `.dev.vars` came from
  `.dev.vars.example`. Without a `.dev.vars`, `wrangler dev` takes `NODE_ENV=production` from `wrangler.jsonc` and limits.
- Elysia runs in dynamic mode (`aot: false`): Workers forbid `new Function`, which its ahead-of-time route compiler uses.
- Rides survive deploys and evictions through Durable Object storage, so the boot-time "reschedule every ride" pass and
  the local-run guard around it are gone.
- `apns-expiration` is not sent, as before (Apple's default retention applies).

## Pricing

Everything runs inside the Workers Paid plan ($5/month, already needed for the web Worker, and required for Durable
Objects and Containers). Measured against the Railway project this replaces (about $20/month estimated: $11 of it
network egress from the API's responses, $5 memory for the always-on services, the rest CPU and volumes):

| Railway line today                         | On Cloudflare                                                                                        |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------- |
| Network egress, ~$11 (API responses)       | $0 — Workers do not meter response bandwidth                                                         |
| Memory, ~$5 (web, SIRI, Conductor, redis…) | $0 — no always-on process; Durable Objects bill active time only, well inside the included 400k GB-s |
| CPU, <$1                                   | Included (30M CPU-ms/month; the planner caches its plans per isolate)                                |
| Volumes (Postgres, redis), <$1             | D1 and Durable Object storage, inside the 5 GB included                                              |
| Daily ingest job                           | Container, ~5 min/day on `standard-1`: inside the included 25 GiB-h / 375 vCPU-min                   |
| —                                          | Durable Object requests over the included 1M (ride ticks, SIRI cycles, snapshot reads): ~$0.75       |
| —                                          | Egress proxy host: a Railway hobby service (~$5) or a small VPS                                      |

So roughly **$5–7/month on Cloudflare** (or $1–2 incremental if the account is already on Workers Paid for the web
app) plus the proxy host, against about $20 today. The proxy relays the SIRI stop-monitoring bodies to the Worker
every 30 s, which would be metered egress on Railway; it gzips them (about tenfold smaller), so expect a few GB a
month there, or put it on a VPS with bandwidth included. Growth costs about $0.30 per extra million requests, $0.02
per extra million CPU-ms and $0.15 per extra million Durable Object requests (Cloudflare's published rates, October
2026). Sentry is unchanged.
