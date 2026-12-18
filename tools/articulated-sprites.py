#!/usr/bin/env python3
"""Cut out the approved articulated sprites and trace silhouettes.

Sources (user-approved 2026-12-18) in ../articulated-sprites/:
  tractor (flat-nose) 3a74a1fc, semi trailer box 0d12eec9
  (front bumps trimmed), small trailer d4e0bc61.
Pipeline matches the car sprites: greenness key (g - max(r,b)),
alpha ramp, despill (green capped at max(r,b)+15), 1px alpha
erosion, bbox crop, resize to width 512. Outputs PNG asset sets
car-semi / car-trailer-semi / car-trailer-small and prints the
Swift silhouette entries for Core/SilhouetteData.swift
(marching squares alpha=40 + Douglas-Peucker, as the web tool).
"""
import math
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT.parent / "articulated-sprites"
sys.path.insert(0, str(ROOT.parent.parent / "parking-simulator-overnight" / "repo" / "tools"))
from importlib import util as _u
_spec = _u.spec_from_file_location(
    "extract", ROOT.parent.parent / "parking-simulator-overnight" / "repo"
    / "tools" / "extract-silhouettes.py")
_extract = _u.module_from_spec(_spec)
_spec.loader.exec_module(_extract)
marching_squares = _extract.marching_squares
simplify_closed = _extract.simplify_closed
max_deviation = _extract.max_deviation

# id, source file, drawn length m, body width m, spriteBodyFrac,
# trim front bumps (trailer box only)
SPRITES = [
    ("semi", "media-generation-photorealistic-top-down-orthog-0-3a74a1fc-d79a-4945-a0ef-e8a490375500.webp",
     6.8, 2.55, 0.74, False),
    ("trailer-semi", "media-generation-photorealistic-top-down-orthog-0-0d12eec9-4f4b-4073-952c-83d5cd67eaf3.webp",
     13.75, 2.55, 0.894, True),
    ("trailer-small", "media-generation-photorealistic-top-down-orthog-0-d4e0bc61-0d05-42ec-b5a0-b778822b96cf.webp",
     3.5, 1.8, 0.75, False),
]


def cutout(name, trim_front_bumps):
    a = np.asarray(Image.open(SRC / name).convert("RGB")).astype(np.float64)
    g = a[:, :, 1] - np.maximum(a[:, :, 0], a[:, :, 2])
    alpha = np.clip((60 - g) / 50, 0, 1) * 255
    cap = np.maximum(a[:, :, 0], a[:, :, 2]) + 15
    a[:, :, 1] = np.minimum(a[:, :, 1], cap)
    img = Image.fromarray(np.dstack([a, alpha]).astype(np.uint8), "RGBA")
    img.putalpha(img.split()[3].filter(ImageFilter.MinFilter(3)))  # erode 1px
    if trim_front_bumps:
        al = np.asarray(img)[:, :, 3] > 40
        widths = np.array([
            (np.where(r)[0].max() - np.where(r)[0].min() + 1) if r.any() else 0
            for r in al])
        body_w = np.percentile(widths[widths > 0], 90)
        top = next(y for y, w in enumerate(widths) if w > 0.9 * body_w)
        arr = np.asarray(img).copy()
        arr[:top, :, 3] = 0  # the two small front protrusions
        img = Image.fromarray(arr, "RGBA")
    bbox = img.split()[3].point(lambda v: 255 if v > 40 else 0).getbbox()
    img = img.crop(bbox)
    h = round(img.height * 512 / img.width)
    return img.resize((512, h), Image.LANCZOS)


def silhouette(img, length, width, frac):
    W, H = img.size
    alpha = np.asarray(img)[:, :, 3]
    contour = marching_squares(alpha)
    draw_l, draw_w = length, width / frac
    norm = [((x + 0.5) / W, (y + 0.5) / H) for x, y in contour]
    metres = [((0.5 - v) * draw_l, (u - 0.5) * draw_w) for u, v in norm]
    eps = 0.004
    for _ in range(80):
        poly_m = simplify_closed(metres, eps)
        if len(poly_m) > 110:
            eps *= 1.2
        elif len(poly_m) < 36:
            eps /= 1.2
        else:
            break
    dev = max_deviation(metres[::3], poly_m) * 100
    poly_norm = [(0.5 + ly / draw_w, 0.5 - lx / draw_l) for lx, ly in poly_m]
    return poly_norm, dev


def main():
    preview = Image.new("RGB", (3 * 360, 900), (71, 75, 82))
    draw = ImageDraw.Draw(preview)
    for i, (sid, name, length, width, frac, trim) in enumerate(SPRITES):
        img = cutout(name, trim)
        asset = ROOT / "App/Assets.xcassets" / f"car-{sid}.imageset"
        asset.mkdir(parents=True, exist_ok=True)
        img.save(asset / f"car-{sid}.png")
        (asset / "Contents.json").write_text(
            '{\n  "images": [\n    {\n      "filename": "car-%s.png",\n'
            '      "idiom": "universal",\n      "scale": "1x"\n    }\n  ],\n'
            '  "info": {\n    "author": "xcode",\n    "version": 1\n  }\n}\n' % sid)
        pts, dev = silhouette(img, length, width, frac)
        print(f"{sid}: {img.size[0]}x{img.size[1]} points={len(pts)} "
              f"max deviation={dev:.2f}cm frac={frac}")
        print(f'        "{sid}": ['
              + ", ".join(f"({u:.4f}, {v:.4f})" for u, v in pts) + "],")
        scale = min(320 / img.width, 830 / img.height)
        w, h = round(img.width * scale), round(img.height * scale)
        x0, y0 = i * 360 + (360 - w) // 2, 40
        thumb = img.resize((w, h), Image.LANCZOS)
        preview.paste(thumb, (x0, y0), thumb)
        poly = [(x0 + u * w, y0 + v * h) for u, v in pts]
        draw.line(poly + poly[:1], fill=(255, 60, 60), width=2)
        draw.text((i * 360 + 12, 12), f"{sid} {len(pts)}pts dev {dev:.1f}cm",
                  fill=(255, 255, 255))
    out = ROOT.parent / "articulated-sprites" / "silhouette-check.png"
    preview.save(out)
    print("preview", out)


if __name__ == "__main__":
    main()
