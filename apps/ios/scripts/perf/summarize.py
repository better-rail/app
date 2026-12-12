#!/usr/bin/env python3
"""Median and p90 (nearest rank) per app from measure.py's JSON lines. A run whose settled frame doesn't match the
screenshot taken as its recording ended (end_diff over 8; a match scores 2-4 from compression) didn't finish inside the recording and is left out.

Usage: summarize.py <dir> [<dir>…]   (labels like native-b1, rn-b2 group by the part before -b)
"""

import glob
import json
import math
import os
import statistics
import sys

METRICS = [
    ("Cold launch → planner drawn", "launch", "planner_ms"),
    ("Tap → first route rows on screen", "tap", "rows_ms"),
    ("Tap → navigation settled (header band)", "tap", "header_ms"),
    ("Tap → route list rows settled (list band)", "tap", "list_ms"),
    ("Tap → whole screen settled", "tap", "full_ms"),
]


def p90(values):
    ordered = sorted(values)
    return ordered[max(0, math.ceil(0.9 * len(ordered)) - 1)]


args = sys.argv[1:]
reanalyze = "--reanalyze" in args
rows = []
for d in [a for a in args if not a.startswith("--")]:
    for path in sorted(glob.glob(os.path.join(d, "*.jsonl"))):
        found = [json.loads(line) for line in open(path) if line.strip()]
        if reanalyze:
            # Times every video again with analyze.py's current thresholds, and saves the result
            import analyze

            for r in found:
                video = os.path.join(d, f"{r['label']}-{r['run']:02d}")
                x, y = r.get("tap_at", [0.5, 0.8385])
                r["launch"] = analyze.launch(video + "-launch.mp4")
                r["tap"] = analyze.tap(video + "-tap.mp4", x, y)
            with open(path, "w") as f:
                f.writelines(json.dumps(r) + "\n" for r in found)
        rows += found

apps = sorted({r["label"].split("-b")[0] for r in rows})
print(f"| Metric | {' | '.join(f'{a} median | {a} p90 | n' for a in apps)} |")
print(f"|---|{'---|---|---|' * len(apps)}")
for title, group, key in METRICS:
    cells = []
    for app in apps:
        values = [r[group][key] for r in rows if r["label"].split("-b")[0] == app and key in r[group]
                  and (r[group].get("end_diff") or 0) <= 8]
        cells.append(f"{statistics.median(values):.0f} ms | {p90(values):.0f} ms | {len(values)}" if values else "– | – | 0")
    print(f"| {title} | {' | '.join(cells)} |")
for title, key in [("Memory at the planner", "planner_mb"), ("Memory on the route list", "route_list_mb")]:
    cells = []
    for app in apps:
        values = [r[key] for r in rows if r["label"].split("-b")[0] == app and r.get(key)]
        cells.append(f"{statistics.median(values):.0f} MB | {p90(values):.0f} MB | {len(values)}" if values else "– | – | 0")
    print(f"| {title} | {' | '.join(cells)} |")
loads = [r["load"] for r in rows if "load" in r]
if loads:
    print(f"\nHost 1-minute load average at the runs: {min(loads)}–{max(loads)} (median {statistics.median(loads)})")
