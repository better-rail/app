"""Combines each <screen>-A-<variant>.png / <screen>-B-<variant>.png pair into side-by-side/<screen>-<variant>.png.

Run from the repo root: python3 -I apps/ios/Spikes/scripts/side-by-side.py (needs Pillow).
"""

import pathlib
import re

from PIL import Image, ImageDraw, ImageFont

shots = pathlib.Path(__file__).resolve().parent.parent / "screenshots" / "headers"
out = shots / "side-by-side"
out.mkdir(exist_ok=True)

labels = {"A": "A: opaque themed header", "B": "B: iOS 26 glass header"}
scale, gap, label_height = 0.5, 40, 90
font = ImageFont.load_default(size=40)

for a_path in sorted(shots.glob("*-A-*.png")):
    screen, variant = re.match(r"(.+)-A-(.+)\.png", a_path.name).groups()
    b_path = shots / f"{screen}-B-{variant}.png"
    if not b_path.exists():
        continue
    images = [Image.open(p).convert("RGB") for p in (a_path, b_path)]
    images = [im.resize((int(im.width * scale), int(im.height * scale)), Image.LANCZOS) for im in images]
    width = sum(im.width for im in images) + gap * 3
    height = max(im.height for im in images) + label_height + gap
    canvas = Image.new("RGB", (width, height), (128, 128, 128))
    draw = ImageDraw.Draw(canvas)
    x = gap
    for style, im in zip("AB", images):
        draw.text((x, 25), labels[style], fill="white", font=font)
        canvas.paste(im, (x, label_height))
        x += im.width + gap
    canvas.save(out / f"{screen}-{variant}.png", optimize=True)
    print(out / f"{screen}-{variant}.png")
