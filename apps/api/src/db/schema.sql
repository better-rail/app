-- D1 (SQLite) schema for the rail subset of the Israel MOT GTFS feed.
-- Applied with `wrangler d1 execute better-rail --file=src/db/schema.sql` (idempotent),
-- and by the Worker at ingest time. See src/db/index.ts.
--
-- Atomicity model: every row carries a feed_id. A new feed is loaded under a
-- fresh feed_id while the previous one keeps serving reads; a single-row UPDATE
-- on feeds.is_active flips the active feed (inside one D1 batch, which is a
-- transaction). All indexes are feed_id-prefixed so the two-feed overlap during
-- a load never confuses the query planner.

CREATE TABLE IF NOT EXISTS feeds (
  feed_id         INTEGER PRIMARY KEY AUTOINCREMENT,
  checksum        TEXT    NOT NULL,            -- sha256 of the source zip (idempotency)
  feed_start_date TEXT,                        -- feed_info.feed_start_date, "YYYY-MM-DD"
  feed_end_date   TEXT,                        -- feed_info.feed_end_date (validity window)
  feed_version    TEXT,
  loaded_at       TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  is_active       INTEGER NOT NULL DEFAULT 0
);

-- At most one active feed at a time.
CREATE UNIQUE INDEX IF NOT EXISTS feeds_one_active ON feeds (is_active) WHERE is_active = 1;

-- Station identity nodes: location_type=1 parents and standalone rail stops,
-- plus the platform-level child stops the trains actually call at.
CREATE TABLE IF NOT EXISTS stops (
  feed_id        INTEGER NOT NULL,
  stop_id        TEXT    NOT NULL,             -- GTFS MOT stop number
  stop_code      TEXT,                         -- number on the physical stop (used by SIRI)
  stop_name      TEXT    NOT NULL,
  stop_lat       REAL,
  stop_lon       REAL,
  location_type  INTEGER,                      -- 1 = central station, 0 = stop/platform
  parent_station TEXT,                         -- GTFS parent stop_id (nullable)
  platform_code  TEXT,
  PRIMARY KEY (feed_id, stop_id)
);
CREATE INDEX IF NOT EXISTS stops_parent_idx ON stops (feed_id, parent_station);

-- GTFS station node -> 3700-style Israel Railways id emitted to clients.
CREATE TABLE IF NOT EXISTS station_map (
  feed_id         INTEGER NOT NULL,
  gtfs_station_id TEXT    NOT NULL,            -- parent/standalone stop_id
  rail_id         INTEGER NOT NULL,            -- 3700-style id
  stop_code       TEXT,                        -- SIRI MonitoringRef joins
  PRIMARY KEY (feed_id, gtfs_station_id)
);
CREATE INDEX IF NOT EXISTS station_map_rail_idx ON station_map (feed_id, rail_id);

CREATE TABLE IF NOT EXISTS routes (
  feed_id         INTEGER NOT NULL,
  route_id        TEXT    NOT NULL,
  route_long_name TEXT,                        -- "origin city - destination city"
  PRIMARY KEY (feed_id, route_id)
);

CREATE TABLE IF NOT EXISTS trips (
  feed_id      INTEGER NOT NULL,
  trip_id      TEXT    NOT NULL,
  route_id     TEXT    NOT NULL,
  service_id   TEXT    NOT NULL,
  train_number INTEGER NOT NULL,               -- trips.trip_headsign (rail special-case)
  PRIMARY KEY (feed_id, trip_id)
);
CREATE INDEX IF NOT EXISTS trips_service_idx ON trips (feed_id, service_id);

-- No calendar.txt in this feed; service is explicit (exception_type always 1).
CREATE TABLE IF NOT EXISTS calendar_dates (
  feed_id      INTEGER NOT NULL,
  service_id   TEXT    NOT NULL,
  service_date TEXT    NOT NULL,               -- "YYYY-MM-DD"
  PRIMARY KEY (feed_id, service_id, service_date)
);
CREATE INDEX IF NOT EXISTS caldates_date_idx ON calendar_dates (feed_id, service_date);

-- Times stored as integer seconds from service-day midnight so the 28-hour
-- "25:30:00" form round-trips. rail_id and platform_code are denormalized so
-- the journey hot path needs no joins.
CREATE TABLE IF NOT EXISTS stop_times (
  feed_id        INTEGER NOT NULL,
  trip_id        TEXT    NOT NULL,
  stop_sequence  INTEGER NOT NULL,
  stop_id        TEXT    NOT NULL,             -- platform-level child stop_id
  arr_offset_sec INTEGER NOT NULL,
  dep_offset_sec INTEGER NOT NULL,
  platform_code  TEXT,
  rail_id        INTEGER,                      -- 3700-style id (NULL if station unmapped)
  PRIMARY KEY (feed_id, trip_id, stop_sequence)
);
CREATE INDEX IF NOT EXISTS st_station_idx ON stop_times (feed_id, rail_id, dep_offset_sec);

-- Scheduled platforms learned from the SIRI realtime feed: the poller upserts
-- the platform it observes per (train, station); the GTFS ingest bakes them into
-- stop_times.platform_code (see siri/platform-store.ts). NOT feed-scoped — train
-- numbers and rail ids are stable across feeds — so it survives feed swaps and
-- is never pruned.
CREATE TABLE IF NOT EXISTS train_platforms (
  train_number INTEGER NOT NULL,
  rail_id      INTEGER NOT NULL,               -- 3700-style id
  platform     INTEGER NOT NULL,
  updated_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  PRIMARY KEY (train_number, rail_id)
);

-- What the service status was over time, recorded every minute by the gatherer
-- (see service-status/history.ts). Like train_platforms these are NOT feed-scoped
-- and never pruned. The *_at columns are real UTC; train times are the planner's
-- naive Israel wall clock.

