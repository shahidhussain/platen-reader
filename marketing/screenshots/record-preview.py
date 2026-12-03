#!/usr/bin/env python3
"""The App Store app preview (the video shown before the screenshots):
Home, a tap on a folder, a tap on a book, a tap that shows the controls, a
tap on the speaker, and a few seconds of read aloud, heard in the natural
voice.

Three stages:

  record-preview.py prepare [--library <folder>]
      Our own iPhone simulator ("Platen Screenshots iPhone", as capture.py),
      erased and booted with a clean status bar, the sample library copied in
      and Home set up as on the "No library to maintain" screenshot; then the
      app started on Home, with read aloud's natural voice already chosen
      (so the speaker reads at once, with no question first), muted, and
      saving what it says to a file in the app's tmp folder (the
      Simulator's screen recording has no sound). Leaves it running.

  record-preview.py record
      Records the simulator's screen to build/preview/raw.mov until Return is
      pressed. Do the taps meanwhile, in the Simulator or with Claude's
      simulator tool. Then write build/preview/plan.json, all in seconds:
        {"keep": [[0.3, 4.9], [7.6, 10.7], …],
         "voice": [{"from": 0.35, "to": 1.5, "at": 13.3}, …]}
      "keep" lists the stretches of the recording to use, in order (the
      waits between taps cut short). "voice" lists the pieces of the saved
      voice to use: from and to in the voice file, and "at" the moment in
      the recording it belongs to (when the first word of the piece is
      underlined). The Simulator makes speech far more slowly than a phone,
      so it can fall silent for seconds between sentences: cut those waits
      from both, a piece of voice per sentence or run of sentences.
      Read "at" from frames decoded from the start of raw.mov (as edit
      does), never from a seek such as `ffmpeg -ss 20 -i raw.mov`: the
      recording only has a frame when the screen changes, so a seek can
      land a second or so away from the time asked for, and the voice
      then runs ahead of the underline or behind it. In the voice file the
      start of each sentence shows as the end of a silence (ffmpeg's
      silencedetect); place each piece so that moment meets the frame
      where the sentence's first word is first underlined.

  record-preview.py edit
      Makes build/preview/preview.mp4 from them: the kept stretches joined,
      scaled to 886 × 1920 (Apple's size for the large iPhones), 30 fps
      H.264, with the pieces of saved voice laid where they belong, as a
      stereo AAC track, 15 to 30 seconds. No marks where
      the taps were: a viewer would not know what they meant.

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


def scene_book():
    """The book the video reads: the "Listen" screenshot's."""
    return capture.read_scene(os.path.join(HERE, "scenes", "01-voice"))["book"]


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
    # Jane Eyre a third of the way in (as on the "Listen" screenshot), so it
    # opens on a page of text rather than its cover; then closed, to Home.
    capture.launch(udid, container, {"PLATEN_OPEN_PATH": os.path.join(documents, scene_book())},
                   ["platen.view.goToFraction(0.3)", "@wait", "@wait", "@close"])
    time.sleep(25)
    # On Home, with the controls hiding themselves as usual, and the natural
    # voice chosen (the one-time note about voices taken as read).
    voice = os.path.join(container, "tmp", "voice.caf")
    if os.path.exists(voice):
        os.remove(voice)
    capture.launch(udid, container, {
        "PLATEN_TEST_SETTINGS": "readAloudChoice=kokoro,readAloudVoiceNoteShown.en=1",
        "PLATEN_MUTE_READ_ALOUD": "1",
        "PLATEN_SAVE_READ_ALOUD": voice,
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
    with open(os.path.join(OUT, "plan.json"), encoding="utf-8") as f:
        plan = json.load(f)
    udid = capture.simulator("iphone")
    container = subprocess.check_output(["xcrun", "simctl", "get_app_container", udid,
                                         capture.BUNDLE, "data"], text=True).strip()
    voice = os.path.join(container, "tmp", "voice.caf")
    if not os.path.exists(voice):
        sys.exit(f"{voice} is missing: run prepare, then read aloud while recording")

    # The kept stretches joined. A constant frame rate first: the Simulator
    # records only when the screen changes, so a still screen is one frame.
    keep = plan["keep"]
    chain = [f"[0:v]fps={FPS},split={len(keep)}" + "".join(f"[s{i}]" for i in range(len(keep)))]
    for i, (a, b) in enumerate(keep):
        chain.append(f"[s{i}]trim=start={a}:end={b},setpts=PTS-STARTPTS[k{i}]")
    chain.append("".join(f"[k{i}]" for i in range(len(keep))) + f"concat=n={len(keep)}:v=1:a=0[joined]")
    # 886 × 1920: the recording's shape is a hair taller (1320 × 2868), so
    # it is scaled to the width and the extra few rows cut from the bottom.
    chain.append(f"[joined]scale={SIZE[0]}:-2:flags=lanczos,crop={SIZE[0]}:{SIZE[1]}:0:0,setsar=1,format=yuv420p[v]")
    total = sum(b - a for a, b in keep)
    if not 15 <= total <= 30:
        sys.exit(f"The kept stretches last {total:.1f} s; an app preview must last 15 to 30 s")

    # The voice: each piece moved to where its moment in the recording
    # falls in the joined video, mixed, at a steady loudness, faded out at
    # the end, as stereo at 48 kHz.
    def joined_time(t):
        before = 0.0
        for a, b in keep:
            if a <= t < b:
                return before + t - a
            before += b - a
        sys.exit(f"{t} s is not in a kept stretch")
    pieces = plan["voice"]
    chain.append(f"[1:a]asplit={len(pieces)}" + "".join(f"[v{i}]" for i in range(len(pieces))))
    for i, piece in enumerate(pieces):
        delay = int(joined_time(piece["at"]) * 1000)
        chain.append(f"[v{i}]atrim={piece['from']}:{piece['to']},asetpts=PTS-STARTPTS,"
                     f"adelay={delay}[p{i}]")
    chain.append("".join(f"[p{i}]" for i in range(len(pieces))) +
                 f"amix=inputs={len(pieces)}:normalize=0,loudnorm=I=-16:TP=-1.5,aresample=48000,"
                 f"pan=stereo|c0=c0|c1=c0,apad,atrim=0:{total:.3f},"
                 f"afade=t=out:st={total - 0.6:.3f}:d=0.6[a]")

    out = os.path.join(OUT, "preview.mp4")
    subprocess.run([
        # Only the voice file's first minutes are read: the app keeps adding
        # silence to it for as long as it runs, so it can grow to gigabytes.
        "ffmpeg", "-y", "-v", "error", "-i", raw, "-t", "300", "-i", voice,
        "-filter_complex", ";".join(chain), "-map", "[v]", "-map", "[a]",
        "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M",
        "-bufsize", "11M", "-x264-params", "nal-hrd=cbr", "-r", str(FPS), "-c:a", "aac", "-b:a", "256k",
        "-ar", "48000", "-t", f"{total:.3f}", "-movflags", "+faststart", out], check=True)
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
