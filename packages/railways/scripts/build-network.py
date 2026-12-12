#!/usr/bin/env python3
"""Build the railway track graph from a Geofabrik OSM PBF extract. See ../README.md.

Requires pyosmium (pip install osmium) and bun (reads the station list from packages/stations).
Usage, from the repository root: python3 packages/railways/scripts/build-network.py /path/to/israel-and-palestine.osm.pbf
"""

import json
import math
from pathlib import Path
import subprocess
import sys

import osmium

ROOT = Path(__file__).resolve().parents[3]
OUTPUT = ROOT / "packages/railways/network.json"
# ~10 cm; finer than OSM's own accuracy
PRECISION = 6
# A station farther than this from an active track gets no geometry
MAX_SNAP_METERS = 350


def distance(a, b):
    lat = math.radians((a[0] + b[0]) / 2)
    return math.hypot((b[0] - a[0]) * 111_320, (b[1] - a[1]) * 111_320 * math.cos(lat))


def point(coordinate):
    return [round(coordinate[0], PRECISION), round(coordinate[1], PRECISION)]


class Railways(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.coordinates = {}
        self.graph = {}

    def way(self, way):
        if way.tags.get("railway") != "rail":
            return
        if way.tags.get("service") in ("yard", "siding", "spur"):
            return
        if way.tags.get("usage") in ("industrial", "military", "test"):
            return
        # Keep OSM node IDs: intersecting tracks at different heights must not connect.
        if not all(node.location.valid() for node in way.nodes):
            return
        nodes = list(way.nodes)
        for node in nodes:
            self.coordinates[node.ref] = (node.lat, node.lon)
            self.graph.setdefault(node.ref, set())
        for a, b in zip(nodes, nodes[1:]):
            self.graph[a.ref].add(b.ref)
            self.graph[b.ref].add(a.ref)


def load_stations():
    script = (
        'import { stations } from "./packages/stations/src/index.ts"; '
        "console.log(JSON.stringify(stations.map(({ id, english, lat, lon }) => ({ id, english, lat, lon }))))"
    )
    output = subprocess.run(["bun", "-e", script], cwd=ROOT, check=True, capture_output=True, text=True).stdout
    return json.loads(output)


def main():
    source = Path(sys.argv[1])
    reader = osmium.io.Reader(str(source))
    timestamp = reader.header().get("osmosis_replication_timestamp")
    reader.close()
    rails = Railways()
    rails.apply_file(str(source), locations=True)
    graph, coordinates = rails.graph, rails.coordinates

    # Exclude isolated freight fragments. Do not bridge missing tracks with fabricated lines.
    remaining = set(graph)
    components = []
    while remaining:
        component, queue = set(), [next(iter(remaining))]
        while queue:
            node = queue.pop()
            if node in component:
                continue
            component.add(node)
            queue.extend(graph[node] - component)
        remaining -= component
        components.append(component)
    mainline = max(components, key=len)
    graph = {node: graph[node] for node in mainline}
    coordinates = {node: coordinates[node] for node in mainline}

    # Project each station onto its nearest track segment, splitting the segment there.
    station_nodes = {}
    for entry in load_stations():
        station_id, name = entry["id"], entry["english"]
        station = (entry["lat"], entry["lon"])
        longitude_scale = math.cos(math.radians(station[0]))
        best = None
        for a in graph:
            for b in graph[a]:
                if a > b:
                    continue
                start, end = coordinates[a], coordinates[b]
                dx, dy = (end[1] - start[1]) * longitude_scale, end[0] - start[0]
                length_squared = dx * dx + dy * dy
                if not length_squared:
                    continue
                t = max(0, min(1, ((station[1] - start[1]) * longitude_scale * dx + (station[0] - start[0]) * dy) / length_squared))
                snapped = (start[0] + dy * t, start[1] + (end[1] - start[1]) * t)
                gap = distance(station, snapped)
                if best is None or gap < best[0]:
                    best = (gap, a, b, t, snapped)
        gap, a, b, t, snapped = best
        if gap > MAX_SNAP_METERS:
            print(f"Excluded {station_id} {name}: no connected active railway within {MAX_SNAP_METERS}m ({gap:.0f}m)")
            continue
        if t == 0 or t == 1:
            station_nodes[station_id] = a if t == 0 else b
        else:
            node = -int(station_id)
            coordinates[node] = snapped
            graph[node] = {a, b}
            graph[a].remove(b)
            graph[b].remove(a)
            graph[a].add(node)
            graph[b].add(node)
            station_nodes[station_id] = node
        print(f"{station_id} {name}: snapped {gap:.0f}m")

    # Collapse degree-two nodes into edges, retaining every OSM geometry point.
    vertices = sorted({node for node in graph if len(graph[node]) != 2} | set(station_nodes.values()))
    indices = {node: index for index, node in enumerate(vertices)}
    visited, edges = set(), []
    for start in vertices:
        for next_node in sorted(graph[start]):
            if (start, next_node) in visited:
                continue
            previous, current = start, next_node
            shape, length = [coordinates[start]], 0
            while True:
                visited.add((previous, current))
                visited.add((current, previous))
                length += distance(coordinates[previous], coordinates[current])
                shape.append(coordinates[current])
                if current in indices:
                    break
                following = next(node for node in graph[current] if node != previous)
                previous, current = current, following
            edges.append({
                "from": indices[start], "to": indices[current], "length": round(length, 2),
                "coordinates": [point(coordinate) for coordinate in shape],
            })

    output = {
        "source": "OpenStreetMap contributors / Geofabrik",
        "sourceUrl": "https://download.geofabrik.de/asia/israel-and-palestine.html",
        "timestamp": timestamp,
        "license": "ODbL-1.0",
        "stations": {key: indices[value] for key, value in station_nodes.items()},
        "vertices": [point(coordinates[node]) for node in vertices],
        "edges": edges,
    }
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(output, separators=(",", ":")) + "\n")
    print(f"Wrote {len(vertices)} vertices / {len(edges)} edges / {OUTPUT.stat().st_size:,} bytes; OSM {timestamp}")


if __name__ == "__main__":
    main()
