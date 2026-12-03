#!/usr/bin/env python3
"""Make the otter's deepest posture frames visibly fold down to its lying pose.

Do not alpha-blend two complete character drawings here.  The standing and lying
silhouettes overlap, so a cross-fade creates a ghost otter on the device.  The live
renderer already advances through these frames one at a time; a short, clean hold
followed by the authored lying drawing reads as a deliberate tuck-down instead.
"""

from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Resources/OtterSprites.xcassets"
START = 24
END = 47
TUCK_START = 28


def asset(state: str, index: int) -> Path:
    name = f"Otter{state}{index}"
    return CATALOG / f"{name}.imageset" / f"{name}.png"


def main() -> None:
    sleep_frames = [Image.open(asset("Sleep", i)).convert("RGBA") for i in range(16)]
    # Posture24 is the last clean upright/deep-neck drawing before the tuck.  Keep it
    # stable for a few frames so the character does not double or shimmer while the
    # sensor crosses the boundary.
    upright = Image.open(asset("Posture", START)).convert("RGBA")
    for index in range(START, END + 1):
        if index < TUCK_START:
            # A tiny downward settle preserves a single silhouette instead of fading
            # between two complete, differently shaped otters.
            dy = index - START
            frame = Image.new("RGBA", upright.size, (0, 0, 0, 0))
            frame.alpha_composite(upright, (0, dy // 2))
        else:
            # The new lying pose is now the actual deep-posture sheet. Reuse its
            # authored breathing drawings so the app cannot fall back to the old
            # upright sequence at the deepest angles.
            sleep_index = min(len(sleep_frames) - 1, index - TUCK_START)
            frame = sleep_frames[sleep_index]
        frame.save(asset("Posture", index), optimize=True)
    print(f"Applied clean lying otter posture to Posture{START}–Posture{END} (tuck at {TUCK_START})")


if __name__ == "__main__":
    main()
