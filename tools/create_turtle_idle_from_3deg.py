#!/usr/bin/env python3
"""Create TurtleIdle0…19 from the authored approximately-3° turtle.

TurtlePosture9 is the first posture drawing at about three degrees of forward
deviation. The old idle sheet came from a separate turtle illustration, so it
looked like a character swap when the live posture crossed into that range.
This keeps Posture9 as the exact visual master and adds only a tiny grounded
breathing motion. The feet baseline and shared 800×720 canvas stay unchanged.
"""

from pathlib import Path
import math

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Resources" / "SpeciesSprites.xcassets"
SPECIES = "Turtle"
MASTER_INDEX = 9
FRAME_COUNT = 20
CANVAS = (800, 720)


def asset(state: str, index: int) -> Path:
    name = f"{SPECIES}{state}{index}"
    return CATALOG / f"{name}.imageset" / f"{name}.png"


def visible_box(image: Image.Image) -> tuple[int, int, int, int]:
    return image.getchannel("A").getbbox() or (0, 0, *CANVAS)


def make_frame(master: Image.Image, phase: float, baseline: int) -> Image.Image:
    # A restrained 0.6% breath keeps the pose alive without inventing a new
    # silhouette. Scale around the feet so the companion never appears to float.
    sx = 1.0 + 0.0015 * math.sin(phase)
    sy = 1.0 + 0.0060 * math.sin(phase)
    scaled = master.resize((round(CANVAS[0] * sx), round(CANVAS[1] * sy)), Image.Resampling.BICUBIC)

    box = visible_box(scaled)
    # Keep the 3° turtle centered on the same rig and pin the soles to Posture9.
    x = round((CANVAS[0] - scaled.width) / 2)
    y = baseline - box[3]
    output = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    output.alpha_composite(scaled, (x, y))
    # Give the idle turtle the same open, round-eyed expression as TurtleHead.
    # The original 3° master only had narrow sleepy-looking eye shapes, so the idle
    # loop read as a smile with closed eyes. These circles are intentionally subtle
    # and stay on the shared 3° canvas.
    draw = ImageDraw.Draw(output)
    ink = (94, 68, 39, 255)
    for cx, cy, radius in ((451, 214, 15), (589, 204, 15)):
        draw.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=ink)
        draw.ellipse((cx - 7, cy - 8, cx - 2, cy - 3), fill=(238, 224, 194, 255))
    return output


def main() -> None:
    master = Image.open(asset("Posture", MASTER_INDEX)).convert("RGBA")
    baseline = visible_box(master)[3]
    for index in range(FRAME_COUNT):
        phase = index / FRAME_COUNT * 2 * math.pi
        make_frame(master, phase, baseline).save(asset("Idle", index), optimize=True)
    print(f"Created {SPECIES} Idle0–Idle{FRAME_COUNT - 1} from {SPECIES}Posture{MASTER_INDEX} (~3°)")


if __name__ == "__main__":
    main()
