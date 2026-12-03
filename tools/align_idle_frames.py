#!/usr/bin/env python3
"""Make each idle loop read as the same hand-drawn character as Posture0.

Idle packs and posture packs were generated separately.  The expressions are useful,
but their canvas placement and apparent size vary just enough to make the loop feel as
if it swaps to a different drawing style.  This preserves every ink stroke and facial
pose, while fitting each idle raster to the neutral posture's visible height and sole
anchor.  Idle0 itself remains byte-identical to Posture0.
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


def asset_path(catalog: Path, species: str, state: str, index: int) -> Path:
    name = f"{species}{state}{index}"
    return catalog / f"{name}.imageset" / f"{name}.png"


def visible_box(image: Image.Image) -> tuple[int, int, int, int]:
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > 20)
    if len(xs) == 0:
        raise RuntimeError("Frame has no visible pixels")
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def foot_center(image: Image.Image) -> float:
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > 20)
    bottom = int(ys.max())
    sole_x = xs[ys >= bottom - 42]
    return (float(sole_x.min()) + float(sole_x.max())) / 2


def fit_to_reference(image: Image.Image, reference_height: int) -> Image.Image:
    box = visible_box(image)
    width, height = box[2] - box[0], box[3] - box[1]
    if height == reference_height:
        return image.crop(box)
    cropped = image.crop(box)
    output_height = reference_height
    for _ in range(3):
        scale = output_height / height
        resized = cropped.resize((max(1, round(width * scale)), output_height), Image.Resampling.LANCZOS)
        out_box = visible_box(resized)
        correction = reference_height - (out_box[3] - out_box[1])
        if correction == 0:
            return resized
        output_height = max(1, output_height + correction)
    return resized


def place(image: Image.Image, canvas_size: tuple[int, int], center: float, baseline: int) -> Image.Image:
    horizontal_shift = round(center - foot_center(image))
    vertical_shift = baseline - visible_box(image)[3]
    canvas = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    canvas.alpha_composite(image, (horizontal_shift, vertical_shift))
    # Account for an antialiasing-edge change after compositing.
    horizontal_shift += round(center - foot_center(canvas))
    vertical_shift += baseline - visible_box(canvas)[3]
    canvas = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    canvas.alpha_composite(image, (horizontal_shift, vertical_shift))
    if visible_box(canvas)[3] != baseline or abs(foot_center(canvas) - center) > 0.5:
        raise RuntimeError("Could not place idle frame on neutral anchor")
    return canvas


def install(species: str, catalog: Path) -> None:
    reference = Image.open(asset_path(catalog, species, "Posture", 0)).convert("RGBA")
    ref_box = visible_box(reference)
    ref_height = ref_box[3] - ref_box[1]
    baseline = ref_box[3]
    center = foot_center(reference)
    # Keep the state boundary exact, not merely visually similar.
    reference.save(asset_path(catalog, species, "Idle", 0), optimize=True)
    for index in range(1, 16):
        source = Image.open(asset_path(catalog, species, "Idle", index)).convert("RGBA")
        output = place(fit_to_reference(source, ref_height), reference.size, center, baseline)
        output.save(asset_path(catalog, species, "Idle", index), optimize=True)
    # Any one-shot gesture touching neutral must share this exact raster.  Otherwise the
    # corrected idle/posture master would still pop at the first or last action frame.
    for state, index in [("Stretch", 0), ("Stretch", 15),
                         ("Greet", 0), ("Greet", 15), ("Wake", 15)]:
        reference.save(asset_path(catalog, species, state, index), optimize=True)
    print(f"Normalized {species} idle to Posture0")


def main() -> None:
    for species, catalog in SHEETS.items():
        install(species, catalog)


if __name__ == "__main__":
    main()
