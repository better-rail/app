# Railway geometry

`network.json` holds Israel's connected, active heavy-rail tracks from OpenStreetMap, downloaded through
[Geofabrik](https://download.geofabrik.de/asia/israel-and-palestine.html), with every station in `packages/stations`
projected onto its tracks. The apps route on it to draw a train's line between its stops.

`lines.json` lays the line catalogue (`apps/mobile/src/data/rail-lines.ts`) over that network: each service line's way
along the tracks, and the lane it takes where lines share one, so a map can draw them side by side in their colours.

The native iOS app gets a copy of both through `bun apps/ios/scripts/generate.ts` (`BetterRailTracks`'
`railway-network.json` and `service-lines.json`).

## License

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the
[Open Database License (ODbL) 1.0](https://opendatacommons.org/licenses/odbl/1-0/). `network.json` and `lines.json` are derived
databases and keep that license; an app that shows it must credit "© OpenStreetMap contributors". The generator
scripts keep the repository's license.

## Format

- `stations`: station id → index into `vertices`
- `vertices`: `[lat, lon]` of every junction, track end and station
- `edges`: track between two vertices, with its length in meters and every OSM point along it
- `timestamp`: the extract's OSM replication time

Tracks connect only where they share an OSM node, so bridges and tunnels don't join the lines they cross. Yard,
siding, spur, industrial, military and test tracks are left out, and so is every track not connected to the main
network. A station more than 350 m from a track gets no vertex: apps must not draw a straight line across land for
it. A station is on every track that passes within 40 m of it, not only the nearest: its vertex is on the nearest, and
"platform change" edges (straight, 300 m long so a route never takes one for a shortcut) join it to its spot on each of
the others. Without them a train that ran through on another platform track had to double back to the station. The geometry is the physical alignment, not the train's platform track, live position or a diversion; between two
stops a train is drawn on the shortest track. Israel Railways' GTFS trips have no `shape_id`, which is why this exists.

### lines.json

- `network`: the `timestamp` of the network the lines were laid over. Edge numbers mean nothing on another one, so
  readers refuse a file that doesn't match their network.
- `lines`: per line its `id` and `color` from the catalogue, the `stations` it calls at, and its `path`: a flat list of
  `[edge, reversed, halfLanes]` triples. `edge` is an index into the network's `edges`, `reversed` is 1 when the line
  runs it against its stored direction, and `halfLanes` is the line's place across the track, in half lane widths to
  the left of its travel direction (0 is on the track).

Lines sharing a track are ordered across it as the status map orders them (`LANE_RANK` in `rail-map-layout.ts`), with
the bundle centered on the track; lines with the same rank share a lane. Each line is routed stop to stop on the
shortest track, with a discount for track another line already uses, so lines gather on one of two parallel tracks
rather than weave between them. A reader turns half lanes into a distance for its zoom (lanes are a fixed width on
screen), rounds each line's track off for that zoom, and keeps a line beside the others through a junction where it
leaves them, so it peels off the edge of the ribbon rather than cutting through it: see `ServiceLines.swift`.

## Refresh

From the repository root (needs Python 3 and bun):

```sh
python3 -m venv .context/railway-tools
.context/railway-tools/bin/pip install osmium
mkdir -p .context/railway-osm
curl -L https://download.geofabrik.de/asia/israel-and-palestine-latest.osm.pbf -o .context/railway-osm/israel-and-palestine.osm.pbf
.context/railway-tools/bin/python -I packages/railways/scripts/build-network.py .context/railway-osm/israel-and-palestine.osm.pbf
bun packages/railways/scripts/build-lines.ts
bun packages/catalogue/scripts/build.ts
bun apps/ios/scripts/generate.ts
```

`build-network.py` prints each station's distance to its track and the stations it excluded; `build-lines.ts` prints
each line's length and how many lines run abreast at its widest. Run both when a station or line opens: `lines.json`
always follows a new `network.json`, and again after a change to the line catalogue.
