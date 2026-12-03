#!/usr/bin/env python3
"""Fox and turtle rigs, cut from the concept art onto the otter rig's skeleton.

The concept sprites (~/dev/adfit/assets/characters/shared-wardrobe-concepts-v1) are
finished illustrations, not layers. Each base sprite is registered onto the exact-otter
rig's 401×385 frame (a fitted scale + offset that lands its torso, paws and feet on the
otter's), then cut along the rig's own part boundaries:

  shell (turtle, behind everything) · tail (fox, pivots at its base) · body (torso, legs,
  neck, head) · far arm · near arm · far foot · near foot

so every species shares the rig's anchors: shoulder pivots (235,211) / (315,211), feet
(215,359) / (301,361), neck pivot (254,177). Where an arm or foot is lifted off the body,
the body underneath is filled from its surroundings, so swinging a paw never shows a hole;
the shell and tail are completed behind the torso for the same reason.

Faces stay painted on the body: blinking and the posture expressions edit the eye and mouth
pixels in place, and the head/neck bend is the posture pack's own warp
(otter-exact/tools/render_posture_progression.py), exactly as the otter's frames are made.

Everything works at 2× the rig (802×770) and is downsampled once at the end.

    python3 tools/species_rig.py
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

PACK = Path.home() / "dev/adfit/assets/characters"
RIG = PACK / "otter-exact"
CONCEPTS = PACK / "shared-wardrobe-concepts-v1"
K = 2                                   # working scale over the 401×385 rig
W, H = 401 * K, 385 * K

# Concept → rig fit (rig px = concept px × s + t), from a silhouette fit of each base
# sprite's torso, paws and feet against the otter master (IoU 0.96 fox, 0.93 turtle).
FIT = {"fox": (0.3075, -4.0, 18.0), "turtle": (0.306, 1.0, 21.0)}

PIVOTS = {"armFar": (235, 211), "armNear": (315, 211), "footFar": (215, 359),
          "footNear": (301, 361), "neck": (254, 177), "tail": (196, 326)}


def rgba(img: Image.Image) -> np.ndarray:
    return np.asarray(img.convert("RGBA"), dtype=np.float32) / 255


def to_img(a: np.ndarray) -> Image.Image:
    return Image.fromarray(np.uint8(np.clip(a * 255 + 0.5, 0, 255)))


def registered(species: str) -> np.ndarray:
    s, tx, ty = FIT[species]
    src = Image.open(CONCEPTS / f"{species}-base.png").convert("RGBA")
    s, tx, ty = s * K, tx * K, ty * K
    out = src.transform((W, H), Image.AFFINE, (1 / s, 0, -tx / s, 0, 1 / s, -ty / s),
                        resample=Image.BICUBIC)
    return rgba(out)


def rig_mask(name: str) -> np.ndarray:
    im = Image.open(RIG / "layers" / f"{name}.png").convert("RGBA").resize((W, H), Image.BILINEAR)
    return rgba(im)[..., 3] > 0.35


def hls(a: np.ndarray):
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    mx, mn = np.maximum(np.maximum(r, g), b), np.minimum(np.minimum(r, g), b)
    l = (mx + mn) / 2
    d = mx - mn
    s = np.where(d < 1e-6, 0, d / np.maximum(1e-6, 1 - np.abs(2 * l - 1)))
    h = np.zeros_like(l)
    m = d > 1e-6
    rc = np.where(m, (mx - r) / np.maximum(d, 1e-6), 0)
    gc = np.where(m, (mx - g) / np.maximum(d, 1e-6), 0)
    bc = np.where(m, (mx - b) / np.maximum(d, 1e-6), 0)
    h = np.where(r == mx, bc - gc, np.where(g == mx, 2 + rc - bc, 4 + gc - rc))
    h = (h / 6) % 1
    return np.where(m, h, 0), l, s


def fill_from_neighbours(img: np.ndarray, hole: np.ndarray, source: np.ndarray) -> np.ndarray:
    """Fill `hole` with a smooth blend of the surrounding `source` colours (normalised
    convolution: near the rim it follows the neighbours closely, deeper in it eases into a
    wide average), so a lifted arm reveals soft fur rather than streaks."""
    out = img.copy()
    if not hole.any():
        return out
    # Nearest colour carries each neighbouring region (cream belly, fur side) straight
    # into the gap; a wide median then turns the streaks into clean patches, and a light
    # blur softens the seam between them.
    _, (iy, ix) = ndimage.distance_transform_edt(~source, return_indices=True)
    near = img[iy, ix][..., :3]
    med = np.stack([ndimage.median_filter(near[..., c], size=7 * K) for c in range(3)], -1)
    soft = np.stack([ndimage.gaussian_filter(med[..., c], 1.2 * K) for c in range(3)], -1)
    out[hole, :3] = soft[hole]
    out[hole, 3] = 1
    return out


def disk(r: int) -> np.ndarray:
    y, x = np.mgrid[-r:r + 1, -r:r + 1]
    return x * x + y * y <= r * r


def build(species: str) -> dict[str, np.ndarray]:
    art = registered(species)
    alpha = art[..., 3] > 0.5
    yy, xx = np.mgrid[:H, :W]

    # Where the otter rig keeps its arms and feet, grown a little so the species' own
    # (slightly differently drawn) paws are fully inside.
    arm_far = ndimage.binary_dilation(rig_mask("arm_left"), disk(4 * K)) & alpha
    arm_near = ndimage.binary_dilation(rig_mask("arm_right"), disk(4 * K)) & alpha
    foot_far = ndimage.binary_dilation(rig_mask("foot_left"), disk(3 * K)) & alpha & (yy > 336 * K)
    foot_near = ndimage.binary_dilation(rig_mask("foot_right"), disk(3 * K)) & alpha & (yy > 336 * K)
    arm_near &= ~arm_far
    # Arms are fur/skin and paw, never the cream belly behind them (that stays put when an
    # arm swings).
    hue, lum, _ = hls(art)
    belly = ndimage.binary_opening(lum > 0.8, disk(K))
    arm_far &= ~belly
    arm_near &= ~belly
    # The concept paws are a little bigger than the otter's: each arm takes its whole paw
    # (the dark pads touching it), so no sliver of paw is left painted on the belly.
    pawlike = alpha & (lum < 0.44) & (yy > 215 * K) & (yy < 300 * K)
    for arm in (arm_far, arm_near):
        lab, n = ndimage.label(pawlike)
        touching = np.unique(lab[arm & pawlike])
        arm |= np.isin(lab, touching[touching > 0]) & ndimage.binary_dilation(arm, disk(14 * K))
    arm_near &= ~arm_far

    torso_zone = np.zeros((H, W), bool)
    for part in ("body", "head", "arm_left", "arm_right", "foot_left", "foot_right", "underlay"):
        torso_zone |= rig_mask(part)
    torso_zone = ndimage.binary_dilation(torso_zone, disk(7 * K))

    parts: dict[str, np.ndarray] = {}
    h, l, s = hls(art)
    if species == "turtle":
        # The shell: browner and more saturated than the olive skin, on the back side.
        shell = alpha & (h > 0.095) & (h < 0.145) & (s > 0.27) & (l < 0.5) & (xx < 222 * K) & (yy > 160 * K) & (yy < 345 * K)
        shell = ndimage.binary_opening(shell, disk(2))
        lab, n = ndimage.label(shell)
        if n:
            sizes = ndimage.sum(shell, lab, range(1, n + 1))
            shell = lab == (1 + int(np.argmax(sizes)))
        shell = ndimage.binary_closing(shell, disk(2 * K)) & alpha
        shell_visible = shell
        parts["shell"] = complete_shell(art, shell)
    else:
        parts["shell"] = None
        shell_visible = np.zeros((H, W), bool)

    if species == "fox":
        # Everything behind the haunch, back from where the tail leaves the hips. The tail
        # layer also carries a hidden 22px of the haunch past that cut (the body covers it),
        # so a swish never opens a wedge at the hip.
        cut = 178 * K
        tail = alpha & (xx < cut) & (yy > 220 * K)
        lab, n = ndimage.label(tail)
        sizes = ndimage.sum(tail, lab, range(1, n + 1))
        tail = lab == (1 + int(np.argmax(sizes)))
        tail = tail & ~arm_far & ~foot_far & ~foot_near
        overlap = alpha & (xx >= cut) & (xx < cut + 22 * K) & (yy > 236 * K) & ~foot_far & ~foot_near & ~arm_far
        parts["tail"] = complete_tail(art, tail | overlap)
    else:
        tail = np.zeros((H, W), bool)
        parts["tail"] = None

    arm_far &= ~shell_visible
    arm_near &= ~shell_visible
    body = alpha & ~arm_far & ~arm_near & ~foot_far & ~foot_near & ~tail & ~shell_visible

    # The body's own outline (as if the arms weren't there), to know which arm/foot pixels
    # sit in front of the body rather than out in the air.
    outline = ndimage.binary_closing(body | arm_far | arm_near, disk(6 * K))
    outline = ndimage.binary_fill_holes(outline) & (alpha | ndimage.binary_dilation(body, disk(3 * K)))
    hole = (arm_far | arm_near) & outline & ~body & ~shell_visible
    legs = (foot_far | foot_near) & (yy < 368 * K)
    leg_hole = legs & ndimage.binary_dilation(body, disk(5 * K)) & ~body
    body_img = np.where(body[..., None], art, 0)
    body_img = fill_from_neighbours(body_img, hole | leg_hole, body)
    parts["body"] = body_img

    for name, m in (("armFar", arm_far), ("armNear", arm_near), ("footFar", foot_far), ("footNear", foot_near)):
        parts[name] = np.where(m[..., None], art, 0)
    return parts


def complete_shell(art: np.ndarray, visible: np.ndarray) -> np.ndarray:
    """The shell continues behind the torso: an ellipse through its visible rim, in its
    darker rim colour, with the visible pattern on top."""
    ys, xs = np.nonzero(visible)
    x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
    # Visible part is the left half-dome; mirror its width to the right behind the body.
    cx, cy = x1 - 0.15 * (x1 - x0), (y0 + y1) / 2
    rx, ry = (cx - x0), (y1 - y0) / 2
    yy, xx = np.mgrid[:H, :W]
    ell = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2 <= 1
    out = np.zeros((H, W, 4), np.float32)
    rim = np.median(art[visible][:, :3], axis=0) * 0.85
    out[ell, :3] = rim
    out[ell, 3] = 1
    out[visible] = art[visible]
    return out


def complete_tail(art: np.ndarray, tail: np.ndarray) -> np.ndarray:
    """Extend the tail's root under the hips so a swish never shows a gap."""
    out = np.where(tail[..., None], art, 0).astype(np.float32)
    px, py = PIVOTS["tail"]
    root = np.zeros((H, W), bool)
    yy, xx = np.mgrid[:H, :W]
    root |= ((xx - px * K) / (26 * K)) ** 2 + ((yy - py * K) / (16 * K)) ** 2 <= 1
    root &= ~tail
    near = tail & (np.hypot(xx - px * K, yy - py * K) < 40 * K)
    if near.any():
        c = np.median(art[near][:, :3], axis=0)
        out[root, :3] = c
        out[root, 3] = 1
    return out




