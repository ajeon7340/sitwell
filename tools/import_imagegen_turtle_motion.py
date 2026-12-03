#!/usr/bin/env python3
"""Import ImageGen's 8×6 turtle-slouch contact sheet into Sitwell assets.

The sheet intentionally uses a flat warm-white background because transparent ImageGen
output can contaminate the alpha channel. We remove only background connected to each
cell edge, preserving the turtle's light belly and anti-aliased painted edges.
"""
from __future__ import annotations

import json
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image
from PIL import ImageFilter
from scipy import ndimage


ROOT = Path(__file__).resolve().parent.parent
# Each high-resolution sheet is a faithful redraw of six consecutive poses sampled from
# the uninterrupted 8×6 master. This preserves its one-way motion while restoring the
# resolution lost when a 48-cell contact sheet was cut into individual sprites.
SHEETS = [
    ROOT.parent.parent / "generated_images" / "exec-88257161-6348-4cc3-b405-2369b969d582.png",
    ROOT.parent.parent / "generated_images" / "exec-84b7980d-add7-4a4f-bf2d-e826377af9f5.png",
    ROOT.parent.parent / "generated_images" / "exec-eeae9cb2-ae6e-439c-9c7d-429bd7104069.png",
    ROOT.parent.parent / "generated_images" / "exec-d0bede2a-e678-413a-a3ba-198d621d42c6.png",
    ROOT.parent.parent / "generated_images" / "exec-0584ee17-9231-4d68-9199-d67f7c5566b3.png",
    ROOT.parent.parent / "generated_images" / "exec-21ad94a1-6f71-4c02-b876-6037a7807a90.png",
    ROOT.parent.parent / "generated_images" / "exec-2b668430-57f3-4db4-8a83-8b9c927d6cb5.png",
    ROOT.parent.parent / "generated_images" / "exec-df7c5ed9-a025-4445-9a7a-15c0d6acddfe.png",
]
IDLE_SHEET = ROOT.parent.parent / "generated_images" / "exec-cf497dd0-a5ce-43c4-b4d0-58603b1996aa.png"
STRETCH_SHEETS = [
    (ROOT.parent.parent / "generated_images" / "exec-d4ca7d39-755a-4fdc-ad8c-29125c9828e9.png", 3, 2, 6),
    (ROOT.parent.parent / "generated_images" / "exec-4ad29334-e353-4ba3-a2f1-0e8f965c7441.png", 3, 2, 6),
    (ROOT.parent.parent / "generated_images" / "exec-0204e713-c7ab-49b8-a3ba-002af90c2661.png", 2, 2, 4),
]
SPRITES = ROOT / "Resources" / "SpeciesSprites.xcassets"
HEADS = ROOT / "Resources" / "SpeciesHeads.xcassets"
COLS, ROWS = 3, 2
# Store 2× source art. SwiftUI lays it out at the same 400:360 aspect ratio, so every
# device downsamples from a denser texture instead of enlarging a 180px contact-sheet cell.
CANVAS = (800, 720)


