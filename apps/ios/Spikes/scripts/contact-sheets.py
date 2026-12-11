"""Builds one contact sheet per screen family from screenshots/headers/<screen>-<A|B>-<variant>.png.

A on the left, B on the right, one row per variant. Two variants per sheet keeps each under ~2400 px tall at a
readable scale, so every family gets `<family>-1.png` (light, dark) and `<family>-2.png` (he, telaviv).
Run from the repo root: python3 -I apps/ios/Spikes/scripts/contact-sheets.py (needs Pillow).
"""

import pathlib

from PIL import Image, ImageDraw, ImageFont

shots = pathlib.Path(__file__).resolve().parent.parent / "screenshots" / "headers"
out = shots / "contact-sheets"
out.mkdir(exist_ok=True)

# family: (file name, [(screen, column label)])
families = {
    "route-list": [("routeList", "top"), ("routeListScrolled", "scrolled")],
    "route-details": [("routeDetails", "top"), ("routeDetailsScrolled", "scrolled")],
    "settings": [("settings", "root"), ("appearance", "pushed: Appearance")],
    "form-sheet": [("filter", "Filter sheet")],
}
variant_pages = [["light", "dark"], ["he", "telaviv"]]
variant_labels = {"light": "Light, English", "dark": "Dark, English", "he": "Hebrew (RTL)", "telaviv": "Tel Aviv theme"}
styles = {"A": "A: opaque themed", "B": "B: iOS 26 glass"}

shot_height = 1040
gap, group_gap, header, row_label = 24, 80, 110, 60
title_font = ImageFont.load_default(size=44)
label_font = ImageFont.load_default(size=34)

for family, screens in families.items():
    for page, variants in enumerate(variant_pages, start=1):
        sample = Image.open(shots / f"{screens[0][0]}-A-{variants[0]}.png")
        shot_width = round(sample.width * shot_height / sample.height)
        group_width = len(screens) * shot_width + (len(screens) - 1) * gap
        width = gap + group_width + group_gap + group_width + gap
        height = header + len(variants) * (row_label + shot_height + gap) + gap
        sheet = Image.new("RGB", (width, height), (40, 40, 44))
        draw = ImageDraw.Draw(sheet)

        for index, style in enumerate("AB"):
            x = gap + index * (group_width + group_gap)
            draw.text((x, 20), styles[style], fill="white", font=title_font)
            for column, (_, label) in enumerate(screens):
                if len(screens) > 1:
                    draw.text((x + column * (shot_width + gap), 70), label, fill=(190, 190, 190), font=label_font)

        y = header
        for variant in variants:
            draw.text((gap, y + 10), variant_labels[variant], fill=(255, 214, 10), font=label_font)
            y += row_label
            for index, style in enumerate("AB"):
                x = gap + index * (group_width + group_gap)
                for screen, _ in screens:
                    image = Image.open(shots / f"{screen}-{style}-{variant}.png").convert("RGB")
                    sheet.paste(image.resize((shot_width, shot_height), Image.LANCZOS), (x, y))
                    x += shot_width + gap
            y += shot_height + gap

        path = out / f"{family}-{page}.png"
        sheet.save(path, optimize=True)
        print(path, sheet.size)