-- One row per stretch of time a line spent at one level.
CREATE TABLE IF NOT EXISTS line_status_history (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  line_id    TEXT    NOT NULL,                 -- catalogue line id (status/lines.ts)
  level      TEXT    NOT NULL,                 -- ServiceStatusLevel; 'unknown' = no data to judge by
  kind       TEXT,                             -- the worst disruption when the period began: its DisruptionKind,
  source     TEXT,                             -- its DisruptionSource,
  reason     TEXT,                             -- and its announced reason (LocalizedText as JSON)
  started_at TEXT    NOT NULL,
  ended_at   TEXT                              -- NULL while it lasts
);
CREATE INDEX IF NOT EXISTS lsh_line_idx ON line_status_history (line_id, started_at);
-- At most one open period per line.
CREATE UNIQUE INDEX IF NOT EXISTS lsh_open_idx ON line_status_history (line_id) WHERE ended_at IS NULL;

-- One row per disruption per line, overlapping ones included, for as long as the status showed it. It
-- also ends when what showed it goes quiet: the live feed down, or no service on the line for the night.
CREATE TABLE IF NOT EXISTS disruption_history (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  line_id       TEXT    NOT NULL,
  disruption_id TEXT    NOT NULL,              -- Disruption.id, kind + section for a live one: a new section is a new row
  kind          TEXT    NOT NULL,              -- DisruptionKind
  source        TEXT    NOT NULL,              -- DisruptionSource, 'timetable' also for what only the timetable check saw
  level         TEXT    NOT NULL,              -- the worst ServiceStatusLevel it reached
  station_ids   TEXT,                          -- the stations concerned (JSON array), NULL = the line or single trains
  reason        TEXT,                          -- the announced reason (LocalizedText as JSON)
  started_at    TEXT    NOT NULL,
  ended_at      TEXT                           -- NULL while it lasts
);
CREATE INDEX IF NOT EXISTS dh_line_idx ON disruption_history (line_id, started_at);
CREATE UNIQUE INDEX IF NOT EXISTS dh_open_idx ON disruption_history (line_id, disruption_id) WHERE ended_at IS NULL;

-- When the status was last recorded (one row): tells a period that lasted from a recorder that was down.
CREATE TABLE IF NOT EXISTS status_history_state (
  id          INTEGER PRIMARY KEY CHECK (id = 1),
  recorded_at TEXT    NOT NULL
);

-- One row per train per service day, from its departure on.
CREATE TABLE IF NOT EXISTS train_history (
  service_date        TEXT    NOT NULL,        -- "YYYY-MM-DD"
  train_number        INTEGER NOT NULL,
  extra               INTEGER NOT NULL,        -- 1 = run beyond the schedule, 0 = scheduled
  line_id             TEXT,                    -- NULL when the train fits no catalogue line
  origin_rail_id      INTEGER NOT NULL,
  destination_rail_id INTEGER NOT NULL,
  departure_time      TEXT    NOT NULL,        -- scheduled (an extra train's: per Israel Railways' timetable), from the origin
  arrival_time        TEXT    NOT NULL,        -- likewise, at the destination
  max_delay_min       INTEGER,                 -- worst delay seen on the way; NULL = never tracked live
  arrival_delay_min   INTEGER,                 -- last known delay at the destination; NULL = never known
  cancelled           INTEGER,                 -- 1 / 0 by Israel Railways' timetable; NULL = it was not looked up
  car_type            TEXT,                    -- DD / EMU. NULL, with the two below = never listed
  cars                INTEGER,
  seats               INTEGER,
  PRIMARY KEY (service_date, train_number, extra)
);
CREATE INDEX IF NOT EXISTS train_history_line_idx ON train_history (line_id, service_date);

-- One row per stop of each train in train_history, written once the train is past it (an extra train's all at once,
-- when it leaves).
CREATE TABLE IF NOT EXISTS train_stop_history (
  service_date   TEXT    NOT NULL,
  train_number   INTEGER NOT NULL,
  extra          INTEGER NOT NULL,
  rail_id        INTEGER NOT NULL,
  stop_index     INTEGER NOT NULL,             -- position along the run, from 0
  arrival_time   TEXT    NOT NULL,             -- scheduled
  departure_time TEXT    NOT NULL,             -- scheduled
  delay_min      INTEGER,                      -- on arrival, as last predicted. NULL = not known, or did not call
  outcome        TEXT,                         -- called / skipped / cutOff (the train ended before) / cancelled. NULL = not known
  platform           INTEGER,                  -- by Israel Railways' timetable, else the live feed. NULL as delay_min
  scheduled_platform INTEGER,                  -- the train's usual one. NULL = not known, or an extra train
  PRIMARY KEY (service_date, train_number, extra, rail_id)
);
CREATE INDEX IF NOT EXISTS tsh_station_idx ON train_stop_history (rail_id, service_date);

-- One row per car of each train in train_history, as Israel Railways last listed them.
CREATE TABLE IF NOT EXISTS train_car_history (
  service_date TEXT    NOT NULL,
  train_number INTEGER NOT NULL,
  extra        INTEGER NOT NULL,
  position     INTEGER NOT NULL,               -- place in the train as given: a hauled train's often start at 2
  car_id       INTEGER NOT NULL,               -- the car's own number
  type         TEXT,                           -- DD / EMU
  model        TEXT,                           -- e.g. NS81
  accessible   INTEGER NOT NULL,
  bicycle      INTEGER NOT NULL,
  PRIMARY KEY (service_date, train_number, extra, position)
);
CREATE INDEX IF NOT EXISTS tch_car_idx ON train_car_history (car_id, service_date);
