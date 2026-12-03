#!/usr/bin/env python3
"""Author neutral/early slouch drawings from the continuous posture master.

The first continuous authored slouch drawing is Posture7.  Earlier generated frames
were a different character pack, so idle felt like a character swap at 7°.  We use
Posture7 as the single visual master and gently shear it backward to build neutral
Posture0 through the first six forward poses.  The characters retain the exact same
color, body volume and line treatment throughout 0°→7°.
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


def sole_baseline(image: Image.Image) -> int:
    alpha = np.asarray(image.getchannel("A"))
    ys, _ = np.where(alpha > 20)
    if len(ys) == 0:
        raise RuntimeError("Neutral frame is empty")
    return int(ys.max()) + 1


def foot_center(image: Image.Image) -> float:
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > 20)
    feet = xs[ys >= ys.max() - 42]
    return (float(feet.min()) + float(feet.max())) / 2


def make_entry(reference: Image.Image, frame_index: int) -> Image.Image:
    baseline = sole_baseline(reference)
    # At frame 6 the head is only ~10 px forward on the 800 px source canvas.  The
    # affine mapping is evaluated output→source, hence the negative baseline term.
    shear = 0.0035 * frame_index
    return reference.transform(
        reference.size,
        Image.Transform.AFFINE,
        (1, shear, -shear * baseline, 0, 1, 0),
        resample=Image.Resampling.BICUBIC,
        fillcolor=(0, 0, 0, 0),
    )


def main() -> None:
    for species, catalog in SHEETS.items():
        reference = Image.open(path_for(catalog, species, 7)).convert("RGBA")
        reference_center = foot_center(reference)
        for index in range(0, 7):
            # The shared continuous drawing is frame 7.  Move the upper body slightly
            # back at neutral, then arrive exactly at the existing frame 7 geometry.
            entry = make_entry(reference, index - 7)
            # BICUBIC's antialiased sole edge can shift the measured center by a pixel;
            # re-pin the completed drawing to the neutral foot anchor.
            shift_x = int(np.floor(reference_center - foot_center(entry) + 0.5))
            if shift_x:
                fixed = Image.new("RGBA", entry.size, (0, 0, 0, 0))
                fixed.alpha_composite(entry, (shift_x, 0))
                entry = fixed
            entry.save(path_for(catalog, species, index), optimize=True)
        print(f"Synthesized {species} Posture0–6 from Posture7")


if __name__ == "__main__":
    main()