# MARK: - Face

def face_features(body: np.ndarray):
    """Eyes and mouth on the face: dark blobs in the face box. Returns (eyes, mouth) as
    boolean masks — eyes sorted left to right."""
    _, l, _ = hls(body)
    yy, xx = np.mgrid[:H, :W]
    dark = (body[..., 3] > 0.5) & (l < 0.36) & (yy > 95 * K) & (yy < 165 * K) & (xx > 225 * K) & (xx < 350 * K)
    lab, n = ndimage.label(dark)
    comps = []
    for i in range(1, n + 1):
        m = lab == i
        if m.sum() < 6 * K * K:
            continue
        ys, xs = np.nonzero(m)
        comps.append((m, xs.mean(), ys.mean(), m.sum(), xs.max() - xs.min(), ys.max() - ys.min()))
    # Eyes: the two roundest blobs highest on the face.
    roundish = sorted([c for c in comps if 0.55 < (c[4] + 1) / (c[5] + 1) < 1.8], key=lambda c: c[2])[:2]
    eyes = sorted(roundish, key=lambda c: c[1])
    rest = [c for c in comps if not any(c[0] is e[0] for e in eyes)]
    ey = max(e[2] for e in eyes)
    below = [c for c in rest if c[2] > ey]
    mouth = np.zeros((H, W), bool)
    for c in below:
        mouth |= c[0]
    return [e[0] for e in eyes], mouth


