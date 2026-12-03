#!/usr/bin/env python3
"""Normalize every live-posture drawing around its neutral feet anchor.

The posture sheets were generated in several batches.  Their transparent canvases are
the same size, but batches vary in sole position and apparent scale.  That creates a
visible pop when the source frame changes, especially from idle into a very slight
slouch.  We preserve each hand-drawn pose, anchor it by its soles, and make apparent
height progress monotonically as the forward bend deepens.
"""
from pathlib import Path

import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parent.parent
SHEETS = {
    "Otter": ROOT / "Resources" / "OtterSprites.xcassets",
    "Turtle": ROOT / "Resources" / "SpeciesSprites.xcassets",
    "Fox": ROOT / "Resources" / "SpeciesSprites.xcassets",
}


def path_for(catalog: Path, species: str, index: int) -> Path:
    name = f"{species}Posture{index}"
    return catalog / f"{name}.imageset" / f"{name}.png"


def visible_box(image: Image.Image) -> tuple[int, int, int, int]:
    """Bounding box of the visible ink, excluding one-pixel antialiasing fringe."""
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > 20)
    if len(xs) == 0:
        raise RuntimeError("Posture frame has no visible pixels")
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def alpha_bottom(image: Image.Image) -> int:
    return visible_box(image)[3]


def foot_center(image: Image.Image) -> float:
    """Center between the soles, not the whole silhouette or forward-reaching head."""
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > 20)
    if len(xs) == 0:
        raise RuntimeError("Posture frame has no visible pixels")
    bottom = int(ys.max())
    sole_x = xs[ys >= bottom - 42]
    if len(sole_x) == 0:
        raise RuntimeError("Posture frame has no visible sole pixels")
    return (float(sole_x.min()) + float(sole_x.max())) / 2


def normalize_scale(image: Image.Image, target_height: int) -> Image.Image:
    """Shrink an over-scaled batch while preserving the drawing's aspect ratio."""
    box = visible_box(image)
    width, height = box[2] - box[0], box[3] - box[1]
    if height <= target_height:
        return image
    cropped = image.crop(box)
    output_height = target_height
    # LANCZOS leaves a fractional antialiasing edge; converge on the visible (not merely
    # canvas) height so neighboring drawings cannot grow by a pixel.
    for _ in range(3):
        scale = output_height / height
        resized = cropped.resize((max(1, round(width * scale)), output_height), Image.Resampling.LANCZOS)
        visible_height = visible_box(resized)[3] - visible_box(resized)[1]
        correction = target_height - visible_height
        if correction == 0:
            return resized
        output_height = max(1, output_height + correction)
    return resized


def align_species(species: str, catalog: Path) -> None:
    reference_path = path_for(catalog, species, 0)
    reference = Image.open(reference_path).convert("RGBA")
    baseline = alpha_bottom(reference)
    center = foot_center(reference)
    frames = [Image.open(path_for(catalog, species, index)).convert("RGBA") for index in range(48)]
    # A forward bend can lower the head, but it must never make the whole character grow
    # between adjacent drawings.  This envelope removes the generator's batch-scale jumps.
    target_heights: list[int] = []
    first_box = visible_box(frames[0])
    smallest = first_box[3] - first_box[1]
    for image in frames:
        box = visible_box(image)
        smallest = min(smallest, box[3] - box[1])
        target_heights.append(smallest)
    for index, source in enumerate(frames):
        target = path_for(catalog, species, index)
        image = normalize_scale(source, target_heights[index])
        vertical_shift = baseline - alpha_bottom(image)
        horizontal_shift = round(center - foot_center(image))
        if vertical_shift == 0 and horizontal_shift == 0 and image is source:
            continue
        canvas = Image.new("RGBA", reference.size, (0, 0, 0, 0))
        canvas.alpha_composite(image, (horizontal_shift, vertical_shift))
        # Resampling creates a fractional antialiasing edge.  Measure the placed ink one
        # more time and nudge the original drawing, never its already-resized result.
        horizontal_shift += round(center - foot_center(canvas))
        vertical_shift += baseline - alpha_bottom(canvas)
        canvas = Image.new("RGBA", reference.size, (0, 0, 0, 0))
        canvas.alpha_composite(image, (horizontal_shift, vertical_shift))
        if alpha_bottom(canvas) != baseline or abs(foot_center(canvas) - center) > 0.5:
            raise RuntimeError(f"{species} Posture{index} could not be aligned")
        canvas.save(target, optimize=True)
    print(f"Normalized {species} posture feet at x={center:.1f}, y={baseline}")


def main() -> None:
    for species, catalog in SHEETS.items():
        align_species(species, catalog)


if __name__ == "__main__":
    main()
