"""Draws the app icon: a minimal black-and-white "R" mark, as a 1024x1024 PNG.

The R is one even-width stroke (stem, rounded arch, bowl) plus a leg, with smoothly blended joins,
feet that flare into the baseline on the inside, and a dot between the feet. It is drawn from exact
signed-distance shapes, so every curve is smooth and anti-aliased; no fonts are needed.

    python make_icon.py                -> the iOS app icon (black R on white)
    python make_icon.py dark out.png   -> white R on black, written to out.png
    python make_icon.py sheet out.png  -> both, with iOS's rounded corners, side by side
"""
import math
import struct
import sys
import zlib
from pathlib import Path

import numpy as np

OUT = Path(__file__).resolve().parents[1] / "KindKeys" / "Assets.xcassets" / "AppIcon.appiconset" / "icon-1024.png"
SIZE = 1024
SS = 2  # samples per pixel along each axis
PY, PX = (np.mgrid[0:SIZE * SS, 0:SIZE * SS].astype(np.float64) + 0.5) / SS


# ---- signed-distance helpers (negative inside) -------------------------------------------------

def seg(ax, ay, bx, by):
    """Distance to the segment a-b."""
    vx, vy = bx - ax, by - ay
    t = np.clip(((PX - ax) * vx + (PY - ay) * vy) / (vx * vx + vy * vy), 0, 1)
    return np.hypot(PX - (ax + t * vx), PY - (ay + t * vy))


def arc(cx, cy, r, start, end):
    """Distance to a circular arc going clockwise on screen from angle start to end (radians)."""
    ang = np.arctan2(PY - cy, PX - cx)
    span = (end - start) % (2 * math.pi)
    inside = (ang - start) % (2 * math.pi) <= span
    on_circle = np.abs(np.hypot(PX - cx, PY - cy) - r)
    e1 = np.hypot(PX - (cx + r * math.cos(start)), PY - (cy + r * math.sin(start)))
    e2 = np.hypot(PX - (cx + r * math.cos(end)), PY - (cy + r * math.sin(end)))
    return np.where(inside, on_circle, np.minimum(e1, e2))


def box(x0, y0, x1, y1):
    cx, cy, hx, hy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
    dx, dy = np.abs(PX - cx) - hx, np.abs(PY - cy) - hy
    return np.hypot(np.maximum(dx, 0), np.maximum(dy, 0)) + np.minimum(np.maximum(dx, dy), 0)


def round_union(a, b, r):
    """Union with an exact circular fillet of radius r in the corners where the two shapes meet."""
    u = np.maximum(r - a, 0)
    v = np.maximum(r - b, 0)
    return np.maximum(r, np.minimum(a, b)) - np.hypot(u, v)


# ---- the mark ---------------------------------------------------------------------------------

def swept_foot(stroke, inner_x, tip_x, up, yb):
    """Ends a stroke at the baseline like the feet of the reference A: the inner edge sweeps outward
    in one circular curve and meets the baseline in a sharp point on the outer side.
    inner_x/tip_x: where the inner and outer edges reach the baseline; up: unit vector up the inner edge."""
    along = (1.0 if tip_x > inner_x else -1.0, 0.0)
    length = abs(tip_x - inner_x)
    half = math.acos(along[0] * up[0] + along[1] * up[1]) / 2
    radius = length * math.tan(half)
    bis = unit(along[0] + up[0], along[1] + up[1])
    cx = inner_x + bis[0] * length / math.cos(half)
    cy = yb + bis[1] * length / math.cos(half)
    tangent_y = yb + up[1] * length                              # where the curve leaves the inner edge
    keep = np.minimum(PY - tangent_y, np.hypot(PX - cx, PY - cy) - radius)
    return np.maximum(stroke, keep)


def unit(dx, dy):
    n = math.hypot(dx, dy)
    return dx / n, dy / n