def skin_around(img: np.ndarray, m: np.ndarray, r: int = 4) -> np.ndarray:
    ring = ndimage.binary_dilation(m, disk(r * K)) & ~ndimage.binary_dilation(m, disk(K)) & (img[..., 3] > 0.9)
    _, l, _ = hls(img)
    ring &= l > 0.4    # skip dark neighbours (the other features)
    return np.median(img[ring][:, :3], axis=0)


def paint(img: np.ndarray, draw_fn) -> np.ndarray:
    """Draw anti-aliased strokes at 4× and composite them onto `img`."""
    S = 4
    layer = Image.new("RGBA", (W * S, H * S), (0, 0, 0, 0))
    draw_fn(ImageDraw.Draw(layer), S)
    layer = rgba(layer.resize((W, H), Image.LANCZOS))
    a = layer[..., 3:4]
    out = img.copy()
    out[..., :3] = layer[..., :3] * a + out[..., :3] * (1 - a)
    return out


def set_face(img: np.ndarray, eyes, mouth, eye_state: str = "open", mouth_state: str = "default",
             ink=(0.33, 0.22, 0.17)) -> np.ndarray:
    out = img.copy()
    col = tuple(int(c * 255) for c in ink) + (255,)
    for e in eyes:
        if eye_state == "open":
            continue
        ys, xs = np.nonzero(e)
        x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
        skin = skin_around(img, e)
        if eye_state == "closed":
            cover = ndimage.binary_dilation(e, disk(K))
            out[cover, :3] = skin
            cy = (y0 + y1) / 2
            out = paint(out, lambda d, S, x0=x0, x1=x1, cy=cy: d.arc(
                ((x0 - K) * S, (cy - 4 * K) * S, (x1 + K) * S, (cy + 3 * K) * S), 20, 160,
                fill=col, width=int(1.7 * K * S)))
        elif eye_state == "half":
            cut = (y0 + y1) / 2
            yy = np.mgrid[:H, :W][0]
            cover = ndimage.binary_dilation(e, disk(K)) & (yy < cut)
            out[cover, :3] = skin
            out = paint(out, lambda d, S, x0=x0, x1=x1, cut=cut: d.line(
                ((x0 - 0.5 * K) * S, cut * S, (x1 + 0.5 * K) * S, cut * S), fill=col, width=int(1.4 * K * S)))
    if mouth_state != "default" and mouth.any():
        ys, xs = np.nonzero(mouth)
        # Keep a nose (the top of a fox's nose-and-mouth); redraw only the mouth below it.
        top = ys.min() + (ys.max() - ys.min()) * (0.45 if mouth.sum() > 60 * K * K else 0.0)
        yy = np.mgrid[:H, :W][0]
        m = mouth & (yy >= top)
        skin = skin_around(img, mouth, 5)
        out[ndimage.binary_dilation(m, disk(K)), :3] = skin
        mx, my = xs.mean(), top + 2.5 * K
        w = max(5 * K, (xs.max() - xs.min()) * 0.45)
        def mouth_shape(d, S, mx=mx, my=my, w=w):
            if mouth_state == "flat":
                d.line(((mx - w) * S, my * S, (mx + w) * S, my * S), fill=col, width=int(1.5 * K * S))
            elif mouth_state == "uneasy":
                d.arc(((mx - w) * S, my * S, (mx + w) * S, (my + 5 * K) * S), 200, 340, fill=col, width=int(1.5 * K * S))
            elif mouth_state == "frown":
                d.arc(((mx - w) * S, (my - K) * S, (mx + w) * S, (my + 7 * K) * S), 195, 345, fill=col, width=int(1.6 * K * S))
        out = paint(out, mouth_shape)
    return out


