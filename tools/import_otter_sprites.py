#!/usr/bin/env python3
"""Import the otter sprite animations (idle, walk, posture stages) into the app.

Source: ~/dev/adfit/assets/characters/otter-exact/ (ChatGPT/Codex + sprite-gen)
  idle-expressive-v2/frames/frame-{000..019}.png          401×385, the master with an ear
                                                          twitch, tail swish and a blink
                                                          (the pack's lively default)
  sprite-gen/walk-expressive-v3/frames/frame-{000..005}.png 384² cells, 8 fps walk with
                                                          ear and tail motion
  posture-progressive-v2/frames/stage-{0..3}.png          401×385, neutral → forward head
                                                          (v2: the stronger, recommended bend)
  sleeping-exact/frames/frame-{000..015}.png              401×385, dozing breath loop
  greeting-front/frames/frame-{000..015}.png              401×385, front-facing wave
  stretch-variants-v2/overhead/frames/frame-{000..015}.png 401×385, overhead stretch

The three sets come at different canvas sizes and offsets, so every frame is re-seated
on one shared canvas: same character height, feet center at the same x, soles on the
same baseline. Switching idle → walk → slouch then never makes the otter jump.

The otter keeps the art's own colouring (no fur tones).

Writes Resources/OtterSprites.xcassets (Otter{State}{n}),
Resources/OtterHeads.xcassets (OtterHead, a square head crop for chips and the
widget), and tools/otter_sprites.json (canvas, anchors, timings).

    python3 tools/import_otter_sprites.py
"""
import json, shutil
from pathlib import Path
from PIL import Image

SRC = Path.home() / "dev/adfit/assets/characters/otter-exact"
APP = Path(__file__).resolve().parent.parent
OUT = APP / "Resources/OtterSprites.xcassets"
HEADS = APP / "Resources/OtterHeads.xcassets"

SETS = {
    "Idle": sorted((SRC / "idle-expressive-v2/frames").glob("frame-*.png")),
    "Walk": sorted((SRC / "sprite-gen/walk-expressive-v3/frames").glob("frame-*.png")),
    "Posture": sorted((SRC / "posture-progressive-v2/frames").glob("stage-*.png")),
    "Sleep": sorted((SRC / "sleeping-exact/frames").glob("frame-*.png")),
    "Greet": sorted((SRC / "greeting-front/frames").glob("frame-*.png")),
    "Stretch": sorted((SRC / "stretch-variants-v2/overhead/frames").glob("frame-*.png")),
}
# Sets drawn on the master's own 401×385 canvas share one scale and offset, so the
# head bends and breathing stay exactly as authored relative to the feet.
MASTER_SETS = {"Idle", "Posture", "Sleep"}
# Drawn at the master's scale but not registered to it: same scale, seated by their feet.
MASTER_SCALE_SETS = {"Greet", "Stretch"}
CANVAS = (400, 360)        # shared canvas, points at 1x (wide: the tail sweeps left)
HEIGHT = 300               # character height on the canvas
FEET_X, BASELINE = 232, 352

def alpha_bbox(im, t=40):
    return im.getchannel("A").point(lambda v: 255 if v > t else 0).getbbox()

