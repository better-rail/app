#!/usr/bin/env python3
"""Cold launch → planner → route list, timed from screen recordings (Phase 6 performance check).

Run inside `slot.sh sim` with the app installed and its planner already set to the two stations. Each run terminates
the app, records the launch, reads the memory footprint at the planner, sets the date to tomorrow 08:00 in the date
picker, waits for the planner's prefetch, records the tap on Find Routes, and reads the footprint on the route list.
`analyze.py` times each video. One JSON line per run goes to <out>/<label>.jsonl.

Usage: measure.py <label> <runs> <out-dir>   |   measure.py setup (after a clean install: picks the stations)
"""

import json
import os
import re
import signal
import subprocess
import sys
import time

import analyze

UDID = os.environ.get("SIM_UDID", "8789FDEC-AAA9-498E-A7FD-59028DA83B5F")
BUNDLE = "il.co.better-rail"
ROW = 0.036  # a date picker wheel row, as a screen fraction


def argent(tool, **args):
    out = subprocess.run(["argent", "run", tool, "--udid", UDID, "--args", json.dumps(args), "--json"],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def elements():
    lines = argent("describe")["description"].splitlines()
    found = []
    for line in lines:
        m = re.match(r'\s*(\S+)(?: "([^"]*)")?(?: value="([^"]*)")?(?: id="([^"]*)")?.*\(([\d.]+),([\d.]+),([\d.]+),([\d.]+)\)', line)
        if m:
            role, label, value, ident, x, y, w, h = m.groups()
            found.append({"role": role, "label": label, "value": value, "id": ident,
                          "x": float(x) + float(w) / 2, "y": float(y) + float(h) / 2, "top": float(y), "h": float(h)})
    return found


def find(pred, timeout=8):
    end = time.time() + timeout
    while time.time() < end:
        for e in elements():
            if pred(e):
                return e
        time.sleep(0.3)
    raise RuntimeError("element not found")


def tap(x, y):
    return argent("gesture-tap", x=x, y=y)


def footprint_mb(pid):
    out = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", out)
    if not m:
        return None
    return round(float(m.group(1)) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m.group(2)], 1)


