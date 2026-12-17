# Railway geometry

`network.json` holds Israel's connected, active heavy-rail tracks from OpenStreetMap, downloaded through
[Geofabrik](https://download.geofabrik.de/asia/israel-and-palestine.html), with every station in `packages/stations`
projected onto its tracks. The apps route on it to draw a train's line between its stops. The native iOS app
gets a copy through `bun apps/ios/scripts/generate.ts` (`BetterRailTracks`' `railway-network.json`).

## License

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the
[Open Database License (ODbL) 1.0](https://opendatacommons.org/licenses/odbl/1-0/). `network.json` is a derived
database and keeps that license; an app that shows it must credit "© OpenStreetMap contributors". The generator
script keeps the repository's license.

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

## Refresh

From the repository root (needs Python 3 and bun):

```sh
python3 -m venv .context/railway-tools
.context/railway-tools/bin/pip install osmium
mkdir -p .context/railway-osm
curl -L https://download.geofabrik.de/asia/israel-and-palestine-latest.osm.pbf -o .context/railway-osm/israel-and-palestine.osm.pbf
.context/railway-tools/bin/python -I packages/railways/scripts/build-network.py .context/railway-osm/israel-and-palestine.osm.pbf
bun apps/ios/scripts/generate.ts
```

The script prints each station's distance to its track and the stations it excluded. Refresh when a station or line
opens.
