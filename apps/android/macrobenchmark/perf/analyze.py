#!/usr/bin/env python3
"""Summarises a Macrobenchmark output folder (benchmarkData.json + per-iteration Perfetto traces).

usage: analyze.py <dir with *.perfetto-trace and *benchmarkData.json> [--package com.betterrail.composebench]
Writes <dir>/summary.json and prints markdown tables. Needs `pip install perfetto` (no pandas).
"""
import argparse
import glob
import json
import os
import re
import statistics
from collections import defaultdict

from perfetto.trace_processor import TraceProcessor

ASYNC_SECTIONS = [
    "BR:ready", "BR:ready.legacyMigration", "BR:ready.stations", "BR:ready.rides", "BR:ready.dataReset",
    "BR:ready.vouchers", "BR:ready.widgets", "BR:ready.alarmRestore", "BR:ready.alarms", "BR:telemetryStart",
    "BR:Main.firstCompose", "BR:findToRouteList", "BR:routeListLoad", "BR:searchTrains", "BR:keystrokeToResults",
]
SYNC_SECTIONS = ["BR:App.inject", "BR:App.crashReporting", "BR:App.channels", "BR:http.timetable", "BR:mapTravels",
                 "BR:organize", "BR:stationSearch"]
# Wrappers that only contain other slices; left out of the "top slices" lists
WRAPPERS = re.compile(r"^(android\.app\.ActivityThread\$H|android\.view\.Choreographer\$FrameHandler|android\.os\.Handler|"
                      r"clientTransactionExecuted|ActivityThreadMain|Choreographer#doFrame - resynced|HWUI:|Record View#draw|"
                      r"android\.view\.ViewRootImpl\$ViewRootHandler|draw-VRI|traversal$|animation$)")


def pct(values, p):
    if not values:
        return None
    v = sorted(values)
    k = (len(v) - 1) * p / 100
    f = int(k)
    c = min(f + 1, len(v) - 1)
    return v[f] + (v[c] - v[f]) * (k - f)


def stats(values):
    values = [v for v in values if v is not None]
    if not values:
        return None
    return {"n": len(values), "median": statistics.median(values), "min": min(values), "max": max(values)}


def norm(name):
    name = re.sub(r"/data/app/[^ )]*", "<apk>", name)
    name = re.sub(r"\d{3,}", "#", name)
    return name[:90]


class Trace:
    def __init__(self, path, package):
        self.path = path
        self.tp = TraceProcessor(trace=path)
        self.package = package
        procs = self.q(f"select upid, pid, start_ts from process where name = '{package}' order by upid desc")
        self.proc = procs[0] if procs else None
        self.main = None
        if self.proc:
            main = self.q(f"select utid from thread where upid = {self.proc.upid} and tid = {self.proc.pid}")
            self.main = main[0].utid if main else None

    def q(self, sql):
        return list(self.tp.query(sql))

    def sections(self, name):
        if not self.proc:
            return []
        rows = self.q(f"""
            select s.ts, s.dur from slice s
            left join thread_track tt on s.track_id = tt.id left join thread t using (utid)
            left join process_track pt on s.track_id = pt.id
            where s.name = '{name}' and (t.upid = {self.proc.upid} or pt.upid = {self.proc.upid}) and s.dur >= 0
            order by s.ts""")
        return [(r.ts, r.dur / 1e6) for r in rows]

    def frames(self):
        if not self.proc:
            return []
        rows = self.q(f"""select ts, dur, jank_type from actual_frame_timeline_slice where upid = {self.proc.upid} order by ts""")
        return [(r.ts, r.dur / 1e6, r.jank_type) for r in rows]

    def main_slices(self, start, end):
        if self.main is None:
            return []
        return self.q(f"""select s.ts, s.dur, s.depth, s.name from slice s join thread_track tt on s.track_id = tt.id
                          where tt.utid = {self.main} and s.ts >= {start} and s.ts < {end} order by s.ts""")

    def thread_slices(self, thread_name, start, end):
        if not self.proc:
            return []
        return self.q(f"""select s.ts, s.dur, s.depth, s.name from slice s join thread_track tt on s.track_id = tt.id
                          join thread t using (utid) where t.upid = {self.proc.upid} and t.name = '{thread_name}'
                          and s.ts >= {start} and s.ts < {end} order by s.ts""")

    def close(self):
        self.tp.close()


def test_name(path):
    base = os.path.basename(path)
    return re.sub(r"_iter\d+_.*$", "", base)


