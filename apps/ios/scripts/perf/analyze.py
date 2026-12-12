#!/usr/bin/env python3
"""Reads the screen recordings `measure.py` takes (simctl recordVideo: a frame per screen change, with its capture time)
and times the visible milestones.

A frame is downscaled to grayscale and compared with a reference by mean absolute difference (0-255) over the screen
minus the status bar and the home indicator strip. A screen counts as settled once it stays within 3 of the reference,
so the last few pixels of an easing animation don't count, in either app.

- launch: from the first frame that leaves the home screen (the launch zoom starts) to the first frame after which the
  screen stays at the settled planner (the last frame).
- tap: from the first frame that changes after the tap (the button's highlight or the push starting) to the first
  frame after which the header band (navigation finished) and the list band (rows drawn) stay at their final content.
  The tap box is masked out of the settle checks.

Usage: analyze.py launch <video>  |  analyze.py tap <video> <x> <y>   (x, y: the tap as screen fractions)
Prints one JSON object.
"""

import json
import subprocess
import sys

import numpy as np

WIDTH = 120
TOP, BOTTOM = 0.07, 0.93  # status bar, home indicator
CHANGE = 4.0  # a frame differs from the reference
SETTLED = 3.0  # a frame matches the reference: above h264 noise (a keyframe of a still screen differs by ~2.5)


def load(path):
    probe = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:frame=best_effort_timestamp_time",
        "-of", "json", path]))
    w, h = probe["streams"][0]["width"], probe["streams"][0]["height"]
    times = np.array([float(f["best_effort_timestamp_time"]) for f in probe["frames"]])
    height = int(round(WIDTH * h / w / 2) * 2)
    raw = subprocess.check_output([
        "ffmpeg", "-v", "fatal", "-i", path, "-fps_mode", "passthrough", "-vf", f"scale={WIDTH}:{height}:flags=area,format=gray", "-pix_fmt", "gray", "-f", "rawvideo", "-"])
    frames = np.frombuffer(raw, np.uint8).reshape(-1, height, WIDTH).astype(np.float32)
    n = min(len(frames), len(times))
    return times[:n], frames[:n]


def band(frames, y0, y1, mask=None):
    h = frames.shape[1]
    region = frames[:, int(h * y0):int(h * y1), :]
    if mask is None:
        return region, None
    m = mask[int(h * y0):int(h * y1), :]
    return region, m


def diff(region, ref, m):
    d = np.abs(region - ref)
    if m is not None:
        d = d[:, m]
        return d.mean(axis=1)
    return d.reshape(len(d), -1).mean(axis=1)


def end_check(path, last):
    """Mean difference between the settled frame and the screenshot taken as the recording ended (the recorder only
    writes a frame when the screen changes, so a lost frame would make an unfinished screen look settled). An
    identical screen scores about 2-3 from scaling and compression."""
    png = path.replace(".mp4", "-end.png")
    try:
        from PIL import Image
        img = Image.open(png).convert("L").resize((last.shape[1], last.shape[0]), Image.BOX)
    except Exception:
        return None
    ref = np.asarray(img, np.float32)
    h = last.shape[0]
    return round(float(np.abs(last - ref)[int(h * TOP):int(h * BOTTOM)].mean()), 2)


def settle_index(d, start):
    """First index >= start after which every frame stays under SETTLED"""
    above = np.nonzero(d[start:] >= SETTLED)[0]
    return start if len(above) == 0 else start + above[-1] + 1


def launch(path):
    times, frames = load(path)
    region, _ = band(frames, TOP, BOTTOM)
    from_home = diff(region, region[0], None)
    moved = np.nonzero(from_home > CHANGE)[0]
    if len(moved) == 0:
        return {"error": "no launch seen"}
    t0 = moved[0]
    to_final = diff(region, region[-1], None)
    t1 = settle_index(to_final, t0)
    return {"start_s": round(float(times[t0]), 3), "planner_ms": round(float(times[t1] - times[t0]) * 1000),
            "end_diff": end_check(path, frames[-1])}


def tap(path, x, y):
    times, frames = load(path)
    h, w = frames.shape[1:]
    box = np.zeros((h, w), bool)
    bx, by = int(x * w), int(y * h)
    rx, ry = max(4, int(0.08 * w)), max(4, int(0.04 * h))
    box[max(0, by - ry):by + ry, max(0, bx - rx):bx + rx] = True
    marker = frames[:, box]
    region, _ = band(frames, TOP, BOTTOM)
    moved = (np.abs(marker - marker[0]).mean(axis=1) > CHANGE) | (diff(region, region[0], None) > 0.5)
    touched = np.nonzero(moved)[0]
    if len(touched) == 0:
        return {"error": "no tap seen"}
    t0 = touched[0]
    result = {"tap_s": round(float(times[t0]), 3)}
    for name, (y0, y1) in {"header": (TOP, 0.30), "list": (0.30, BOTTOM), "full": (TOP, BOTTOM)}.items():
        region, m = band(frames, y0, y1, ~box)
        d = diff(region, region[-1], m)
        t1 = settle_index(d, t0)
        result[f"{name}_ms"] = round(float(times[t1] - times[t0]) * 1000)
    # First rows: the route cards are the only large white areas (light mode). The first frame whose list band is at
    # least half as white as the settled list has rows on screen, wherever they are scrolled to or still moving.
    region, _ = band(frames, 0.35, 0.90)
    white = (region[:, :, int(0.06 * w):int(0.94 * w)] >= 250).mean(axis=(1, 2))
    shown = np.nonzero(white[t0:] >= 0.5 * white[-1])[0]
    if len(shown) and white[-1] > 0.2:
        result["rows_ms"] = round(float(times[t0 + shown[0]] - times[t0]) * 1000)
    result["end_diff"] = end_check(path, frames[-1])
    return result


if __name__ == "__main__":
    kind = sys.argv[1]
    if kind == "launch":
        out = launch(sys.argv[2])
    else:
        out = tap(sys.argv[2], float(sys.argv[3]), float(sys.argv[4]))
    print(json.dumps(out))