# MARK: - Posing

def posture_warp(img: np.ndarray, angle: float, offset=(0.0, 0.0)) -> np.ndarray:
    """The posture pack's head/neck bend (render_posture_progression.warp) at K×: the head
    turns rigidly about the neck pivot and the neck deforms smoothly down to the chest."""
    if angle == 0 and offset == (0, 0):
        return img
    yy, xx = np.mgrid[:H, :W].astype(np.float32)
    def ss(t):
        t = np.clip(t, 0, 1)
        return t * t * (3 - 2 * t)
    neck = 1 - ss((yy - 151 * K) / (118 * K))
    tail_guard = ss((xx - 112 * K) / (105 * K))
    w = neck * (1 - (1 - tail_guard) * (1 - neck))
    th = math.radians(angle)
    px, py = PIVOTS["neck"][0] * K, PIVOTS["neck"][1] * K
    rx, ry = xx - offset[0] * K - px, yy - offset[1] * K - py
    sx = xx + w * (math.cos(th) * rx + math.sin(th) * ry + px - xx)
    sy = yy + w * (-math.sin(th) * rx + math.cos(th) * ry + py - yy)
    pm = img.copy()
    pm[..., :3] *= pm[..., 3:4]
    out = np.stack([ndimage.map_coordinates(pm[..., c], [sy, sx], order=1, mode="constant") for c in range(4)], -1)
    a = out[..., 3:4]
    out[..., :3] = np.where(a > 1e-5, out[..., :3] / np.maximum(a, 1e-5), 0)
    return out


def transformed(layer: np.ndarray | None, angle: float = 0, pivot=(0, 0), dx: float = 0, dy: float = 0) -> np.ndarray | None:
    if layer is None:
        return None
    im = to_img(layer)
    if angle:
        im = im.rotate(angle, resample=Image.BICUBIC, center=(pivot[0] * K, pivot[1] * K))
    if dx or dy:
        im = im.transform(im.size, Image.AFFINE, (1, 0, -dx * K, 0, 1, -dy * K), resample=Image.BICUBIC)
    return rgba(im)


def over(dst: np.ndarray, src: np.ndarray | None) -> np.ndarray:
    if src is None:
        return dst
    a = src[..., 3:4]
    out = dst.copy()
    out[..., :3] = src[..., :3] * a + dst[..., :3] * dst[..., 3:4] * (1 - a)
    out[..., 3:4] = a + dst[..., 3:4] * (1 - a)
    out[..., :3] = np.where(out[..., 3:4] > 1e-5, out[..., :3] / np.maximum(out[..., 3:4], 1e-5), 0)
    return out


