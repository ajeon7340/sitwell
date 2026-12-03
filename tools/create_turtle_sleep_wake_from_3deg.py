#!/usr/bin/env python3
"""Create turtle Sleep/Wake sheets from the same approximately-3° turtle master.

The previous turtle sleep art came from a separate curled illustration and changed
the character's proportions. These frames keep TurtlePosture9's shell, face, body,
colors, and line treatment, then use a restrained recline for sleep and a continuous
recovery back to the neutral 3° drawing for wake-up.
"""

from pathlib import Path
import math

import numpy as np
from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Resources" / "SpeciesSprites.xcassets"
SPECIES = "Turtle"
CANVAS = (800, 720)
FRAME_COUNT = 16


def asset(state: str, index: int) -> Path:
    name = f"{SPECIES}{state}{index}"
    return CATALOG / f"{name}.imageset" / f"{name}.png"


def visible_box(image: Image.Image) -> tuple[int, int, int, int]:
    return image.getchannel("A").getbbox() or (0, 0, *CANVAS)


def sleepy_master(master: Image.Image) -> Image.Image:
    """Close the eyes on Idle0 while preserving the face's soft gradient."""
    image = master.copy()
    eye_boxes = ((426, 196, 475, 236), (562, 186, 607, 226))

    # Remove only dark pupil/eyelash pixels. Do not cover the whole eye with an
    # ellipse: the face has a gradient, and a filled shape leaves a visible patch.
    pixels = image.load()
    for x0, y0, x1, y1 in eye_boxes:
        replacements: list[tuple[int, int, tuple[int, int, int, int]]] = []
        for y in range(y0, y1):
            # The eye sits across the shell/face boundary. Use the clean pixels
            # immediately outside the eye on the same row, so the replacement
            # follows that boundary instead of forcing one flat face color.
            left = pixels[x0 - 1, y]
            right = pixels[x1, y]
            if left[3] == 0 or right[3] == 0:
                continue
            # Rebuild the narrow eye strip from its clean left/right neighbors.
            # Replacing the whole strip also removes the pale anti-aliased halo
            # around the original open eye, not just the darkest pupil pixels.
            for x in range(x0, x1):
                t = (x - x0) / max(1, x1 - x0 - 1)
                color = tuple(round(left[i] * (1 - t) + right[i] * t) for i in range(4))
                replacements.append((x, y, color))
        for x, y, color in replacements:
            pixels[x, y] = color

    draw = ImageDraw.Draw(image)
    ink = (94, 68, 39, 255)
    for box in eye_boxes:
        x0, y0, x1, y1 = box
        eyelid = (x0 + 7, y0 + 14, x1 - 7, y1 - 7)
        draw.arc(eyelid, 20, 160, fill=ink, width=7)
        # Rounded ends keep the hand-drawn eyelid from looking like a polygon.
        radius = 3
        for x, y in ((eyelid[0] + 8, eyelid[3] - 6), (eyelid[2] - 8, eyelid[3] - 6)):
            draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=ink)
    return image


def pose(image: Image.Image, angle: float, vertical_scale: float, baseline: int) -> Image.Image:
    # Recline around the character's visual center, then pin the visible bottom so
    # the sleeping companion never drifts or floats between frames.
    rotated = image.rotate(angle, resample=Image.Resampling.BICUBIC, expand=False,
                           center=(400, 365))
    resized = rotated.resize((CANVAS[0], round(CANVAS[1] * vertical_scale)),
                             Image.Resampling.BICUBIC)
    box = visible_box(resized)
    x = round((CANVAS[0] - resized.width) / 2)
    y = baseline - box[3]
    output = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    output.alpha_composite(resized, (x, y))
    return output


