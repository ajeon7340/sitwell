#!/usr/bin/env python3
"""Install the hand-drawn ImageGen stretch sheets without background fringe.

Each generated 4×4 sheet is cut into sixteen cells.  Its warm-paper background is
removed with an edge-connected flood fill (never a global colour key, which would eat
the characters' cream bellies). Frame 0 is the existing neutral posture and frame 15
is the existing idle drawing, making both one-shot handoffs pixel-stable.
"""
from __future__ import annotations

from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image

from unify_sprite_art import unify


ROOT = Path(__file__).resolve().parent.parent
GENERATED = ROOT.parent.parent / "generated_images"
SHEETS = {
    "Otter": (GENERATED / "exec-0f916b6a-b8f4-41f5-a752-f393c40906cf.png",
              ROOT / "Resources" / "OtterSprites.xcassets"),
    "Turtle": (GENERATED / "exec-0d7bcbe5-3609-4833-a56f-2b008a7c76ce.png",
               ROOT / "Resources" / "SpeciesSprites.xcassets"),
    "Fox": (GENERATED / "exec-47529c24-c0b0-4b35-a090-5e3015264ab5.png",
            ROOT / "Resources" / "SpeciesSprites.xcassets"),
}
CANVAS = (800, 720)
COLS = ROWS = 4


def remove_connected_background(cell: Image.Image) -> Image.Image:
    """Remove only paper connected to a cell edge, retaining light interior paint."""
    rgb = np.asarray(cell.convert("RGB"))
    h, w, _ = rgb.shape
    border = np.concatenate((rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]))
    paper = np.median(border, axis=0)
    distance = np.max(np.abs(rgb.astype(np.int16) - paper.astype(np.int16)), axis=2)
    # The generated paper has a gentle centre-to-edge illumination.  A generous
    # tolerance is safe because only pixels *connected to the outer edge* are removed;
    # the light cream muzzle/belly are protected by the character's closed outline.
    candidate = distance < 78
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
    rgba = np.dstack((rgb, np.where(seen, 0, 255).astype(np.uint8)))
    return Image.fromarray(rgba, "RGBA")


def sheet_cells(path: Path) -> list[Image.Image]:
    sheet = Image.open(path).convert("RGB")
    frames: list[Image.Image] = []
    for row in range(ROWS):
        for col in range(COLS):
            x0, x1 = round(col * sheet.width / COLS), round((col + 1) * sheet.width / COLS)
            y0, y1 = round(row * sheet.height / ROWS), round((row + 1) * sheet.height / ROWS)
            frames.append(remove_connected_background(sheet.crop((x0, y0, x1, y1))))
    return frames


def fit_to_idle(frame: Image.Image, idle: Image.Image, reference: Image.Image) -> Image.Image:
    """Lock the generated frame to the established sprite's scale and feet baseline."""
    bbox = frame.getbbox()
    ref_box = reference.getbbox()
    if bbox is None or ref_box is None:
        raise RuntimeError("A stretch cell did not contain a visible character")
    cropped = frame.crop(bbox)
    # Keep a single scale for the whole sheet: the apparent lengthening is authored in
    # the drawings, rather than being introduced by a jittery per-frame auto-scale.
    idle_box = idle.getbbox()
    if idle_box is None:
        raise RuntimeError("The established idle drawing is empty")
    # Cell zero is the neutral pose.  Match it to the existing idle's on-screen height,
    # and use this one factor for *all* sixteen drawings. Per-frame fitting looks like a
    # rubber-band character even if each drawing is individually good.
    first_height = max(1, ref_box[3] - ref_box[1])
    scale = (idle_box[3] - idle_box[1]) / first_height
    size = (max(1, round(cropped.width * scale)), max(1, round(cropped.height * scale)))
    cropped = cropped.resize(size, Image.Resampling.LANCZOS)
    out = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    idle_center = (idle_box[0] + idle_box[2]) / 2
    x = round(idle_center - cropped.width / 2)
    y = idle_box[3] - cropped.height
    out.alpha_composite(cropped, (x, y))
    return out


def write_frame(folder: Path, name: str, image: Image.Image, grade: bool) -> None:
    target = folder / f"{name}.imageset" / f"{name}.png"
    image.save(target, optimize=True)
    if grade:
        unify(target)


def install(species: str, sheet_path: Path, catalog: Path) -> None:
    cells = sheet_cells(sheet_path)
    idle_path = catalog / f"{species}Idle0.imageset" / f"{species}Idle0.png"
    posture_path = catalog / f"{species}Posture0.imageset" / f"{species}Posture0.png"
    idle = Image.open(idle_path).convert("RGBA")
    # The live pose starts at Posture0. Reuse the exact idle drawing there so posture
    # sensing can begin without a visible state-boundary pop.
    idle.save(posture_path, optimize=True)
    posture = idle.copy()
    reference = cells[0]
    if len(cells) != 16:
        raise RuntimeError(f"{species}: expected 16 cells")
    for index, cell in enumerate(cells):
        # These exact source drawings make start/end transitions completely invisible.
        if index == 0:
            # The recovery bridge ends on Posture0, so this is a pixel-exact handoff.
            output, grade = posture.copy(), False
        elif index == 15:
            # The action then returns to the normal idle loop without a closing pop.
            output, grade = idle.copy(), False
        else:
            output, grade = fit_to_idle(cell, idle, reference), True
        write_frame(catalog, f"{species}Stretch{index}", output, grade)
    print(f"Installed {species} stretch: 16 frames")


def copy_endpoint(catalog: Path, species: str, target: str, source: str) -> None:
    """Make two adjacent state machines share their boundary drawing exactly."""
    source_path = catalog / f"{species}{source}.imageset" / f"{species}{source}.png"
    target_path = catalog / f"{species}{target}.imageset" / f"{species}{target}.png"
    Image.open(source_path).convert("RGBA").save(target_path, optimize=True)


def stabilize_state_boundaries(species: str, catalog: Path) -> None:
    # Sleep → wake → greeting → standing idle.  The action scheduler changes state on a
    # frame boundary, so identical endpoint rasters eliminate a one-frame shape/colour
    # pop without using an alpha crossfade (which causes transparent-edge flicker).
    copy_endpoint(catalog, species, "Wake0", "Sleep0")
    copy_endpoint(catalog, species, "Greet0", "Idle0")
    copy_endpoint(catalog, species, "Wake15", "Greet0")
    copy_endpoint(catalog, species, "Greet15", "Idle0")


def main() -> None:
    for species, (sheet, catalog) in SHEETS.items():
        if not sheet.exists():
            raise FileNotFoundError(sheet)
        install(species, sheet, catalog)
        stabilize_state_boundaries(species, catalog)


if __name__ == "__main__":
    main()
