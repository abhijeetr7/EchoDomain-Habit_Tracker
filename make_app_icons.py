#!/usr/bin/env python3
"""Generate the 8 alternate app icons (spec §3.13) as PNG sets.

Draws the Ripple identity — a concentric water-ring glyph on each icon's
background. Sizes: 1024 marketing + required home-screen sizes. Xcode consumes
the 1024px originals (single-size icons since iOS 12); the full set is
generated anyway for App Store + legacy fallbacks.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parents[1] / "ios" / "Resources" / "AppIcons"
OUT.mkdir(parents=True, exist_ok=True)

SIZES = [1024, 180, 120, 80, 60, 58, 40, 29, 20]

ICONS = {
    "AppIcon-Classic": ("#2DD4BF", "#0B2733"),
    "AppIcon-Dark":    ("#2DD4BF", "#000000"),
    "AppIcon-Bloom":   ("#F9A8D4", "#1E1030"),
    "AppIcon-Koi":     ("#F97316", "#14261E"),
    "AppIcon-Dawn":    ("#FBBF24", "#331A0E"),
    "AppIcon-Grove":   ("#4ADE80", "#0E2417"),
    "AppIcon-Violet":  ("#A78BFA", "#191228"),
    "AppIcon-Mono":    ("#E7E7EF", "#1A1A1A"),
}

def draw_ring(draw, cx, cy, r, width, color):
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], outline=color, width=width)

def make_icon(name, fg, bg):
    size = 1024
    img = Image.new("RGB", (size, size), bg)
    # vertical depth
    grad = Image.new("L", (1, size))
    for y in range(size):
        grad.putpixel((0, y), int(36 * (y / size)))
    shade = Image.new("RGB", (size, size), fg)
    shade.putalpha(grad.resize((size, size)))
    img = Image.alpha_composite(img.convert("RGBA"), shade)

    d = ImageDraw.Draw(img)
    cx, cy = size / 2, size / 2
    # the ripple glyph: three concentric rings, slightly offset upward,
    # innermost filled softly — reads as a water ripple at small sizes.
    base = size * 0.10
    widths = [26, 20, 15]
    radii = [base * 4.6, base * 3.2, base * 1.9]
    for r, w in zip(radii, widths):
        draw_ring(d, cx, cy, r, w, fg)
    # soft inner disc
    d.ellipse(
        [cx - base * 1.15, cy - base * 1.15, cx + base * 1.15, cy + base * 1.15],
        fill=fg,
    )
    # subtle glow under the glyph
    glow = img.filter(ImageFilter.GaussianBlur(14))

    out_1024 = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    return glow, out_1024

for name, (fg, bg) in ICONS.items():
    folder = OUT / name
    folder.mkdir(exist_ok=True)
    _, img1024 = make_icon(name, fg, bg)
    for size in SIZES:
        im = img1024.resize((size, size), Image.LANCZOS)
        im.save(folder / f"{name}-{size}.png")
    img1024.save(folder / f"{name}-1024.png")
    print(f"rendered {name}: {len(SIZES)} sizes")

print("all 8 icon sets generated under", OUT)