def planner_drawn(t, t0):
    """
    When the loaded planner (stations + Find) was first drawn: the end of the RenderThread DrawFrames of the frame that
    composed it. That frame is marked by BR:plannerComposed; traces from before the marker existed use the frame that
    called ReportDrawn (the planner composed and reported in the same frame then). Unlike TTFD this doesn't wait for a
    later frame when the planner is already in the first one.
    """
    if not t.proc or t.main is None:
        return None
    marker = t.sections("BR:plannerComposed")
    if marker:
        at = marker[0][0]
    else:
        report = t.q(f"""select s.ts from slice s join thread_track tt on s.track_id = tt.id where tt.utid = {t.main}
                         and s.name like 'reportFullyDrawn() for ComponentActivity%' and s.ts > {t0} order by s.ts limit 1""")
        if not report:
            return None
        at = report[0].ts
    frame = t.q(f"""select s.name from slice s join thread_track tt on s.track_id = tt.id where tt.utid = {t.main}
                    and s.name glob 'Choreographer#doFrame [0-9]*' and s.ts <= {at} and s.ts > {t0} order by s.ts desc limit 1""")
    if not frame:
        return None
    vsync = frame[0].name.split()[-1]
    draw = t.q(f"""select s.ts + s.dur as e from slice s join thread_track tt on s.track_id = tt.id join thread th using (utid)
                   where th.upid = {t.proc.upid} and s.name = 'DrawFrames {vsync}' order by s.ts limit 1""")
    return (draw[0].e - t0) / 1e6 if draw else None


def analyze_startup(t, out):
    t.tp.query("include perfetto module android.startup.startups")
    t.tp.query("include perfetto module android.startup.time_to_display")
    st = t.q(f"select startup_id, ts, dur, startup_type from android_startups where package = '{t.package}' order by ts desc")
    if not st:
        return
    st = st[0]
    ttd = t.q(f"select time_to_initial_display, time_to_full_display from android_startup_time_to_display where startup_id = {st.startup_id}")
    ttid = ttd[0].time_to_initial_display / 1e6 if ttd and ttd[0].time_to_initial_display else None
    ttfd = ttd[0].time_to_full_display / 1e6 if ttd and ttd[0].time_to_full_display else None
    t0 = st.ts
    m = out["milestones"]
    m["TTID"].append(ttid)
    m["TTFD"].append(ttfd)
    drawn = planner_drawn(t, t0)
    if drawn is not None:
        m["planner first drawn (frame with the loaded planner, RenderThread end)"].append(drawn)
    if st.startup_type == "cold" and t.proc and t.proc.start_ts:
        m["process start (fork)"].append((t.proc.start_ts - t0) / 1e6)

    def first(name):
        s = t.sections(name)
        return s[0] if s else None

    for label, name, edge in [
        ("bindApplication start", "bindApplication", "start"), ("bindApplication end", "bindApplication", "end"),
        ("Application.onCreate end (BR:App.channels end)", "BR:App.channels", "end"),
        ("BR:ready end (splash condition)", "BR:ready", "end"),
        ("activityStart start", "activityStart", "start"), ("activityResume end", "activityResume", "end"),
        ("BR:Main.firstCompose end (settings + ready in composition)", "BR:Main.firstCompose", "end"),
    ]:
        s = first(name)
        if s:
            m[label].append(((s[0] - t0) / 1e6) + (s[1] if edge == "end" else 0))
    for name in ASYNC_SECTIONS[:11] + SYNC_SECTIONS[:3] + ["bindApplication", "activityStart", "activityResume", "Startup",
                                                           "WorkManagerInitializer", "makeApplication"]:
        s = first(name)
        if s:
            out["sections"][name].append(s[1])
    # Main thread slices from the startup's start to the first frame (TTID) and from TTID to TTFD
    # Per iteration: each slice name's summed duration (a name repeated in several frames adds up)
    def add(key, rows):
        sums = defaultdict(float)
        for r in rows:
            if not WRAPPERS.match(r.name):
                sums[norm(r.name)] += r.dur / 1e6
        for k, v in sums.items():
            out[key][k].append(v)

    if ttid:
        add("before_ttid", t.main_slices(t0, t0 + int(ttid * 1e6)))
        if ttfd:
            add("ttid_to_ttfd", t.main_slices(t0 + int(ttid * 1e6), t0 + int(ttfd * 1e6)))
            add("renderthread_to_ttfd", t.thread_slices("RenderThread", t0, t0 + int(ttfd * 1e6)))
    out["iterations"] += 1


