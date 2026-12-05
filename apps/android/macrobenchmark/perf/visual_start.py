#!/usr/bin/env python3
"""Launch → visually complete time for screen recordings (see visual-start.sh). Needs ffmpeg; no Python packages."""
import statistics
import subprocess
import sys

W, H = 54, 117  # downscaled grey frames; ignores the status bar rows below
STATUS_ROWS = 4


def frames(path):
    # Frame timestamps (screenrecord writes variable frame rate)
    pts = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time",
                          "-of", "csv=p=0", path], capture_output=True, text=True, check=True).stdout.split()
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", f"scale={W}:{H},format=gray", "-fps_mode", "passthrough",
                          "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    size = W * H
    out = []
    for i, t in enumerate(pts):
        chunk = raw[i * size:(i + 1) * size]
        if len(chunk) < size:
            break
        out.append((float(t), chunk[STATUS_ROWS * W:]))
    return out


def diff(a, b):
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)


def analyse(path, threshold=2.0):
    # screenrecord only emits frames on change, so its first frame is the static home screen and the next change is
    # the launch (whatever its start-up lag was)
    fs = frames(path)
    first, last = fs[0][1], fs[-1][1]
    launch = next((t for t, f in fs if diff(f, first) > threshold), None)
    complete = None
    for t, f in reversed(fs):
        if diff(f, last) > threshold:
            break
        complete = t
    return launch, complete


def main():
    results = []
    for path in sys.argv[1:]:
        launch, complete = analyse(path)
        if launch is None or complete is None:
            print(f"{path}: couldn't find launch/complete")
            continue
        ms = (complete - launch) * 1000
        results.append(ms)
        print(f"{path}: launch {launch:.3f}s, complete {complete:.3f}s, launch→complete {ms:.0f} ms")
    if results:
        print(f"n={len(results)} median {statistics.median(results):.0f} ms, min {min(results):.0f}, max {max(results):.0f}")


if __name__ == "__main__":
    main()