def record(seconds, action, path):
    """simctl's recorder: frames carry real capture times, which argent's recorder loses under host load"""
    rec = subprocess.Popen(["xcrun", "simctl", "io", UDID, "recordVideo", "--codec", "h264", "--force", path],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    for line in rec.stdout:
        if "Recording started" in line:
            break
    time.sleep(1.0)
    result = action()
    time.sleep(seconds)
    # The screen as the recording ends; analyze.py checks the video's last frame against it
    subprocess.run(["xcrun", "simctl", "io", UDID, "screenshot", "--type=png", path.replace(".mp4", "-end.png")],
                   capture_output=True)
    rec.send_signal(signal.SIGINT)
    rec.wait(timeout=60)
    return result


def wheel(column_x):
    return min((e for e in elements() if e["role"] == "AXAdjustable" and e["value"] and e["top"] > 0.4),
               key=lambda e: abs(e["x"] - column_x))


def step_wheel(column_x, current, target, order):
    """Taps the next row toward the target until the wheel shows it"""
    for _ in range(30):
        e = wheel(column_x)
        value = e["value"]
        if value == target:
            return
        i, j = current(value, order)
        direction = 1 if (j - i) % len(order) <= len(order) // 2 else -1
        tap(e["x"], e["y"] + direction * ROW)
        time.sleep(0.7)
    raise RuntimeError(f"wheel stuck at {value}, want {target}")


def time_button():
    """The planner's time field, under its "Leave At" label"""
    caption = find(lambda e: e["label"] in ("Leave At", "Arrive At") and e["role"] == "AXStaticText")
    return find(lambda e: e["role"] != "AXStaticText" and e["label"]
                and caption["top"] + 0.01 < e["top"] < caption["top"] + 0.06)


def set_tomorrow_eight():
    when = time_button()
    tap(when["x"], when["y"])
    find(lambda e: e["role"] == "AXAdjustable" and e["value"] and e["top"] > 0.4)
    time.sleep(1.0)  # the sheet's presentation
    for _ in range(5):
        day = find(lambda e: e["role"] == "AXAdjustable" and e["value"] and e["top"] > 0.4)
        if day["value"] != "Today":
            break
        tap(day["x"], day["y"] + ROW)  # the row under Today is tomorrow
        time.sleep(0.9)
    cols = sorted((e for e in elements() if e["role"] == "AXAdjustable" and e["top"] > 0.4), key=lambda e: e["x"])
    hours = [f"{h} o’clock" for h in range(1, 13)]
    step_wheel(cols[1]["x"], lambda v, o: (o.index(v), o.index("8 o’clock")), "8 o’clock", hours)
    step_wheel_minutes(cols[2]["x"])
    ampm = wheel(cols[3]["x"])
    if ampm["value"] != "AM":
        tap(ampm["x"], ampm["y"] - ROW)
        time.sleep(0.9)
    ok = find(lambda e: e["label"] == "OK")
    tap(ok["x"], ok["y"])
    time.sleep(1.2)
    return time_button()["label"]


def step_wheel_minutes(column_x):
    order = [0, 15, 30, 45]
    for _ in range(10):
        e = wheel(column_x)
        m = re.match(r"(\d+)", e["value"])
        value = int(m.group(1)) if m else 0
        if value == 0:
            return
        i = order.index(value)
        tap(e["x"], e["y"] + (ROW if i >= 2 else -ROW))
        time.sleep(0.7)
    raise RuntimeError("minute wheel stuck")


def pick_station(card, query, station):
    e = find(lambda e: e["id"] == card)
    tap(e["x"], e["y"])
    find(lambda e: e["id"] == "station-search-input")
    time.sleep(0.8)
    argent("keyboard", text=query)
    e = find(lambda e: e["id"] == f"station-item-{station}")
    time.sleep(0.5)
    tap(e["x"], e["y"])
    time.sleep(1.5)


def setup():
    """After a clean install: launch once and pick 3700 → 680, which the planner keeps"""
    subprocess.run(["xcrun", "simctl", "launch", UDID, BUNDLE], capture_output=True)
    pick_station("planner-origin-card", "Savidor", "3700")
    pick_station("planner-destination-card", "Navon", "680")


def main():
    if sys.argv[1] == "setup":
        return setup()
    label, runs, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    os.makedirs(out, exist_ok=True)
    log = open(os.path.join(out, f"{label}.jsonl"), "a")
    for run in range(1, runs + 1):
        subprocess.run(["xcrun", "simctl", "terminate", UDID, BUNDLE], capture_output=True)
        time.sleep(3)
        load = os.getloadavg()[0]
        pid = None

        def launch():
            nonlocal pid
            out = subprocess.run(["xcrun", "simctl", "launch", UDID, BUNDLE], capture_output=True, text=True).stdout
            pid = int(out.strip().split(": ")[1])

        launch_video = os.path.join(out, f"{label}-{run:02d}-launch.mp4")
        record(10, launch, launch_video)
        planner_mb = footprint_mb(pid)

        date_label = set_tomorrow_eight()
        time.sleep(4)  # the planner's prefetch
        find_button = find(lambda e: e["id"] == "find-routes-button")
        tap_video = os.path.join(out, f"{label}-{run:02d}-tap.mp4")
        record(6, lambda: tap(find_button["x"], find_button["y"]), tap_video)
        list_mb = footprint_mb(pid)

        row = {"label": label, "run": run, "pid": pid, "load": round(load, 1), "date": date_label,
               "tap_at": [find_button["x"], find_button["y"]],
               "planner_mb": planner_mb,
               "route_list_mb": list_mb, "launch": analyze.launch(launch_video),
               "tap": analyze.tap(tap_video, find_button["x"], find_button["y"])}
        print(json.dumps(row), flush=True)
        log.write(json.dumps(row) + "\n")
        log.flush()


if __name__ == "__main__":
    main()