def analyze_journey(t, out):
    frames = t.frames()
    out["frame_durations"].extend(d for _, d, _ in frames)
    out["frames"].append(len(frames))
    # "Buffer Stuffing" alone means the app was ahead (frames queued), not a missed frame
    jank_any = [f for f in frames if f[2] and f[2] not in ("None", "Buffer Stuffing")]
    jank_app = [f for f in frames if f[2] and ("App Deadline Missed" in f[2])]
    out["jank_any"].append(len(jank_any))
    out["jank_app"].append(len(jank_app))
    for f in jank_any:
        out["jank_types"][f[2]] += 1
    for name in ASYNC_SECTIONS[11:] + SYNC_SECTIONS[3:]:
        s = t.sections(name)
        if s:
            out["sections"][name].extend(d for _, d in s)
            out["sections_per_iter_sum"][name].append(sum(d for _, d in s))
            out["sections_per_iter_count"][name].append(len(s))
    # The route query split: each timetable request's headers (http), then body + JSON decode (rest of searchTrains),
    # mapping, and from the last organize to the first rows composed
    searches = t.sections("BR:searchTrains")
    for ts, dur in t.sections("BR:http.timetable"):
        outer = [(s0, d0) for s0, d0 in searches if s0 <= ts and s0 + d0 * 1e6 >= ts + dur * 1e6]
        if outer:
            s0, d0 = outer[0]
            out["split"]["http (to response headers)"].append(dur)
            out["split"]["body + JSON decode"].append((s0 + d0 * 1e6 - (ts + dur * 1e6)) / 1e6)
            out["split"]["searchTrains total"].append(d0)
    loads = t.sections("BR:routeListLoad")
    organizes = t.sections("BR:organize")
    for ts, dur in loads:
        end = ts + dur * 1e6
        done = [o0 + od * 1e6 for o0, od in organizes if o0 + od * 1e6 <= end]
        if done:
            out["split"]["last organize end → first rows composed"].append((end - max(done)) / 1e6)
    out["iterations"] += 1


def benchmark_json(folder):
    data = {}
    for path in glob.glob(os.path.join(folder, "*benchmarkData.json")):
        for b in json.load(open(path)).get("benchmarks", []):
            name = f"{b['className'].split('.')[-1]}_{b['name']}"
            entry = {}
            for metric, v in b.get("metrics", {}).items():
                entry[metric] = {"n": len(v.get("runs", [])), "median": v["median"], "min": v["minimum"], "max": v["maximum"]}
            for metric, v in b.get("sampledMetrics", {}).items():
                entry[metric] = {k: v.get(k) for k in ("P50", "P90", "P95", "P99")} | {"samples": sum(len(r) for r in v.get("runs", []))}
            data[name] = entry
    return data


