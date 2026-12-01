#!/usr/bin/env python3
"""The App Store product page's "Header and Search Results" pictures
(iOS and iPadOS 27 and later), flat RGB PNGs in both sizes App Store Connect
takes:

- universal.png, 5244 × 2950 (16:9): one picture for the product page header
  and search results (and the App Store and Games tabs, if featured).
- header-21x9.png, 3840 × 1646 (21:9): the product page header only.

Where things may go. Apple gives each a small "art safe area", kept on every
device and in every placement: universal 1402 × 962 at (1921, 660); 21:9
1646 × 661 at (1097, 493). The iPhone's product page shows much more than
that, but not all: the first header (an iPad and the words across nearly
the whole width, 30 Nov 2026) came out on an iPhone cut at both sides,
"Platen Reader" losing its first letters. Measured from that screenshot, an
iPhone shows about the middle 4000 px of the universal picture's width, from
its top to about 2230 px down, with the back and share buttons over its top
corners. So everything sits in a block centred on the safe area and well
inside what the iPhone shows (CONTENT below), and only the background goes
to the edges.

What it shows: on warm charcoal, the app icon, "Platen Reader" and one phrase,
beside an iPhone reading Zoe and Zephy (page 15, light, ambient light on, the
controls showing). That page is captured from the app first:

  python3 capture.py --device iphone --scenes header-scenes --library <sample-library>

which saves build/raw/iphone/header.png (the scene is header-scenes/header).

Usage: python3 make-header.py
Writes build/header/universal.png and header-21x9.png, and for each a preview
(preview-<name>.png): the iPhone's view, with Apple's safe area outlined.
"""

import os
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")
OUT = os.path.join(BUILD, "header")

PHRASE = "Listen to your books<br>like an audiobook.<br>No tracking, always free."

# For each picture: its size; Apple's art safe area (x, y, w, h); the block
# everything is laid out in (x, y, w, h); and roughly what an iPhone's
# product page shows of it (x, y, w, h), for the preview.
PICTURES = {
    "universal": {
        "size": (5244, 2950),
        "safe": (1921, 660, 1402, 962),
        "content": (1322, 520, 2600, 1440),
        "iphone": (622, 0, 4000, 2230),
    },
    "header-21x9": {
        "size": (3840, 1646),
        "safe": (1097, 493, 1646, 661),
        "content": (820, 300, 2200, 1100),
        # The 21:9 picture cropped to the iPhone's shape (about 16:9.5), centred.
        "iphone": (530, 0, 2780, 1646),
    },
}


def page_html(picture):
    """The page, laid out at half size in CSS pixels (WebKit draws at 2× on a
    Retina Mac)."""
    w, h = (v / 2 for v in picture["size"])
    cx, cy, cw, ch = (v / 2 for v in picture["content"])
    sx, sy, sw, sh = (v / 2 for v in picture["safe"])
    # Sizes follow the block's height, so both pictures look alike.
    screen_h = ch * 0.94
    screen_w = screen_h * 1320 / 2868
    bezel = screen_w * 0.034
    radius = screen_w * 0.14
    icon = ch * 0.19
    title = ch * 0.135
    phrase = ch * 0.058
    # A warm glow behind the iPhone, at the safe area's middle.
    glow_x = (sx + sw / 2) / w * 100
    glow_y = (sy + sh / 2) / h * 100
    return f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>
