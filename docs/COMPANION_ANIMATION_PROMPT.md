# Sitwell companion animation prompt

Use this template to make a new companion while keeping it compatible with Sitwell's
48-frame posture motion, 20-frame idle, and 16-frame recovery stretch.

## Reference images

Attach, in this order:

1. `OtterPosture0.png` — global app style reference.
2. `FoxPosture0.png` — second global app style reference.
3. A concept image of the new companion — identity, colors and distinguishing features.
4. The supplied 3×2 pose-master contact sheet — exact pose geometry for that six-frame chunk.

## Posture sheet prompt

> Create exactly a **3 columns × 2 rows** contact sheet containing the six exact companion poses from reference image 4, in the exact order and gradual forward-slouch progression. Render the companion from reference image 3 in the same visual family as the Sitwell otter and fox in references 1 and 2: cute polished 2D illustration, warm flat color fills, subtle minimal shading, rounded dark-brown outline, simple expressive face, no glossy 3D and no painterly texture. Preserve the pose geometry, camera angle, scale, grounded foot placement, silhouette and warm off-white background from reference 4. Do not restart or repeat a pose. No text, labels, borders or grid lines.

Run this prompt eight times using source frame groups 0–5, 6–11, 12–17, 18–23,
24–29, 30–35, 36–41 and 42–47. Import in that exact order.

## Idle sheet prompt

> Create a **3 columns × 2 rows** six-frame idle animation sheet for the exact companion from reference 3. Match the Sitwell otter and fox style in references 1 and 2: clean warm 2D colors, subtle minimal shading and rounded dark-brown outlines. Same camera, scale and planted feet. Show only a gentle breathing/settling loop; frames 3 and 4 are a natural blink; frame 6 returns toward frame 1. No walking, waving, stretching or pose change. Warm off-white background. No text, labels, borders or grid lines.

## Recovery stretch prompts

Generate 16 frames in three sheets: 3×2 (frames 1–6), 3×2 (7–12), then 2×2 (13–16).

> Create the next consecutive frames of a one-off recovery stretch for the companion. Begin from the supplied previous pose. The chest opens, neck lengthens, head gently rises, and arms lift outward then overhead before naturally settling back to a calm upright pose. Feet remain planted; preserve camera and style. This is not a looping action. No text, labels, borders or grid lines.

## Acceptance checklist

- Every posture frame moves only forward; never reset upright between sheets.
- All sheets use the same dark-brown outline width, flat shading and palette.
- Feet keep the same baseline and scale.
- Test on a dark app background after alpha removal: no white/cream fringe.
- Recovery stretch plays only once when posture transitions from slouching to good.
