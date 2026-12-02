#!/usr/bin/env python3
"""The Mac App Store screenshots, stage 1: the Mac app's own windows.

  python3 mac-capture.py [--only <text>] [--no-build]
  python3 compose.py --mac            # stage 2: captions and background

Each folder in mac-scenes/ is one screenshot, as for iOS (scenes/), with a
scene.md of `key: value` lines:

  headline     the caption (compose.py)
  show         book, home or none (a card with the icon and caption only)
  book         (book) the book, as <folder>/<file> from library.json
  folder       (home) the folder Home opens on
  favourites   (home) books marked as favourites, separated by |
  settings     settings to start from (PLATEN_TEST_SETTINGS), such as
               appearance=light,pageLayout=two
  steps        the Debug build's scripted steps (scripts/run-debug.sh), one
               a second, separated by |; "@wait" waits a second, and
               "<step>*N" repeats a step N times. End with @snapwindows.

The sample books are copied (as APFS clones, so no space is used) into
~/Books as the folders in library.json, so Home shows the same folder names
as on iOS and a path a reader's might have; ~/Books is removed at the end
(and the run refuses to start if you have a ~/Books of your own). Each scene runs the Debug Mac app through
scripts/run-debug.sh in a 1280 × 800 window, with its data in a throwaway
place, read aloud muted, and keeps the window's snapshot (2560 × 1600) as
build/raw/mac/<scene>.png. Glass does not draw offscreen, so the snapshots
show the materials that stand in for it.

run-debug.sh quits any running copy of Platen Reader first.
"""

import argparse
import glob
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
BUILD = os.path.join(HERE, "build")
# Home shows a folder's path under its name, so the library goes where a
# reader's might be, ~/Books, made for the run and removed after it (left
# alone, and the run stopped, if a ~/Books of your own is there).
LIBRARY = os.path.expanduser("~/Books")
MARKER = os.path.join(LIBRARY, ".platen-screenshots")
RAW = os.path.join(BUILD, "raw", "mac")
SNAPS = os.path.join(ROOT, "build", "snaps")
WINDOW = "1280x800"


def read_scene(folder):
    scene = {"id": os.path.basename(folder)}
    with open(os.path.join(folder, "scene.md"), encoding="utf-8") as f:
        for line in f:
            line = line.split(" #", 1)[0].strip()
            if ":" in line and not line.startswith("#"):
                key, value = line.split(":", 1)
                scene[key.strip()] = value.strip()
    return scene


def make_library(source):
    """The sample library as library.json's folders, cloned (cp -c)."""
    with open(os.path.join(HERE, "library.json"), encoding="utf-8") as f:
        folders = {k: v for k, v in json.load(f).items() if not k.startswith("_")}
    if os.path.exists(LIBRARY) and not os.path.exists(MARKER):
        sys.exit(f"{LIBRARY} exists and is not this script's: move it aside first")
    shutil.rmtree(LIBRARY, ignore_errors=True)
    os.makedirs(LIBRARY)
    open(MARKER, "w").close()
    for name, books in folders.items():
        os.makedirs(os.path.join(LIBRARY, name))
        for entry in books:
            book, copy = (entry, os.path.basename(entry)) if isinstance(entry, str) else (entry[0], entry[1])
            subprocess.run(["cp", "-c", os.path.join(source, book), os.path.join(LIBRARY, name, copy)], check=True)


def steps(scene):
    """The scene's steps for PLATEN_STEPS: "@wait" becomes a step that does
    nothing (one second), and "<step>*N" N of that step."""
    out = []
    for step in (s.strip() for s in scene.get("steps", "").split("|")):
        if not step:
            continue
        count = 1
        if "*" in step and step.rsplit("*", 1)[1].isdigit():
            step, count = step.rsplit("*", 1)[0], int(step.rsplit("*", 1)[1])
        out += ["0" if step == "@wait" else step] * count
    return [f"@resize:{WINDOW}"] + out


def capture(scene):
    env = dict(os.environ, PLATEN_MUTE_READ_ALOUD="1", PLATEN_WAIT="8")
    if scene.get("settings"):
        env["PLATEN_TEST_SETTINGS"] = scene["settings"]
    book = ""
    if scene["show"] == "book":
        book = os.path.join(LIBRARY, scene["book"])
        script = steps(scene)
    else:
        # Home: no book; the window is saved by itself once its covers load.
        env["PLATEN_FOLDER_PATH"] = os.path.join(LIBRARY, scene["folder"])
        env["PLATEN_HOME_FAVOURITES"] = "|".join(os.path.join(LIBRARY, p.strip())
                                                 for p in scene.get("favourites", "").split("|") if p.strip())
        env["PLATEN_HOME_TAB"] = "home"
        script = ["@snapwindows"]
    shutil.rmtree(SNAPS, ignore_errors=True)
    subprocess.run([os.path.join(ROOT, "scripts", "run-debug.sh"), book, ";".join(script)],
                   env=env, check=True, stdout=subprocess.DEVNULL)
    pattern = "home-settled-window-*.png" if scene["show"] == "home" else "*-window-0-*.png"
    found = sorted(glob.glob(os.path.join(SNAPS, pattern)))
    if not found:
        sys.exit(f"{scene['id']}: no window snapshot in {SNAPS}")
    os.makedirs(RAW, exist_ok=True)
    out = os.path.join(RAW, scene["id"] + ".png")
    shutil.copy(found[-1], out)
    print(f"  {os.path.relpath(out, HERE)}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", default="")
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--library", default=os.environ.get(
        "PLATEN_SAMPLE_LIBRARY", os.path.join(HERE, "..", "sample-library")))
    args = parser.parse_args()
    if not args.no_build:
        subprocess.run(["xcodebuild", "-project", os.path.join(ROOT, "PlatenReader.xcodeproj"), "-scheme",
                        "PlatenReader", "-configuration", "Debug", "-derivedDataPath",
                        os.path.join(ROOT, "build", "DerivedData"), "-quiet", "build"], check=True)
    make_library(os.path.abspath(args.library))
    root = os.path.join(HERE, "mac-scenes")
    try:
        for name in sorted(os.listdir(root)):
            scene = read_scene(os.path.join(root, name))
            if args.only in name and scene.get("show") in ("book", "home"):
                print(f"{name}…", flush=True)
                capture(scene)
    finally:
        shutil.rmtree(LIBRARY, ignore_errors=True)


if __name__ == "__main__":
    main()
