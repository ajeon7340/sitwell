#!/usr/bin/env python3
"""Build the Sitwell app icon from the canonical turtle artwork."""

from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Resources/SpeciesSprites.xcassets/TurtleIdle0.imageset/TurtleIdle0.png"
TARGET = ROOT / "Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png"

canvas = Image.new("RGBA", (1024, 1024), (225, 235, 201, 255))
turtle = Image.open(SOURCE).convert("RGBA")
turtle.thumbnail((850, 850), Image.Resampling.LANCZOS)
canvas.alpha_composite(turtle, ((1024 - turtle.width) // 2, (1024 - turtle.height) // 2 + 24))
canvas.convert("RGB").save(TARGET, optimize=True)
print(f"Created turtle app icon at {TARGET}")
