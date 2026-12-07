#!/usr/bin/env python3
"""Generates the Hush app icon and README/social images.

Outputs:
  assets/icon-1024.png          master icon
  assets/icon-256.png           README header
  assets/social-preview.png     1280x640 repo social card
  Resources/AppIcon.icns        built with iconutil from a temporary .iconset

Requires Pillow and numpy. Run from anywhere: python3 scripts/make-icon.py
"""
import math
import os
import shutil
import subprocess
import tempfile

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SS = 4  # supersampling factor; artwork coordinates are on a 1024 grid

PLATE_TOP = "#5163FF"
PLATE_BOTTOM = "#141A5C"
GLOW = "#8FA0FF"
GLYPH_TOP = "#FFFFFF"
GLYPH_BOTTOM = "#DCE2FF"
SHADOW = "#070A2E"
CARD_BG_TOP = "#11153F"
CARD_BG_BOTTOM = "#070920"


def rgb(hex_color):
    return np.array([int(hex_color[i:i + 2], 16) for i in (1, 3, 5)], np.float32)


def fill(mask, color_top, color_bottom=None, angle=0.0):
    """RGBA layer filled with a linear gradient, alpha taken from mask."""
    n = mask.size[0]
    if color_bottom is None:
        color_bottom = color_top
    y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n
    t = np.clip(y * math.cos(angle) + (x - 0.5) * math.sin(angle), 0, 1)[..., None]
    px = rgb(color_top) * (1 - t) + rgb(color_bottom) * t
    a = np.asarray(mask, np.float32)[..., None]
    return Image.fromarray(np.concatenate([px, a], 2).astype(np.uint8), "RGBA")


def plate_mask(n, inset):
    m = Image.new("L", (n, n), 0)
    side = n - 2 * inset
    ImageDraw.Draw(m).rounded_rectangle([inset, inset, n - inset - 1, n - inset - 1],
                                        radius=side * 0.225, fill=255)
    return m


def radial(n, cx, cy, r, strength):
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    d = np.sqrt((x - cx) ** 2 + (y - cy) ** 2) / r
    return Image.fromarray((np.clip(1 - d, 0, 1) ** 2 * 255 * strength).astype(np.uint8))


def glyph_mask(n, small):
    """Crescent moon with a keyhole cut through its body."""
    s = n / 1024
    m = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(m)

    def box(cx, cy, r):
        return [(cx - r) * s, (cy - r) * s, (cx + r) * s, (cy + r) * s]

    # Small sizes get a fatter crescent and a bigger keyhole so both survive 16px.
    R = 292 if small else 282
    cut_r = 236 if small else 240
    off = (150, -128) if small else (162, -138)
    cx, cy = 514, 534
    d.ellipse(box(cx, cy, R), fill=255)
    d.ellipse(box(cx + off[0], cy + off[1], cut_r), fill=0)

    kx, ky = (cx - 118, cy + 46) if small else (cx - 112, cy + 52)
    head = 62 if small else 50
    neck, foot, depth = (30, 50, 150) if small else (22, 40, 132)
    d.ellipse(box(kx, ky - 18, head), fill=0)
    d.polygon([((kx - neck) * s, (ky - 4) * s), ((kx + neck) * s, (ky - 4) * s),
               ((kx + foot) * s, (ky + depth) * s), ((kx - foot) * s, (ky + depth) * s)], fill=0)
    return m


def stars(n):
    s = n / 1024
    m = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(m)
    for x, y, r, a in ((728, 316, 30, 240), (810, 430, 16, 190), (676, 452, 10, 150)):
        pts = []
        for i in range(8):
            ang = i * math.pi / 4
            rr = r if i % 2 == 0 else r * 0.38
            pts.append(((x + rr * math.cos(ang)) * s, (y + rr * math.sin(ang)) * s))
        d.polygon(pts, fill=a)
    return m