def r_mark(sx, top, h):
    """Signed distance of the R. sx = centre of the stem, top = top of the letter, h = height."""
    w = 0.18 * h                 # stroke weight
    yb = top + h                 # baseline
    ty = top + w / 2             # centreline of the top stroke
    r1 = 0.62 * w                # top-left turn (outer radius r1 + w/2, like the arch of the A)
    rb = (0.6 * h - w) / 2       # bowl radius (centreline)
    bx = sx + 0.32 * h           # where the bowl starts curving
    by = ty + 2 * rb             # centreline of the bowl's lower stroke

    stem = seg(sx, ty + r1, sx, yb + h) - w / 2
    stem = swept_foot(stem, sx + w / 2, sx - w / 2, (0.0, -1.0), yb)
    hook = np.minimum(arc(sx + r1, ty + r1, r1, math.pi, 1.5 * math.pi),   # rounded top-left
                      seg(sx + r1, ty, bx, ty))                             # top
    hook = np.minimum(hook, arc(bx, ty + rb, rb, -0.5 * math.pi, 0.5 * math.pi)) - w / 2  # bowl
    ret = box(sx, by - w / 2, bx, by + w / 2)                   # bowl's lower stroke, back to the stem
    body = np.minimum(round_union(stem, ret, 0.2 * w), hook)

    # Leg: a straight diagonal from the bowl's lower stroke to the baseline, blended into the bowl.
    px_, qx = sx + 0.36 * h, sx + 0.62 * h
    half_w = (w / 2) * math.hypot(1, (qx - px_) / (yb - by))   # half the leg's width along the baseline
    leg = seg(px_, by, qx + (qx - px_) * 0.5, yb + (yb - by) * 0.5) - w / 2
    leg = np.maximum(leg, by - PY)                              # starts flat inside the lower stroke
    leg = swept_foot(leg, qx - half_w, qx + half_w, unit(px_ - qx, by - yb), yb)
    body = round_union(body, leg, 0.2 * w)
    body = np.maximum(body, PY - yb)                             # nothing below the baseline

    # Dot sitting on the baseline, centred in the opening between the two feet at its own height.
    d = 1.0 * w
    row = int(round((yb - d / 2) * SS))
    inside = body[row] < 0
    xs = PX[row]
    start = int(np.searchsorted(xs, sx))
    gap_left = start + int(np.argmax(~inside[start:]))           # first white pixel right of the stem
    gap_right = gap_left + int(np.argmax(inside[gap_left:]))     # first black pixel of the leg
    dot_x = (xs[gap_left] + xs[gap_right]) / 2
    dot = np.hypot(PX - dot_x, PY - (yb - d / 2)) - d / 2
    return np.minimum(body, dot)


def render(dark=False):
    h = 450
    # Draw once, then move the mark so it looks centred: horizontally halfway between the centre of its
    # outline and its centre of weight (the stem side is heavier), vertically by its outline.
    sx0, top0 = 300.0, (SIZE - h) / 2
    ink0 = r_mark(sx0, top0, h) < 0
    xs, ys = PX[ink0], PY[ink0]
    cx = ((xs.min() + xs.max()) / 2 + xs.mean()) / 2
    cy = (ys.min() + ys.max()) / 2
    sd = r_mark(sx0 + SIZE / 2 - cx, top0 + SIZE / 2 - cy, h)
    ink = np.clip(0.5 - sd * SS, 0, 1)  # exact anti-aliasing from the distance
    small = ink.reshape(SIZE, SS, SIZE, SS).mean(axis=(1, 3))
    fg, bg = (255.0, 0.0) if dark else (0.0, 255.0)
    pixels = np.clip(bg + (fg - bg) * small + 0.5, 0, 255).astype(np.uint8)
    return np.repeat(pixels[..., None], 3, axis=2)


def ios_mask(pixels):
    """Preview only: iOS's rounded-square icon shape on a grey background."""
    n = pixels.shape[0]
    y, x = np.mgrid[0:n, 0:n] + 0.5
    r = n * 0.2237
    dx = np.maximum(np.abs(x - n / 2) - (n / 2 - r), 0)
    dy = np.maximum(np.abs(y - n / 2) - (n / 2 - r), 0)
    a = np.clip(r - np.hypot(dx, dy) + 0.5, 0, 1)[..., None]
    return (pixels * a + 200 * (1 - a)).astype(np.uint8)


def write_png(pixels, path):
    raw = b"".join(b"\x00" + row.tobytes() for row in pixels)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    h, w, _ = pixels.shape
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x89PNG\r\n\x1a\n"
                     + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw, 9))
                     + chunk(b"IEND", b""))


def main():
    design = sys.argv[1] if len(sys.argv) > 1 else "light"
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else OUT
    if design == "sheet":
        tiles = [ios_mask(render(dark)[::2, ::2]) for dark in (False, True)]
        gap = np.full((512, 48, 3), 200, np.uint8)
        row = np.concatenate([gap, tiles[0], gap, tiles[1], gap], axis=1)
        pad = np.full((48, row.shape[1], 3), 200, np.uint8)
        write_png(np.concatenate([pad, row, pad]), out)
    else:
        write_png(render(dark=design == "dark"), out)
    if out == OUT:
        (OUT.parent / "Contents.json").write_text(
            '{\n  "images" : [\n    {\n      "filename" : "icon-1024.png",\n      "idiom" : "universal",\n'
            '      "platform" : "ios",\n      "size" : "1024x1024"\n    }\n  ],\n'
            '  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n')
        (OUT.parents[1] / "Contents.json").write_text('{\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n')
    print("wrote", out)


if __name__ == "__main__":
    main()