def connected_background(rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Return a clean RGB image and alpha after flood-filling the warm-white background."""
    h, w, _ = rgb.shape
    border = np.concatenate((rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]))
    bg = np.median(border, axis=0)
    distance = np.max(np.abs(rgb.astype(np.int16) - bg.astype(np.int16)), axis=2)
    # The ImageGen background is nearly white but has a mild warm gradient. A wider
    # edge-connected threshold removes its pale fringe too; the turtle's cream belly is
    # enclosed by the painted silhouette and therefore is never flood-filled.
    candidate = distance < 38
    seen = np.zeros((h, w), dtype=bool)
    todo: deque[tuple[int, int]] = deque()
    for x in range(w):
        todo.extend(((0, x), (h - 1, x)))
    for y in range(h):
        todo.extend(((y, 0), (y, w - 1)))
    while todo:
        y, x = todo.popleft()
        if not (0 <= y < h and 0 <= x < w) or seen[y, x] or not candidate[y, x]:
            continue
        seen[y, x] = True
        todo.extend(((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)))
    # Replace the anti-aliased edge's baked-in white RGB with its nearest solid interior
    # colour. After resize, alpha antialiasing uses character colour rather than flashing
    # white pixels from the ImageGen contact-sheet background.
    mask = ~seen
    core = ndimage.binary_erosion(mask, iterations=2)
    _, nearest = ndimage.distance_transform_edt(~core, return_indices=True)
    clean_rgb = rgb.copy()
    edge = mask & ~core
    clean_rgb[edge] = rgb[nearest[0][edge], nearest[1][edge]]
    alpha = np.where(seen, 0, 255).astype(np.uint8)
    return clean_rgb, alpha


def cell_image(sheet: Image.Image, index: int, cols: int = COLS, rows: int = ROWS) -> Image.Image:
    # Image generation adds a small outer padding, so derive every cell edge from the
    # actual output dimensions instead of assuming a fixed pixel size.
    col, row = index % cols, index // cols
    x0, x1 = round(col * sheet.width / cols), round((col + 1) * sheet.width / cols)
    y0, y1 = round(row * sheet.height / rows), round((row + 1) * sheet.height / rows)
    crop = sheet.crop((x0, y0, x1, y1)).convert("RGB")
    rgb = np.asarray(crop)
    clean_rgb, alpha = connected_background(rgb)
    rgba = np.dstack((clean_rgb, alpha))
    sprite = Image.fromarray(rgba, "RGBA").resize((720, 720), Image.Resampling.LANCZOS)
    sprite = sprite.filter(ImageFilter.UnsharpMask(radius=1.1, percent=105, threshold=2))
    # The grid cell is square; its 720-pixel height maps directly to the 2× shared
    # canvas, with a 40-pixel side gutter and locked feet baseline.
    out = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    out.alpha_composite(sprite, (40, 0))
    return out


def write_set(catalog: Path, name: str, image: Image.Image) -> None:
    folder = catalog / f"{name}.imageset"
    folder.mkdir(parents=True, exist_ok=True)
    image.save(folder / f"{name}.png", optimize=True)
    (folder / "Contents.json").write_text(json.dumps({
        "images": [{"filename": f"{name}.png", "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
    }))


def main() -> None:
    frames = [
        cell_image(Image.open(sheet_path).convert("RGB"), index)
        for sheet_path in SHEETS
        for index in range(COLS * ROWS)
    ]
    if len(frames) != 48:
        raise RuntimeError(f"Expected 48 posture frames, got {len(frames)}")
    for i, frame in enumerate(frames):
        write_set(SPRITES, f"TurtlePosture{i}", frame)
    idle = [cell_image(Image.open(IDLE_SHEET).convert("RGB"), i) for i in range(6)]
    # A slow breathing loop with a single blink at its midpoint.
    idle_order = [0, 1, 2, 3, 4, 5, 4, 3, 2, 1, 0, 1, 2, 3, 4, 5, 4, 3, 2, 1]
    for i, source_index in enumerate(idle_order):
        write_set(SPRITES, f"TurtleIdle{i}", idle[source_index])

    stretch = []
    for path, cols, rows, count in STRETCH_SHEETS:
        sheet = Image.open(path).convert("RGB")
        stretch.extend(cell_image(sheet, i, cols, rows) for i in range(count))
    if len(stretch) != 16:
        raise RuntimeError(f"Expected 16 stretch frames, got {len(stretch)}")
    # Land on the exact upright idle drawing.  The app hands back to its idle
    # loop after this frame, so sharing this endpoint prevents a visible pop.
    stretch[-1] = idle[0]
    for i, frame in enumerate(stretch):
        write_set(SPRITES, f"TurtleStretch{i}", frame)
    write_set(HEADS, "TurtleHead", idle[0].crop((220, 30, 600, 410)).resize((192, 192), Image.Resampling.LANCZOS))
    print("Imported", len(frames), "ImageGen turtle posture frames")


if __name__ == "__main__":
    main()
