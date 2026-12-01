#!/usr/bin/env python3
"""The App Store app preview (the video shown before the screenshots):
Home, a tap on a folder, a tap on a book, a tap that shows the controls, a
tap on the speaker, and a few seconds of read aloud.

Three stages:

  record-preview.py prepare [--library <folder>]
      Our own iPhone simulator ("Platen Screenshots iPhone", as capture.py),
      erased and booted with a clean status bar, the sample library copied in
      and Home set up as on the "No library to maintain" screenshot; then the
      app started on Home, with read aloud's natural voice already chosen
      (so the speaker reads at once, with no question first). Leaves it
      running.

  record-preview.py record
      Records the simulator's screen to build/preview/raw.mov until Return is
      pressed. Do the taps meanwhile, in the Simulator or with Claude's
      simulator tool, and write down when each one was (seconds from the
      start of the recording) and where (in points) in build/preview/taps.json:
        {"taps": [{"t": 3.2, "x": 220, "y": 410}, …],
         "keep": [[0.0, 4.0], [5.1, 9.0], …]}
      "keep" lists the stretches of the recording to use, in order (the
      waits between taps cut short); tap times are in the recording's time.

  record-preview.py edit
      Makes build/preview/preview.mp4 from them: the kept stretches joined,
      a soft circle where each tap was (the Simulator's recording shows no
      finger), scaled to 886 × 1920 (Apple's size for the large iPhones),
      30 fps H.264 with a silent stereo AAC track, 15 to 30 seconds.

App Store Connect: App Previews and Screenshots › iPhone 6.9" Display; an
app preview always comes before the screenshots.
"""

import argparse
import importlib.util
import json
import os
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "build", "preview")
SIZE = (886, 1920)
POINTS_WIDE = 440          # the iPhone 18 Pro Max's screen, in points
FPS = 30

spec = importlib.util.spec_from_file_location("capture", os.path.join(HERE, "capture.py"))
capture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)


def prepare(library):
    udid = capture.simulator("iphone")
    capture.fresh_boot(udid)
    container, folders = capture.install(udid, capture.APP, library)
    scene = capture.read_scene(os.path.join(HERE, "scenes", "02-folders"))
    # Home as on the screenshot (folders connected, favourites marked).
    documents = os.path.join(container, "Documents")
    for name in reversed(folders):
        print(f"  connecting “{name}”…", flush=True)
        capture.launch(udid, container, {"PLATEN_FOLDER_PATH": os.path.join(documents, name)})
        time.sleep(12)
    favourites = [os.path.join(documents, p.strip()) for p in scene.get("favourites", "").split("|") if p.strip()]
    capture.launch(udid, container, {"PLATEN_ADD_FAVOURITES": "|".join(favourites)})
    time.sleep(10)
    # On Home, with the controls hiding themselves as usual, and the natural
    # voice chosen (the one-time note about voices taken as read).
    capture.launch(udid, container, {
        "PLATEN_KEEP_CONTROLS": "",
        "PLATEN_TEST_SETTINGS": "readAloudChoice=kokoro,readAloudVoiceNoteShown.en=1",
    })
    time.sleep(8)
    capture.clean_status_bar(udid)
    print(f"Ready on Home: {udid}")


def record():
    udid = capture.simulator("iphone")
    os.makedirs(OUT, exist_ok=True)
    raw = os.path.join(OUT, "raw.mov")
    process = subprocess.Popen(["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--force", raw])
    input("Recording: press Return to stop. ")
    process.send_signal(signal.SIGINT)
    process.wait()
    print(raw)


def edit():
    raw = os.path.join(OUT, "raw.mov")
    with open(os.path.join(OUT, "taps.json"), encoding="utf-8") as f:
        plan = json.load(f)
    width = int(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                                         "-show_entries", "stream=width", "-of", "csv=p=0", raw]).strip())
    scale = width / POINTS_WIDE  # pixels per point in the recording
    # The tap circle: a grey dot with a white edge (as iOS's own touch
    # indicator), seen on white pages and dark covers alike; drawn once.
    ring = os.path.join(OUT, "ring.png")
    ring_size = int(56 * scale)
    subprocess.run(["swift", "-e", f"""
import AppKit
let s = CGFloat({ring_size})
let image = NSImage(size: NSSize(width: s, height: s), flipped: false) {{ rect in
    NSColor(white: 0.45, alpha: 0.5).setFill()
    NSBezierPath(ovalIn: rect.insetBy(dx: s * 0.08, dy: s * 0.08)).fill()
    NSColor(white: 1, alpha: 0.85).setStroke()
    let ring = NSBezierPath(ovalIn: rect.insetBy(dx: s * 0.08, dy: s * 0.08)); ring.lineWidth = s * 0.04; ring.stroke()
    return true
}}
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "{ring}"))
"""], check=True)

    # Circles over the raw recording, then the kept stretches joined.
    # A constant frame rate first: the Simulator records only when the
    # screen changes, so a still screen is one frame, and a circle drawn on
    # it would stay for as long as the screen did.
    chain = [f"[0:v]fps={FPS}[cfr0]"]
    last = "[cfr0]"
    for i, tap in enumerate(plan["taps"]):
        x = tap["x"] * scale - ring_size / 2
        y = tap["y"] * scale - ring_size / 2
        start, end = tap["t"] - 0.05, tap["t"] + 0.35
        chain.append(f"{last}[1:v]overlay=x={x:.0f}:y={y:.0f}:enable='between(t,{start:.2f},{end:.2f})'[t{i}]")
        last = f"[t{i}]"
    keep = plan["keep"]
    chain.append(f"{last}split={len(keep)}" + "".join(f"[s{i}]" for i in range(len(keep))))
    for i, (a, b) in enumerate(keep):
        chain.append(f"[s{i}]trim=start={a}:end={b},setpts=PTS-STARTPTS[k{i}]")
    chain.append("".join(f"[k{i}]" for i in range(len(keep))) + f"concat=n={len(keep)}:v=1:a=0[joined]")
    # 886 × 1920: the recording's shape is a hair taller (1320 × 2868), so
    # it is scaled to the width and the extra few rows cut from the bottom.
    chain.append(f"[joined]scale={SIZE[0]}:-2:flags=lanczos,crop={SIZE[0]}:{SIZE[1]}:0:0,setsar=1,format=yuv420p[v]")
    total = sum(b - a for a, b in keep)
    if not 15 <= total <= 30:
        sys.exit(f"The kept stretches last {total:.1f} s; an app preview must last 15 to 30 s")
    out = os.path.join(OUT, "preview.mp4")
    subprocess.run([
        "ffmpeg", "-y", "-v", "error", "-i", raw, "-i", ring,
        "-f", "lavfi", "-t", f"{total:.3f}", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
        "-filter_complex", ";".join(chain), "-map", "[v]", "-map", "2:a",
        "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M",
        "-bufsize", "11M", "-x264-params", "nal-hrd=cbr", "-r", str(FPS), "-c:a", "aac", "-b:a", "256k", "-shortest",
        "-movflags", "+faststart", out], check=True)
    print(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("stage", choices=["prepare", "record", "edit"])
    parser.add_argument("--library", default=os.environ.get(
        "PLATEN_SAMPLE_LIBRARY", os.path.join(HERE, "..", "sample-library")))
    args = parser.parse_args()
    if args.stage == "prepare":
        prepare(os.path.abspath(args.library))
    elif args.stage == "record":
        record()
    else:
        edit()


if __name__ == "__main__":
    main()