def fmt(s, digits=1):
    if s is None:
        return "–"
    return f"{s['median']:.{digits}f} | {s['min']:.{digits}f} | {s['max']:.{digits}f}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("--package", default="com.betterrail.composebench")
    args = ap.parse_args()
    traces = sorted(glob.glob(os.path.join(args.folder, "**", "*.perfetto-trace"), recursive=True))
    startup = defaultdict(lambda: {"iterations": 0, "milestones": defaultdict(list), "sections": defaultdict(list),
                                   "before_ttid": defaultdict(list), "ttid_to_ttfd": defaultdict(list),
                                   "renderthread_to_ttfd": defaultdict(list)})
    journeys = defaultdict(lambda: {"iterations": 0, "frames": [], "frame_durations": [], "jank_any": [], "jank_app": [],
                                    "jank_types": defaultdict(int), "sections": defaultdict(list),
                                    "sections_per_iter_sum": defaultdict(list), "sections_per_iter_count": defaultdict(list),
                                    "split": defaultdict(list)})
    for path in traces:
        name = test_name(path)
        t = Trace(path, args.package)
        try:
            if name.startswith("StartupBenchmark"):
                analyze_startup(t, startup[name])
            else:
                analyze_journey(t, journeys[name])
        finally:
            t.close()

    summary = {"benchmarkData": benchmark_json(args.folder), "startup": {}, "journeys": {}}
    for name, s in sorted(startup.items()):
        top = sorted(((k, statistics.median(v), len(v)) for k, v in s["before_ttid"].items()), key=lambda x: -x[1])[:30]
        top2 = sorted(((k, statistics.median(v), len(v)) for k, v in s["ttid_to_ttfd"].items()), key=lambda x: -x[1])[:20]
        rt = sorted(((k, statistics.median(v), len(v)) for k, v in s["renderthread_to_ttfd"].items()), key=lambda x: -x[1])[:15]
        summary["startup"][name] = {
            "iterations": s["iterations"],
            "milestones": {k: stats(v) for k, v in s["milestones"].items()},
            "sections": {k: stats(v) for k, v in s["sections"].items()},
            "top_main_thread_before_ttid": top, "top_main_thread_ttid_to_ttfd": top2, "top_renderthread_to_ttfd": rt,
        }
    for name, j in sorted(journeys.items()):
        d = j["frame_durations"]
        total = sum(j["frames"])
        summary["journeys"][name] = {
            "iterations": j["iterations"],
            "frames_per_iteration": stats(j["frames"]),
            "frame_duration_ms": {"P50": pct(d, 50), "P90": pct(d, 90), "P95": pct(d, 95), "P99": pct(d, 99), "max": max(d) if d else None},
            "jank_app_per_iteration": stats(j["jank_app"]),
            "jank_any_per_iteration": stats(j["jank_any"]),
            "jank_app_pct": 100 * sum(j["jank_app"]) / total if total else None,
            "jank_any_pct": 100 * sum(j["jank_any"]) / total if total else None,
            "jank_types": dict(j["jank_types"]),
            "sections_each": {k: stats(v) for k, v in j["sections"].items()},
            "sections_per_iteration_sum": {k: stats(v) for k, v in j["sections_per_iter_sum"].items()},
            "sections_per_iteration_count": {k: stats(v) for k, v in j["sections_per_iter_count"].items()},
            "query_split": {k: stats(v) for k, v in j["split"].items()},
        }
    with open(os.path.join(args.folder, "summary.json"), "w") as f:
        json.dump(summary, f, indent=1, default=str)

    # Markdown
    print("## Macrobenchmark metrics (median | min | max)\n")
    for name, metrics in summary["benchmarkData"].items():
        print(f"### {name}")
        for m, v in metrics.items():
            if "median" in v:
                print(f"- {m}: n={v['n']}, {v['median']:.1f} | {v['min']:.1f} | {v['max']:.1f}")
            else:
                print(f"- {m}: P50 {v['P50']:.1f}, P90 {v['P90']:.1f}, P95 {v['P95']:.1f}, P99 {v['P99']:.1f} (samples {v['samples']})")
        print()
    for name, s in summary["startup"].items():
        print(f"## {name} (trace, n={s['iterations']})\n\n| milestone (ms from launch intent) | median | min | max |\n|---|---|---|---|")
        for k, v in sorted(s["milestones"].items(), key=lambda kv: kv[1]["median"] if kv[1] else 0):
            print(f"| {k} | {fmt(v)} |")
        print("\n| section | median | min | max |\n|---|---|---|---|")
        for k, v in s["sections"].items():
            print(f"| {k} | {fmt(v)} |")
        print("\nTop main-thread slices before TTID (median ms, iterations seen):")
        for k, v, n in s["top_main_thread_before_ttid"]:
            print(f"- {v:.1f} ms ({n}) {k}")
        print("\nTop main-thread slices TTID→TTFD:")
        for k, v, n in s["top_main_thread_ttid_to_ttfd"]:
            print(f"- {v:.1f} ms ({n}) {k}")
        print("\nTop RenderThread slices to TTFD:")
        for k, v, n in s["top_renderthread_to_ttfd"]:
            print(f"- {v:.1f} ms ({n}) {k}")
        print()
    for name, j in summary["journeys"].items():
        fd = j["frame_duration_ms"]
        print(f"## {name} (trace, n={j['iterations']})")
        if fd["P50"] is not None:
            print(f"- frames/iteration {fmt(j['frames_per_iteration'], 0)}; frame duration (actual timeline) P50 {fd['P50']:.1f} P90 {fd['P90']:.1f} "
                  f"P95 {fd['P95']:.1f} P99 {fd['P99']:.1f} max {fd['max']:.1f}")
            print(f"- app jank (App Deadline Missed) {j['jank_app_pct']:.1f}% (per iteration {fmt(j['jank_app_per_iteration'], 0)}); "
                  f"any jank type except buffer stuffing {j['jank_any_pct']:.1f}% (per iteration {fmt(j['jank_any_per_iteration'], 0)}); types {j['jank_types']}")
        for k, v in j["sections_each"].items():
            print(f"- {k}: each {fmt(v)} ; per-iteration sum {fmt(j['sections_per_iteration_sum'][k])} ; count {fmt(j['sections_per_iteration_count'][k], 0)}")
        for k, v in j["query_split"].items():
            print(f"- split {k}: {fmt(v)} (n={v['n']})")
        print()


if __name__ == "__main__":
    main()