def pose(parts, face, *, arm_far=0.0, arm_near=0.0, far_behind=False, foot_far=(0, 0), foot_near=(0, 0),
         tail=0.0, bob=0.0, neck=(0.0, (0.0, 0.0)), breathe=0.0, eyes="open", mouth="default",
         raised_species: str | None = None, fixed_arms: bool = False,
         fixed_arm_offset=(0.0, 0.0), shell_angle=0.0, shell_offset=(0.0, 0.0)) -> np.ndarray:
    """One frame: shell and tail stay behind; body, feet and arms move as a group that
    the neck warp bends; `breathe` stretches the group up from the feet."""
    eyes_m, mouth_m = face
    body = set_face(parts["body"], eyes_m, mouth_m, eyes, mouth)
    group = np.zeros((H, W, 4), np.float32)
    def arm(which, angle):
        if raised_species and which == "armNear":
            return natural_wave_limb(angle, raised_species)
        return transformed(parts[which], angle, PIVOTS[which])
    af = arm("armFar", arm_far)
    if far_behind and not fixed_arms:
        group = over(group, af)
    group = over(group, body)
    group = over(group, transformed(parts["footFar"], 0, dx=foot_far[0], dy=-foot_far[1]))
    group = over(group, transformed(parts["footNear"], 0, dx=foot_near[0], dy=-foot_near[1]))
    if not far_behind and not fixed_arms:
        group = over(group, af)
    if not fixed_arms:
        group = over(group, arm("armNear", arm_near))
    if breathe:
        im = to_img(group)
        base = 362 * K
        s = 1 + breathe
        im = im.transform(im.size, Image.AFFINE, (1, 0, 0, 0, 1 / s, base - base / s), resample=Image.BICUBIC)
        group = rgba(im)
    angle, off = neck
    group = posture_warp(group, angle, off)
    if fixed_arms:
        # Feet stay grounded, while the forelegs follow the shoulders by only a few
        # pixels. This keeps a slouch from looking like a head-only movement.
        group = over(group, transformed(af, dx=fixed_arm_offset[0], dy=fixed_arm_offset[1]))
        group = over(group, transformed(arm("armNear", arm_near),
                                        dx=fixed_arm_offset[0], dy=fixed_arm_offset[1]))
    frame = np.zeros((H, W, 4), np.float32)
    # The shell/back belongs to the upper torso, so it subtly tips and settles with a
    # forward slouch instead of remaining perfectly upright behind a bent neck.
    frame = over(frame, transformed(parts["shell"], shell_angle, (235, 320),
                                    dx=shell_offset[0], dy=shell_offset[1]))
    frame = over(frame, transformed(parts["tail"], tail, PIVOTS["tail"]))
    frame = over(frame, group)
    if bob:
        frame = transformed(frame, dy=bob)
    return frame