def feet_center(im):
    """Center of the feet: opaque runs in the bottom 4% of the silhouette, ignoring the
    tail (which sweeps out to the left at floor level)."""
    x0, y0, x1, y1 = alpha_bbox(im)
    a = im.getchannel("A").load()
    w = x1 - x0
    xs = [x for y in range(y1 - max(2, (y1 - y0) // 25), y1)
          for x in range(x0 + int(w * 0.4), x1) if a[x, y] > 40]
    return (min(xs) + max(xs)) / 2 if xs else (x0 + x1) / 2

def scaled(im, scale):
    im = im.convert("RGBA")
    return im.resize((round(im.width * scale), round(im.height * scale)), Image.LANCZOS)

def offset_for(reference):
    """Where to paste so the reference's feet center lands on FEET_X and its soles on
    BASELINE. Applied to a whole set, so frames keep their authored motion (no
    per-frame re-centering jitter)."""
    x0, y0, x1, y1 = alpha_bbox(reference)
    return round(FEET_X - feet_center(reference)), round(BASELINE - y1)

def place(im, offset):
    out = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    out.alpha_composite(im, offset)
    return out

def write_set(name, img, catalog=None):
    d = (catalog or OUT) / f"{name}.imageset"
    d.mkdir(parents=True)
    img.save(d / f"{name}.png", optimize=True)
    (d / "Contents.json").write_text(json.dumps(
        {"images": [{"filename": f"{name}.png", "idiom": "universal"}],
         "info": {"author": "xcode", "version": 1}}))

for cat in (OUT, HEADS):
    if cat.exists():
        shutil.rmtree(cat)
    cat.mkdir(parents=True)
    (cat / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}))

master = Image.open(SRC / "source/otter-exact-master.png").convert("RGBA")
mx0, my0, mx1, my1 = alpha_bbox(master)
master_scale = HEIGHT / (my1 - my0)
master_offset = offset_for(scaled(master, master_scale))

seated = {}
for state, files in SETS.items():
    frames = [Image.open(f).convert("RGBA") for f in files]
    if state in MASTER_SETS:
        scale, offset = master_scale, master_offset
    elif state in MASTER_SCALE_SETS:
        scale = master_scale
        offset = offset_for(scaled(frames[0], scale))
    else:   # sprite-gen cells: own scale, seated by their first frame
        x0, y0, x1, y1 = alpha_bbox(frames[0])
        scale = HEIGHT / (y1 - y0)
        offset = offset_for(scaled(frames[0], scale))
    seated[state] = [place(scaled(f, scale), offset) for f in frames]

def head_box(frame):
    """Square around the head: from the ear tops down through the chin, centered on
    the head (the right-hand part of the silhouette's upper third)."""
    x0, y0, x1, y1 = alpha_bbox(frame)
    h = y1 - y0
    top = frame.crop((0, y0, frame.width, y0 + int(h * 0.36)))
    hx0, _, hx1, _ = alpha_bbox(top)
    side = int(max(hx1 - hx0, h * 0.36) * 1.08)
    cx = (hx0 + hx1) / 2
    return (int(cx - side / 2), y0 - int(side * 0.04), int(cx + side / 2), y0 - int(side * 0.04) + side)

HEAD_BOX = head_box(seated["Idle"][0])
for state, frames in seated.items():
    for i, f in enumerate(frames):
        write_set(f"Otter{state}{i}", f)
        if state == "Idle" and i == 0:
            write_set("OtterHead", f.crop(HEAD_BOX).resize((192, 192), Image.LANCZOS), HEADS)

def durations(path):
    return [f["duration_ms"] for f in json.loads((SRC / path).read_text())["frames"]]

meta = {
    "canvas": list(CANVAS), "feetX": FEET_X, "baseline": BASELINE, "height": HEIGHT,
    "idle": {"frames": len(seated["Idle"]),
             "durationsMs": durations("idle-expressive-v2/manifest.json")},
    "walk": {"frames": len(seated["Walk"]), "fps": 8},
    "posture": {"frames": len(seated["Posture"])},
    "sleep": {"frames": len(seated["Sleep"]),
              "durationsMs": durations("sleeping-exact/manifest.json")},
    "greet": {"frames": len(seated["Greet"]), "durationsMs": durations("greeting-front/manifest.json")},
    "stretch": {"frames": len(seated["Stretch"]),
                "durationsMs": durations("stretch-variants-v2/overhead/manifest.json")},
    "headBox": list(HEAD_BOX),
}
(APP / "tools/otter_sprites.json").write_text(json.dumps(meta, indent=1))
print(f"{sum(len(v) for v in seated.values())} frames → {OUT.name}")