@font-face {{ font-family: 'IBM Plex Sans'; font-weight: 600; src: url('../fonts/IBMPlexSans-SemiBold.ttf'); }}
@font-face {{ font-family: 'IBM Plex Sans'; font-weight: 400; src: url('../fonts/IBMPlexSans-Regular.ttf'); }}
html, body {{ margin: 0; width: {w}px; height: {h}px; overflow: hidden; }}
body {{
  /* Warm charcoal, as on the closing screenshots (palette.json 04), so the
     Honey icon stands out. */
  background: radial-gradient(ellipse 40% 60% at {glow_x:.1f}% {glow_y:.1f}%, #4a4743 0%, #2e2c29 50%, #1b1a18 100%);
  font-family: 'IBM Plex Sans', -apple-system, sans-serif; color: #f5ecd7;
}}
.stage {{ position: absolute; left: {cx}px; top: {cy}px; width: {cw}px; height: {ch}px;
  display: flex; align-items: center; justify-content: center; gap: {cw * 0.07:.1f}px; }}
.words {{ display: flex; flex-direction: column; align-items: flex-start; }}
.icon {{ width: {icon:.1f}px; height: {icon:.1f}px; border-radius: {icon * 0.2237:.1f}px;
  box-shadow: 0 {icon * 0.06:.1f}px {icon * 0.18:.1f}px rgba(0, 0, 0, 0.5); margin-bottom: {icon * 0.22:.1f}px; }}
h1 {{ font-weight: 600; font-size: {title:.1f}px; line-height: 1; letter-spacing: -0.02em; margin: 0 0 {title * 0.28:.1f}px; white-space: nowrap; }}
p {{ font-weight: 400; font-size: {phrase:.1f}px; line-height: 1.22; margin: 0; color: #e0c48f; white-space: nowrap; }}
.device {{ padding: {bezel:.1f}px; background: #1d1a16; border-radius: {radius + bezel:.1f}px;
  box-shadow: 0 0 0 2px #3a332b, 0 {screen_h * 0.03:.1f}px {screen_h * 0.08:.1f}px rgba(0, 0, 0, 0.55); flex: none; }}
.device img {{ display: block; width: {screen_w:.1f}px; height: {screen_h:.1f}px; border-radius: {radius:.1f}px; }}
</style></head><body><div class="stage">
<div class="words"><img class="icon" src="icon.png"><h1>Platen Reader</h1><p>{PHRASE}</p></div>
<div class="device"><img src="page.png"></div>
</div></body></html>
"""


def outline(picture, box, colour, width):
    x, y, w, h = box
    draw = ImageDraw.Draw(picture)
    for i in range(width):
        draw.rectangle((x + i, y + i, x + w - 1 - i, y + h - 1 - i), outline=colour)


def make(name, spec):
    html_path = os.path.join(OUT, f"{name}.html")
    with open(html_path, "w", encoding="utf-8") as f:
        f.write(page_html(spec))
    size = spec["size"]
    snapshot = os.path.join(OUT, "snapshot.png")
    subprocess.run(["swift", os.path.join(HERE, "render.swift"), html_path,
                    str(size[0] // 2), str(size[1] // 2), snapshot], check=True)
    picture = Image.open(snapshot).convert("RGB")   # no alpha channel
    os.remove(snapshot)
    if picture.size != size:
        picture = picture.resize(size, Image.LANCZOS)
    out = os.path.join(OUT, f"{name}.png")
    picture.save(out)

    # The preview: what an iPhone shows, with Apple's safe area in red.
    preview = picture.copy()
    outline(preview, spec["safe"], (200, 40, 40), max(6, size[0] // 400))
    x, y, w, h = spec["iphone"]
    preview = preview.crop((x, y, x + w, y + h))
    preview.thumbnail((1600, 1600))
    preview.save(os.path.join(OUT, f"preview-{name}.png"))
    print(out)


def main():
    raw = os.path.join(BUILD, "raw", "iphone", "header.png")
    icon = os.path.join(HERE, "..", "..", "PlatenReader iOS", "Sources", "Assets.xcassets",
                        "AppIcon.appiconset", "AppIcon-1024.png")
    if not os.path.exists(raw):
        sys.exit(f"{raw} is missing: run capture.py --device iphone --scenes header-scenes first")
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)   # no pictures left from an older layout
    os.makedirs(OUT)
    # The fonts beside the page (compose.py may not have run yet).
    os.makedirs(os.path.join(BUILD, "fonts"), exist_ok=True)
    for font in ("IBMPlexSans-SemiBold.ttf", "IBMPlexSans-Regular.ttf"):
        shutil.copy(os.path.join(HERE, "fonts", font), os.path.join(BUILD, "fonts", font))
    Image.open(raw).convert("RGB").save(os.path.join(OUT, "page.png"))
    Image.open(icon).convert("RGB").save(os.path.join(OUT, "icon.png"))
    for name, spec in PICTURES.items():
        make(name, spec)


if __name__ == "__main__":
    main()