def natural_wave_limb(amount: float, species: str) -> np.ndarray:
    """A compact articulated foreleg for the greeting action.

    The source illustration is flattened, so rotating its cut-out arm turns it into a
    paper-thin shard.  This arm stays within the character's original proportions: a
    broad upper foreleg, rounded shoulder overlap and a small mitten-like paw.  It moves
    in one arc from a resting belly pose to a raised hello, with only a gentle wrist wave.
    """
    styles = {
        "turtle": {"fur": (0.56, 0.63, 0.34), "shade": (0.40, 0.47, 0.24),
                   "hi": (0.69, 0.75, 0.43), "paw": (0.31, 0.36, 0.20),
                   "shoulder": (304, 221), "length": 48, "width": 18, "paw_r": 10},
        "fox": {"fur": (0.87, 0.34, 0.16), "shade": (0.62, 0.21, 0.10),
                "hi": (0.98, 0.47, 0.25), "paw": (0.38, 0.18, 0.12),
                "shoulder": (305, 220), "length": 55, "width": 16, "paw_r": 9},
    }
    s = styles[species]
    raw = max(0.0, min(1.0, amount))
    lift = raw * raw * (3 - 2 * raw)
    # Screen coordinates: +y is down. The paw travels in a short, natural arc rather
    # than extending into the empty space beside the character.
    rest = math.radians(68)
    raised = math.radians(-38)
    wrist = math.radians(4.5 * math.sin(raw * math.pi * 4) * lift)
    theta = rest + (raised - rest) * lift + wrist
    direction = np.array([math.cos(theta), math.sin(theta)])
    normal = np.array([-direction[1], direction[0]])
    shoulder = np.array(s["shoulder"], dtype=float)
    elbow = shoulder + direction * (s["length"] * 0.48) + normal * (4.2 if species == "turtle" else 5.0)
    hand = shoulder + direction * s["length"] + normal * 1.5

    S = 4
    layer = Image.new("RGBA", (W * S, H * S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    def rgba_color(key): return tuple(round(v * 255) for v in s[key]) + (255,)
    def point(v): return (round(v[0] * K * S), round(v[1] * K * S))
    pts = [shoulder, elbow, hand]
    # Rounded, tapered-looking layers give the arm volume without the pipe-like outline
    # that the former generated limb had.
    draw.line([point(v) for v in pts], fill=rgba_color("shade"), width=round((s["width"] + 5) * K * S), joint="curve")
    draw.line([point(v) for v in pts], fill=rgba_color("fur"), width=round(s["width"] * K * S), joint="curve")
    draw.ellipse((round((shoulder[0] - s["width"] * .57) * K * S), round((shoulder[1] - s["width"] * .57) * K * S),
                  round((shoulder[0] + s["width"] * .57) * K * S), round((shoulder[1] + s["width"] * .57) * K * S)),
                 fill=rgba_color("fur"))
    hi_end = shoulder + direction * (s["length"] * .55) + normal * 2.5
    draw.line([point(shoulder + direction * 5 + normal * 2), point(hi_end)],
              fill=rgba_color("hi"), width=round(2.4 * K * S), joint="curve")
    r = s["paw_r"]
    draw.ellipse((round((hand[0] - r) * K * S), round((hand[1] - r * .9) * K * S),
                  round((hand[0] + r) * K * S), round((hand[1] + r * .9) * K * S)), fill=rgba_color("paw"))
    return rgba(layer.resize((W, H), Image.LANCZOS))


def raised_limb(parts, which: str, angle: float, species: str) -> np.ndarray:
    """Draw a purpose-built action arm.

    The original concept art is a flattened illustration.  Its resting arm can be cut
    cleanly only where it overlaps the torso, while rotating that cut leaves a chopped
    shoulder and a floating paw.  Action poses instead use a short, curved two-segment
    foreleg with a fully painted paw.  The shoulder overlaps the body and the paw remains
    inside its own generous sprite bounds throughout the whole motion.
    """
    palettes = {
        "turtle": {
            "fur": (0.58, 0.64, 0.35), "shade": (0.43, 0.49, 0.25),
            "highlight": (0.69, 0.74, 0.43), "paw": (0.29, 0.34, 0.20),
            "shoulder": (314, 212), "length": 76, "width": 17, "paw_radius": 15,
        },
        "fox": {
            "fur": (0.88, 0.34, 0.16), "shade": (0.66, 0.22, 0.11),
            "highlight": (0.97, 0.45, 0.24), "paw": (0.38, 0.18, 0.12),
            "shoulder": (314, 211), "length": 92, "width": 16, "paw_radius": 14,
        },
    }
    style = palettes[species]
    px, py = PIVOTS[which][0] * K, PIVOTS[which][1] * K
    m = parts[which][..., 3] > 0.5
    yy, xx = np.mgrid[:H, :W]
    # The outermost part of the mask is consistently the hand even when the dark outline
    # shares pixels with the shell or torso.  Using it avoids the old luminance heuristic,
    # which accidentally treated torso outlines as a second paw.
    distances = np.hypot(xx - px, yy - py)
    hand = m & (distances >= np.percentile(distances[m], 84))
    ys, xs = np.nonzero(hand)
    cx, cy = xs.mean(), ys.mean()
    th = math.radians(angle)
    dx, dy = cx - px, cy - py
    raw_end = np.array([px + dx * math.cos(th) + dy * math.sin(th),
                        py - dx * math.sin(th) + dy * math.cos(th)]) / K
    shoulder = np.array(style["shoulder"], dtype=float)
    direction = raw_end - shoulder
    direction /= max(np.linalg.norm(direction), 1)
    end = shoulder + direction * style["length"]
    normal = np.array([-direction[1], direction[0]])
    elbow = shoulder + direction * (style["length"] * 0.48) + normal * (7 if species == "turtle" else 10)

    S = 4
    layer = Image.new("RGBA", (W * S, H * S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)

    def colour(key: str, alpha: int = 255):
        return tuple(round(channel * 255) for channel in style[key]) + (alpha,)

    def path(points):
        return [(round(x * K * S), round(y * K * S)) for x, y in points]

    points = [shoulder, elbow, end]
    # A soft darker outline gives the arm its own silhouette and blends the root into the
    # body.  A second, smaller stroke makes the limb feel rounded instead of rectangular.
    draw.line(path(points), fill=colour("shade"), width=round((style["width"] + 4) * K * S), joint="curve")
    draw.line(path(points), fill=colour("fur"), width=round(style["width"] * K * S), joint="curve")
    draw.line(path([shoulder + normal * 2, elbow + normal * 2, end + normal * 1]),
              fill=colour("highlight", 130), width=round(3 * K * S), joint="curve")

    paw_r = style["paw_radius"]
    ex, ey = end
    draw.ellipse((round((ex - paw_r) * K * S), round((ey - paw_r) * K * S),
                  round((ex + paw_r) * K * S), round((ey + paw_r) * K * S)), fill=colour("paw"))
    # Small paw pads preserve the character's hand at the largest point of the wave.
    pad = tuple(round(channel * 255 * 0.72) for channel in style["paw"]) + (255,)
    for offset in (-0.34, 0, 0.34):
        center = end + normal * (offset * paw_r)
        r = paw_r * 0.16
        draw.ellipse((round((center[0] - r) * K * S), round((center[1] - r) * K * S),
                      round((center[0] + r) * K * S), round((center[1] + r) * K * S)), fill=pad)
    return rgba(layer.resize((W, H), Image.LANCZOS))


def arm_raise(parts, which: str, target_deg: float) -> float:
    """Rotation (PIL degrees, counter-clockwise) that points the arm's paw toward
    `target_deg` (0 = straight up, + = toward the face side)."""
    m = parts[which][..., 3] > 0.5
    ys, xs = np.nonzero(m)
    px, py = PIVOTS[which][0] * K, PIVOTS[which][1] * K
    far = np.argsort(np.hypot(xs - px, ys - py))[-max(1, len(xs) // 10):]
    vx, vy = xs[far].mean() - px, ys[far].mean() - py
    now = math.degrees(math.atan2(vx, -vy))          # 0 = up, + = right (screen)
    return now - target_deg                            # PIL turns counter-clockwise


POSTURE_FRAMES = 48


def posture_progression() -> list[dict]:
    """A single continuous forward-head action, sampled in 48 easing-spaced frames.

    The old four illustration states made the neck snap visibly as the sensor crossed
    each threshold.  These frames are generated from the same neck warp, so the head,
    shell/tail and torso travel on one smooth path rather than switching silhouettes.
    """
    out = []
    for i in range(POSTURE_FRAMES):
        t = i / (POSTURE_FRAMES - 1)
        ease = t * t * (3 - 2 * t)
        eyes = "open" if ease < 0.48 else "half"
        mouth = "default" if ease < 0.24 else "flat" if ease < 0.58 else "uneasy" if ease < 0.82 else "frown"
        out.append({
            "neck": (28 * ease, (10 * ease, 18 * ease)),
            "eyes": eyes,
            "mouth": mouth,
            # Lower body remains planted; chest, arms and shell settle together.
            "breathe": -0.018 * ease,
            "armOffset": (2.2 * ease, 1.7 * ease),
            "shellAngle": -3.2 * ease,
            "shellOffset": (2.6 * ease, 2.4 * ease),
        })
    return out


def frames(species: str) -> dict[str, list[np.ndarray]]:
    parts = build(species)
    face = face_features(parts["body"])
    swish = 4.0 if species == "fox" else 0.0
    out: dict[str, list[np.ndarray]] = {}

    # Idle: 20 × 150 ms. Blink at 10–12; the fox swishes its tail, the turtle (no tail)
    # gives a slow little nod; both breathe.
    idle = []
    for i in range(20):
        t = i / 20 * 2 * math.pi
        eyes = {10: "half", 11: "closed", 12: "half"}.get(i, "open")
        nod = (0.0 if species == "fox" else 1.6 * (0.5 - 0.5 * math.cos(t)), (0.0, 0.6 * (0.5 - 0.5 * math.cos(t))))
        idle.append(pose(parts, face, tail=swish * math.sin(t), breathe=0.006 * math.sin(t), neck=nod, eyes=eyes))
    out["Idle"] = idle

    # Walk: 6 frames at 8 fps, the rig's own walk (rig-manifest.json): feet lift 5 and
    # travel 3, body bobs 2.5, arms swing 6°, tail 3°, head counter-turns 1.2°.
    walk = []
    for i in range(6):
        wv = math.sin(i / 6 * 2 * math.pi)
        walk.append(pose(parts, face, arm_far=-6 * wv, arm_near=6 * wv,
                         foot_far=(3 * wv, 5 * max(0, wv)), foot_near=(-3 * wv, 5 * max(0, -wv)),
                         tail=(-3 if species == "fox" else 0) * wv, bob=-2.5 * abs(wv),
                         neck=(-1.2 * wv, (0, 0))))
    out["Walk"] = walk

    # Posture: 48 dense frames with a coordinated upper-body settle.
    out["Posture"] = [pose(parts, face, neck=p["neck"], eyes=p["eyes"], mouth=p["mouth"],
                           breathe=p["breathe"], fixed_arms=True,
                           fixed_arm_offset=p["armOffset"], shell_angle=p["shellAngle"],
                           shell_offset=p["shellOffset"])
                      for p in posture_progression()]

    # Sleep: 16 × 190 ms, eyes closed, a slow nod and breath.
    sleep = []
    for i in range(16):
        t = i / 16 * 2 * math.pi
        sleep.append(pose(parts, face, eyes="closed", tail=1.5 * swish / 4 * math.sin(t),
                          neck=(5 + 2.5 * math.sin(t), (1.5, 3 + 1.5 * math.sin(t))), breathe=0.01 * math.sin(t)))
    out["Sleep"] = sleep

    # Greeting fallback for species with no dedicated source motion. Keep the flattened
    # arm artwork still rather than manufacturing a fake limb; the turtle's real authored
    # wave is exported below from its dedicated key-pose source.
    greet = []
    for i in range(16):
        t = i / 15
        lift = math.sin(math.pi * t) ** 1.35
        greet.append(pose(parts, face,
                          neck=(-2.0 * lift, (0.35 * lift, -1.1 * lift)),
                          bob=-1.35 * lift,
                          eyes="closed" if 6 <= i <= 7 else "open"))
    out["Greet"] = greet

    # Stretch: a higher, slower reach with the same continuous arm and a relaxed face.
    stretch_target = 32 if species == "turtle" else 44
    stretch_angle = arm_raise(parts, "armNear", stretch_target)
    stretch = []
    for i in range(16):
        e = math.sin(i / 15 * math.pi) ** 2
        stretch.append(pose(parts, face, arm_near=stretch_angle * e,
                            breathe=(0.018 if species == "turtle" else 0.035) * e,
                            eyes="closed" if e > 0.35 else "open",
                            neck=(-5 * e, (1.5 * e, -1.5 * e)),
                            raised_species=species if e > 0.06 else None))
    out["Stretch"] = stretch
    return out


# MARK: - App export

APP = Path(__file__).resolve().parent.parent
SPRITES = APP / "Resources/SpeciesSprites.xcassets"
HEADS = APP / "Resources/SpeciesHeads.xcassets"
# The otter master's placement on the app's shared 400×360 sprite canvas (from
# tools/import_otter_sprites.py: height 300, feet at x 232, soles on y 352). The fox and
# turtle are registered to that master, so the same mapping seats them identically.
MASTER_SCALE = 300 / 343
MASTER_OFFSET = (7, 21)
CANVAS = (400, 360)
# Avatar crops on that canvas: the fox uses the otter's box (tools/otter_sprites.json
# headBox); the turtle's head sits lower and its shell would peek into that box.
HEAD_BOX = {"fox": (140, 45, 331, 236), "turtle": (174, 52, 334, 212)}


def to_canvas(frame: np.ndarray) -> Image.Image:
    s = MASTER_SCALE / K
    im = to_img(frame)
    # Downsample in two steps for clean edges, then place.
    big = im.resize((round(W * s * 2), round(H * s * 2)), Image.LANCZOS)
    small = big.resize((round(W * s), round(H * s)), Image.LANCZOS)
    out = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    out.alpha_composite(small, MASTER_OFFSET)
    return out


def write_set(catalog: Path, name: str, img: Image.Image) -> None:
    import json
    d = catalog / f"{name}.imageset"
    d.mkdir(parents=True, exist_ok=True)
    img.save(d / f"{name}.png", optimize=True)
    (d / "Contents.json").write_text(json.dumps(
        {"images": [{"filename": f"{name}.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}))


def export_turtle_reference_greet() -> None:
    """Install the authored turtle wave key poses on the app's 400×360 canvas.

    `turtle-motion-v2` is a purpose-drawn, transparent key-pose pack made from the
    identical turtle artwork. Its shell, body, feet and opposite arm are locked, leaving
    only the image-right forearm to wave naturally beside the cheek. This avoids trying
    to extract a shoulder joint out of a flattened illustration.
    """
    source = PACK / "turtle-motion-v2" / "hi"
    # These are the illustrator's actual key poses, never a synthetic arm.  The holds
    # make the intent readable: relaxed start → easy lift → two small waves → settle.
    # Keeping the return at rest a little longer lets the gesture finish instead of
    # snapping back into another loop.
    timeline = [
        "idle", "idle",
        "wave-mid", "wave-mid", "wave-mid",
        "wave-peak", "wave-peak",
        "wave-mid",
        "wave-peak", "wave-peak",
        "wave-mid", "wave-mid",
        "idle", "idle", "idle", "idle",
    ]
    # Match the source idle silhouette to TurtleIdle0's feet-locked placement. These
    # values were derived from the two transparent alpha bounds, not a visual crop.
    scale, offset = 279 / 1044, (8, 40)
    cache: dict[str, Image.Image] = {}
    def canvas_for(key: str) -> Image.Image:
        if key not in cache:
            src = Image.open(source / f"{key}.png").convert("RGBA")
            sized = src.resize((round(src.width * scale), round(src.height * scale)), Image.LANCZOS)
            canvas = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
            canvas.alpha_composite(sized, offset)
            cache[key] = canvas
        return cache[key]
    for i, key in enumerate(timeline):
        write_set(SPRITES, f"TurtleGreet{i}", canvas_for(key))


def export() -> None:
    import json, shutil
    for cat in (SPRITES, HEADS):
        if cat.exists():
            shutil.rmtree(cat)
        cat.mkdir(parents=True)
        (cat / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}))
    for species in ("fox", "turtle"):
        name = species.capitalize()
        fr = frames(species)
        for state, seq in fr.items():
            for i, f in enumerate(seq):
                img = to_canvas(f)
                write_set(SPRITES, f"{name}{state}{i}", img)
                if state == "Idle" and i == 0:
                    write_set(HEADS, f"{name}Head", img.crop(HEAD_BOX[species]).resize((192, 192), Image.LANCZOS))
        print(species, {k: len(v) for k, v in fr.items()})
    export_turtle_reference_greet()


def export_actions_only(specieses: tuple[str, ...] = ("fox", "turtle")) -> None:
    """Refresh only the action frames, preserving all idle, walk, posture, and head art."""
    for species in specieses:
        fr = frames(species)
        name = species.capitalize()
        for state in ("Greet", "Stretch", "Posture"):
            for i, frame in enumerate(fr[state]):
                write_set(SPRITES, f"{name}{state}{i}", to_canvas(frame))
        print(species, {state: len(fr[state]) for state in ("Greet", "Stretch")})
    if "turtle" in specieses:
        export_turtle_reference_greet()


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["--actions-only"]:
        export_actions_only()
    elif sys.argv[1:] == ["--fox-actions-only"]:
        export_actions_only(("fox",))
    elif sys.argv[1:] == ["--turtle-actions-only"]:
        export_actions_only(("turtle",))
    else:
        # Full rebuild of the species catalog; use only when deliberately requested.
        export()
