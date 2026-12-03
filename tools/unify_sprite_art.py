#!/usr/bin/env python3
"""Apply Sitwell's single illustration treatment to every companion raster.

The character silhouettes and their individual colours are preserved, while a shared
warm keyline and low-contrast colour response makes frames from separately generated
animation sheets read as one asset family.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
CATALOGS = (
    ROOT / "Resources" / "OtterSprites.xcassets",
    ROOT / "Resources" / "SpeciesSprites.xcassets",
    ROOT / "Resources" / "OtterHeads.xcassets",
    ROOT / "Resources" / "SpeciesHeads.xcassets",
)
KEYLINE = (78, 57, 43)


def unify(path: Path) -> None:
    image = Image.open(path).convert("RGBA")
    alpha = image.getchannel("A")

    # A 1 pt, semi-transparent warm contour aligns the silhouette treatment across
    # every sequence without flattening the animal-specific interior details.
    expanded = alpha.filter(ImageFilter.MaxFilter(5))
    keyline = Image.new("RGBA", image.size, (*KEYLINE, 0))
    keyline.putalpha(expanded.point(lambda value: round(value * 0.72)))

    # All sheets now share the same paper-warm, low-contrast colour response.  Apply it
    # only to RGB: original alpha remains intact for SwiftUI compositing.
    pixels = np.asarray(image).astype(np.float32)
    pixels[:, :, :3] = np.clip(
        pixels[:, :, :3] * 0.94 + np.array((10, 7, 3), dtype=np.float32), 0, 255
    )
    graded = Image.fromarray(pixels.astype(np.uint8), "RGBA")
    Image.alpha_composite(keyline, graded).save(path, optimize=True)


def main() -> None:
    paths = [path for catalog in CATALOGS for path in catalog.glob("*.imageset/*.png")]
    for path in paths:
        unify(path)
    print(f"Unified {len(paths)} companion sprite rasters.")


if __name__ == "__main__":
    main()
