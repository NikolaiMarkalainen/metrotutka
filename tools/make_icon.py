"""Draw the Metrotutka launcher icon: a white metro train front on orange.

Writes Android legacy and adaptive icons and the iOS app icons into the app.
Usage: python3 tools/make_icon.py app /tmp/icon-preview.png  (needs Pillow)
"""
import json
import os
import sys

from PIL import Image, ImageDraw

ORANGE = (255, 99, 25, 255)
WHITE = (255, 255, 255, 255)
CLEAR = (0, 0, 0, 0)
S = 4096  # drawing size, scaled down at the end for smooth edges


def train(draw, cx, cy, scale, cut):
    """A train front centred at (cx, cy). `scale` is the body width in px.
    `cut` is the colour of the windows and lights (orange, or clear for a
    transparent foreground)."""
    w = scale
    h = scale * 1.12
    x0, y0 = cx - w / 2, cy - h / 2
    x1, y1 = cx + w / 2, cy + h / 2
    r = w * 0.22
    # Body.
    draw.rounded_rectangle([x0, y0, x1, y1], radius=r, fill=WHITE)
    # Destination sign strip on top.
    sy0 = y0 + h * 0.07
    draw.rounded_rectangle([cx - w * 0.26, sy0, cx + w * 0.26, sy0 + h * 0.07], radius=h * 0.035, fill=cut)
    # Big windscreen.
    wy0 = y0 + h * 0.19
    wy1 = y0 + h * 0.56
    draw.rounded_rectangle([x0 + w * 0.1, wy0, x1 - w * 0.1, wy1], radius=w * 0.09, fill=cut)
    # Headlights.
    ly = y0 + h * 0.76
    lr = w * 0.075
    for lx in (x0 + w * 0.22, x1 - w * 0.22):
        draw.ellipse([lx - lr, ly - lr, lx + lr, ly + lr], fill=cut)
    # Track under the train: two rails splaying out.
    ty = y1 + h * 0.06
    tw = h * 0.05
    draw.line([(x0 + w * 0.18, ty), (x0 - w * 0.02, ty + h * 0.16)], fill=WHITE, width=int(tw))
    draw.line([(x1 - w * 0.18, ty), (x1 + w * 0.02, ty + h * 0.16)], fill=WHITE, width=int(tw))


def full_icon(rounded):
    """Orange square (optionally rounded) with the train, for legacy Android and iOS."""
    img = Image.new("RGBA", (S, S), CLEAR if rounded else ORANGE)
    d = ImageDraw.Draw(img)
    if rounded:
        d.rounded_rectangle([0, 0, S - 1, S - 1], radius=S * 0.22, fill=ORANGE)
    train(d, S / 2, S * 0.45, S * 0.5, ORANGE)
    return img


def foreground():
    """Adaptive icon foreground: the train in the middle 66% safe zone, on clear."""
    img = Image.new("RGBA", (S, S), CLEAR)
    d = ImageDraw.Draw(img)
    train(d, S / 2, S * 0.46, S * 0.42, CLEAR)
    return img


def save(img, path, size, rgb=False):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    out = img.resize((size, size), Image.LANCZOS)
    if rgb:
        out = out.convert("RGB")
    out.save(path, optimize=True)


def main():
    app, preview = sys.argv[1], sys.argv[2]
    res = os.path.join(app, "android/app/src/main/res")
    legacy = full_icon(rounded=True)
    fg = foreground()
    for name, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        save(legacy, f"{res}/mipmap-{name}/ic_launcher.png", px)
        save(fg, f"{res}/mipmap-{name}/ic_launcher_foreground.png", px * 108 // 48)

    os.makedirs(f"{res}/mipmap-anydpi-v26", exist_ok=True)
    with open(f"{res}/mipmap-anydpi-v26/ic_launcher.xml", "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@color/ic_launcher_background"/>\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
            '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
            "</adaptive-icon>\n"
        )
    with open(f"{res}/values/ic_launcher_background.xml", "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<resources>\n"
            '    <color name="ic_launcher_background">#FF6319</color>\n'
            "</resources>\n"
        )

    # iOS: square, no transparency (iOS rounds the corners itself).
    ios = os.path.join(app, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    if os.path.isdir(ios):
        square = full_icon(rounded=False)
        with open(os.path.join(ios, "Contents.json")) as f:
            contents = json.load(f)
        for entry in contents["images"]:
            name = entry.get("filename")
            if not name:
                continue
            base = float(entry["size"].split("x")[0])
            px = round(base * int(entry["scale"].rstrip("x")))
            save(square, os.path.join(ios, name), px, rgb=True)

    # Preview: legacy icon, and the adaptive icon as a circle launcher shows it.
    circle = Image.new("RGBA", (S, S), ORANGE)
    circle.alpha_composite(fg)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, S - 1, S - 1], fill=255)
    circle.putalpha(mask)
    sheet = Image.new("RGBA", (1100, 560), (240, 240, 240, 255))
    sheet.alpha_composite(legacy.resize((480, 480), Image.LANCZOS), (40, 40))
    sheet.alpha_composite(circle.resize((480, 480), Image.LANCZOS), (580, 40))
    sheet.save(preview)


main()
