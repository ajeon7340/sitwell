#!/usr/bin/env python3
"""Create a padded turtle profile crop from the canonical round-eyed Idle0 frame."""

from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
source = Image.open(ROOT / "Resources/SpeciesSprites.xcassets/TurtleIdle0.imageset/TurtleIdle0.png").convert("RGBA")
crop = source.crop((120, 20, 690, 390))
box = crop.getchannel("A").getbbox()
if box:
    crop = crop.crop(box)
scale = min(176 / crop.width, 176 / crop.height)
resized = crop.resize((round(crop.width * scale), round(crop.height * scale)), Image.Resampling.LANCZOS)
output = Image.new("RGBA", (192, 192), (0, 0, 0, 0))
output.alpha_composite(resized, ((192 - resized.width) // 2, (192 - resized.height) // 2))
output.save(ROOT / "Resources/SpeciesHeads.xcassets/TurtleHead.imageset/TurtleHead.png", optimize=True)
print("Created padded round-eyed TurtleHead from TurtleIdle0")
