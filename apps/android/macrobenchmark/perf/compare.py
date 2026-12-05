#!/usr/bin/env python3
"""
Side-by-side tables of two or more run.sh results (their summary.json), for the perf write-ups.

  compare.py <label>=<raw dir>[:<compilation>] ...    e.g.  before=.context/perf/raw/baseline:None
                                                             after=.context/perf/raw/after-opt:None
                                                             after+app=.context/perf/raw/after-opt:BaselineProfile

<compilation> picks the None or BaselineProfile (Partial) runs of that directory. Cells are "median | min | max".
"""
import json
import os
import sys


def load(path):
    out = {}
    for suite in ("startup", "journeys"):
        p = os.path.join(path, suite, "summary.json")
        if os.path.exists(p):
            with open(p) as f:
                out[suite] = json.load(f)
    return out


def cell(v):
    if not v:
        return "–"
    if "median" in v:
        return f"{v['median']:.1f} \\| {v['min']:.1f} \\| {v['max']:.1f}"
    return "–"


def main():
    columns = []
    for arg in sys.argv[1:]:
        label, rest = arg.split("=", 1)
        path, _, comp = rest.partition(":")
        columns.append((label, load(path), comp or "None"))
    header = "| metric | n | " + " | ".join(c[0] for c in columns) + " |"
    rule = "|---|---|" + "---|" * len(columns)

    print("### Startup (ms, median | min | max)\n")
    print(header)
    print(rule)
    for mode in ("cold", "warm", "hot"):
        rows = {}
        for label, data, comp in columns:
            s = data.get("startup", {}).get("startup", {}).get(f"StartupBenchmark_{mode}_{comp}_")
            if not s:
                continue
            for k, v in s["milestones"].items():
                rows.setdefault(k, {})[label] = v
            for k, v in s["sections"].items():
                rows.setdefault(f"section {k}", {})[label] = v
        order = sorted(rows, key=lambda k: (k.startswith("section"), next((v["median"] for v in rows[k].values() if v), 0)))
        for k in order:
            n = next((v["n"] for v in rows[k].values() if v), "")
            print(f"| {mode}: {k} | {n} | " + " | ".join(cell(rows[k].get(c[0])) for c in columns) + " |")

    print("\n### Journeys\n")
    print("| journey | metric | " + " | ".join(c[0] for c in columns) + " |")
    print("|---|---|" + "---|" * len(columns))
    names = ["findWarmCache", "routeListColdCache", "routeListScroll", "routeDetailsAndBack", "stationSearch", "switchTheme"]
    for name in names:
        per = []
        for label, data, comp in columns:
            j = data.get("journeys", {})
            bench = j.get("benchmarkData", {}).get(f"JourneyBenchmarks_{name}[{comp}]", {})
            trace = j.get("journeys", {}).get(f"JourneyBenchmarks_{name}_{comp}_", {})
            per.append((bench, trace))
        def row(title, fn):
            vals = []
            for bench, trace in per:
                try:
                    vals.append(fn(bench, trace))
                except (KeyError, TypeError):
                    vals.append("–")
            print(f"| {name} | {title} | " + " | ".join(vals) + " |")
        row("CPU P50/P90/P95/P99", lambda b, t: "/".join(f"{b['frameDurationCpuMs'][p]:.1f}" for p in ("P50", "P90", "P95", "P99")))
        row("overrun P90/P95/P99", lambda b, t: "/".join(f"{b['frameOverrunMs'][p]:.1f}" for p in ("P90", "P95", "P99")))
        row("timeline P50/P90/P95/P99", lambda b, t: "/".join(f"{t['frame_duration_ms'][p]:.1f}" for p in ("P50", "P90", "P95", "P99")))
        row("frames/it. (timeline)", lambda b, t: cell(t["frames_per_iteration"]))
        row("app jank %", lambda b, t: f"{t['jank_app_pct']:.1f} %")
        row("any jank %", lambda b, t: f"{t['jank_any_pct']:.1f} %")
        for sec in sorted({k for _, t in per for k in t.get("sections_per_iteration_sum", {})}):
            row(f"{sec} per it. (sum ms)", lambda b, t, s=sec: cell(t["sections_per_iteration_sum"].get(s)))
            row(f"{sec} per it. (count)", lambda b, t, s=sec: cell(t["sections_per_iteration_count"].get(s)))
        for k in sorted({k for _, t in per for k in t.get("query_split", {})}):
            row(k, lambda b, t, s=k: cell(t["query_split"].get(s)))


if __name__ == "__main__":
    main()