def render_icon(size, small=False):
    n = 1024 * SS
    canvas = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    plate = plate_mask(n, 100 * SS)

    drop = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    drop.putalpha(plate.point(lambda p: int(p * 0.42)))
    drop = drop.transform((n, n), Image.AFFINE, (1, 0, 0, 0, 1, -12 * SS))
    canvas.alpha_composite(drop.filter(ImageFilter.GaussianBlur(14 * SS)))

    canvas.alpha_composite(fill(plate, PLATE_TOP, PLATE_BOTTOM, angle=0.35))
    glow = radial(n, 440 * SS, 400 * SS, 470 * SS, 0.55)
    glow = Image.fromarray(np.minimum(np.asarray(glow), np.asarray(plate)))
    canvas.alpha_composite(fill(glow, GLOW))

    # Thin light rim along the top edge of the plate for a hint of glass.
    inner = plate_mask(n, 103 * SS)
    rim = np.clip(np.asarray(plate, np.float32) - np.asarray(inner, np.float32), 0, 255)
    y = np.linspace(1, 0, n, dtype=np.float32)[:, None] ** 2
    canvas.alpha_composite(fill(Image.fromarray((rim * y * 0.35).astype(np.uint8)), "#FFFFFF"))

    g = glyph_mask(n, small)
    if not small:
        st = Image.fromarray(np.minimum(np.asarray(stars(n)), np.asarray(plate)))
        canvas.alpha_composite(fill(st, "#FFFFFF"))

    sh = g.transform((n, n), Image.AFFINE, (1, 0, 0, 0, 1, -18 * SS)).filter(ImageFilter.GaussianBlur(22 * SS))
    canvas.alpha_composite(fill(sh.point(lambda p: int(p * 0.55)), SHADOW))
    canvas.alpha_composite(fill(g, GLYPH_TOP, GLYPH_BOTTOM))

    return canvas.resize((size, size), Image.LANCZOS)


def font(size, weight, rounded=True):
    names = ["SFNSRounded.ttf", "SFNS.ttf"] if rounded else ["SFNS.ttf"]
    for name in names + ["HelveticaNeue.ttc"]:
        path = os.path.join("/System/Library/Fonts", name)
        if os.path.exists(path):
            f = ImageFont.truetype(path, size)
            try:
                axes = f.get_variation_axes()
                f.set_variation_by_axes([weight if b"Weight" in a["name"] else a["default"] for a in axes])
            except OSError:
                pass
            return f
    return ImageFont.load_default(size)


def social_preview(icon):
    w, h = 1280, 640
    bg = Image.new("RGBA", (w, h))
    t = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    px = rgb(CARD_BG_TOP) * (1 - t) + rgb(CARD_BG_BOTTOM) * t
    bg = Image.fromarray(np.broadcast_to(px, (h, w, 3)).astype(np.uint8)).convert("RGBA")
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    d = np.sqrt((xx - 360) ** 2 + (yy - 320) ** 2) / 520
    glow = (np.clip(1 - d, 0, 1) ** 2 * 120).astype(np.uint8)
    bg.alpha_composite(_solid(w, h, "#3A47D6", glow))

    ic = icon.resize((440, 440), Image.LANCZOS)
    bg.alpha_composite(ic, (140, 100))

    draw = ImageDraw.Draw(bg)
    draw.text((620, 330), "hush", font=font(176, 760), fill="#FFFFFF", anchor="ls")
    tag = font(40, 500, rounded=False)
    draw.text((628, 400), "Stop macOS prompts from", font=tag, fill="#C9CFF5", anchor="ls")
    draw.text((628, 452), "stealing your focus.", font=tag, fill="#C9CFF5", anchor="ls")
    return bg.convert("RGB")


def _solid(w, h, color, alpha):
    px = np.broadcast_to(rgb(color), (h, w, 3))
    return Image.fromarray(np.concatenate([px, alpha[..., None].astype(np.float32)], 2).astype(np.uint8), "RGBA")


def main():
    assets = os.path.join(ROOT, "assets")
    resources = os.path.join(ROOT, "Resources")
    os.makedirs(assets, exist_ok=True)
    os.makedirs(resources, exist_ok=True)

    master = render_icon(1024)
    master.save(os.path.join(assets, "icon-1024.png"), optimize=True)
    master.resize((256, 256), Image.LANCZOS).save(os.path.join(assets, "icon-256.png"), optimize=True)
    social_preview(master).save(os.path.join(assets, "social-preview.png"), optimize=True)

    tiny = {px: render_icon(px, small=True) for px in (16, 32, 64)}
    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.mkdir(iconset)
        for base in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                px = base * scale
                img = tiny.get(px) or master.resize((px, px), Image.LANCZOS)
                suffix = "" if scale == 1 else "@2x"
                img.save(os.path.join(iconset, f"icon_{base}x{base}{suffix}.png"))
        out = os.path.join(resources, "AppIcon.icns")
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out], check=True)
        if os.environ.get("HUSH_ICON_KEEP_ICONSET"):
            shutil.copytree(iconset, os.environ["HUSH_ICON_KEEP_ICONSET"], dirs_exist_ok=True)
    print("wrote assets/icon-1024.png, assets/icon-256.png, assets/social-preview.png, Resources/AppIcon.icns")


if __name__ == "__main__":
    main()