def shell_frame(master: Image.Image, pulse: float = 1.0) -> Image.Image:
    """Render the turtle tucked inside a full, front-facing shell.

    The source art shows the shell from the side. Build a closed shell from that
    same shell texture, mirror its patterned side, and leave the rest of the turtle
    hidden behind it. This is the resting pose that the Wake action emerges from.
    """
    rgba = np.asarray(master.convert("RGBA"), dtype=np.float32) / 255.0
    r, g, b, a = rgba[..., 0], rgba[..., 1], rgba[..., 2], rgba[..., 3]
    mx = np.maximum(np.maximum(r, g), b)
    mn = np.minimum(np.minimum(r, g), b)
    light = (mx + mn) / 2
    delta = mx - mn
    saturation = np.where(delta < 1e-6, 0, delta / np.maximum(1e-6, 1 - np.abs(2 * light - 1)))
    hue = np.zeros_like(light)
    active = delta > 1e-6
    rc = np.where(active, (mx - r) / np.maximum(delta, 1e-6), 0)
    gc = np.where(active, (mx - g) / np.maximum(delta, 1e-6), 0)
    bc = np.where(active, (mx - b) / np.maximum(delta, 1e-6), 0)
    hue = np.where(r == mx, bc - gc, np.where(g == mx, 2 + rc - bc, 4 + gc - rc))
    hue = (hue / 6) % 1
    yy, xx = np.indices(hue.shape)
    shell_mask = (a > 0.5) & (hue > 0.095) & (hue < 0.145) & (saturation > 0.27) \
        & (light < 0.5) & (xx < 440) & (yy > 160) & (yy < 620)
    texture = np.zeros_like(rgba)
    texture[shell_mask] = rgba[shell_mask]
    texture_image = Image.fromarray(np.uint8(np.clip(texture * 255 + 0.5, 0, 255)), "RGBA")
    bbox = texture_image.getchannel("A").getbbox()

    shell_w, shell_h = 390, 455
    shell = Image.new("RGBA", (shell_w, shell_h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(shell)
    draw.ellipse((7, 7, shell_w - 7, shell_h - 7),
                 fill=(111, 102, 55, 255), outline=(77, 57, 33, 255), width=8)
    draw.ellipse((18, 18, shell_w - 18, shell_h - 18),
                 fill=(143, 134, 73, 255), outline=(108, 90, 46, 255), width=3)

    if bbox:
        piece = texture_image.crop(bbox).resize((176, 420), Image.Resampling.LANCZOS)
        shell.alpha_composite(piece, (18, 18))
        shell.alpha_composite(piece.transpose(Image.Transpose.FLIP_LEFT_RIGHT), (shell_w - 194, 18))
    draw.line((shell_w / 2, 24, shell_w / 2, shell_h - 22), fill=(100, 82, 43, 120), width=3)

    scaled = shell.resize((round(shell_w * pulse), round(shell_h * pulse)), Image.Resampling.BICUBIC)
    output = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    output.alpha_composite(scaled, ((CANVAS[0] - scaled.width) // 2,
                                    155 + (shell_h - scaled.height) // 2))
    return output


def main() -> None:
    # Idle0 is the canonical three-degree turtle used everywhere else in the app.
    # Starting from it keeps the shell, face, feet, colors, and proportions identical
    # to the good-posture character. The old version used a strongly transformed
    # posture raster, which made Sleep look like a different turtle.
    neutral = Image.open(asset("Idle", 0)).convert("RGBA")
    idle = neutral.copy()
    baseline = visible_box(neutral)[3]

    # Resting is a genuine shell-breath loop, not an upright turtle with closed eyes.
    sleep_frames = []
    for index in range(FRAME_COUNT):
        phase = index / FRAME_COUNT * 2 * math.pi
        sleep_frames.append(shell_frame(neutral, pulse=1.0 + 0.012 * math.sin(phase)))

    # Wake0 is fully tucked in. Wake15 hands back to the exact round-eyed Idle0
    # raster. The Sleep action plays this sequence in reverse, so it visibly folds
    # from Idle0 into the shell.
    wake_frames = []
    for index in range(FRAME_COUNT):
        t = index / (FRAME_COUNT - 1)
        eased = t * t * (3 - 2 * t)
        if index == 0:
            frame = shell_frame(neutral)
        elif index == FRAME_COUNT - 1:
            frame = idle
        else:
            emerging = pose(neutral, angle=6.0 * (1 - eased),
                            vertical_scale=0.97 + 0.03 * eased,
                            baseline=baseline)
            frame = Image.blend(shell_frame(neutral), emerging, eased)
        wake_frames.append(frame)

    for index, frame in enumerate(sleep_frames):
        frame.save(asset("Sleep", index), optimize=True)
    for index, frame in enumerate(wake_frames):
        frame.save(asset("Wake", index), optimize=True)
    print(f"Created {SPECIES} Sleep0–Sleep15 and Wake0–Wake15 from {SPECIES}Idle0")


if __name__ == "__main__":
    main()
