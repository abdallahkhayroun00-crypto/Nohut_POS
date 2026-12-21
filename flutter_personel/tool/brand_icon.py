"""Nohut launcher icons from the shop's real logo (owner 2026-12-21: "design
ikon zwin"). Deep Nohut green with a soft light, a gold ring and the logo on a
cream badge, so the green logo lines stay visible. Writes legacy icons, a
round icon and an Android 8+ adaptive icon (foreground in the safe zone)."""
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageOps

GREEN = (18, 59, 45)
GREEN_LIGHT = (36, 98, 72)
GOLD = (199, 161, 93)
CREAM = (247, 245, 238)
args = [a for a in sys.argv[1:] if not a.startswith("--")]
ROOT = Path(args[0]) if args else Path("android/app/src/main/res")
logo = Image.open("assets/nohut-logo.webp").convert("RGBA")


def background(size):
    bg = Image.new("RGBA", (size, size), GREEN + (255,))
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse(
        (-size * .25, -size * .35, size * .95, size * .75), fill=GREEN_LIGHT + (255,))
    bg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(size * .18)))
    return bg


def badge(size, scale):
    """Cream disc with a gold ring and the logo, `scale` of the canvas."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = round(size * scale)
    off = (size - d) // 2
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse((off, off + d * .03, off + d, off + d * 1.03), fill=(0, 0, 0, 90))
    layer.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(size * .025)))
    draw = ImageDraw.Draw(layer)
    draw.ellipse((off, off, off + d, off + d), fill=GOLD + (255,))
    ring = max(2, round(d * .035))
    draw.ellipse((off + ring, off + ring, off + d - ring, off + d - ring), fill=CREAM + (255,))
    inner = round(d * .88)
    mark = ImageOps.contain(logo, (inner, inner), Image.LANCZOS)
    layer.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
    return layer


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0) + img.size, radius, fill=255)
    out = Image.new("RGBA", img.size, (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def legacy(size):
    s = size * 4
    icon = background(s)
    icon.alpha_composite(badge(s, .84))
    return rounded(icon, s * .22).resize((size, size), Image.LANCZOS)


def round_icon(size):
    s = size * 4
    icon = background(s)
    icon.alpha_composite(badge(s, .86))
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, s, s), fill=255)
    out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    out.paste(icon, (0, 0), mask)
    return out.resize((size, size), Image.LANCZOS)


densities = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
for density, size in densities.items():
    folder = ROOT / f"mipmap-{density}"
    folder.mkdir(parents=True, exist_ok=True)
    legacy(size).save(folder / "ic_launcher.png")
    round_icon(size).save(folder / "ic_launcher_round.png")
    # Adaptive layers are 108dp; the visible safe zone is the middle 66dp.
    a = size * 108 // 48
    background(a * 2).resize((a, a), Image.LANCZOS).save(folder / "ic_launcher_background.png")
    badge(a * 2, .60).resize((a, a), Image.LANCZOS).save(folder / "ic_launcher_foreground.png")

anydpi = ROOT / "mipmap-anydpi-v26"
anydpi.mkdir(parents=True, exist_ok=True)
xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
       '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
       '    <background android:drawable="@mipmap/ic_launcher_background"/>\n'
       '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
       '</adaptive-icon>\n')
(anydpi / "ic_launcher.xml").write_text(xml)
(anydpi / "ic_launcher_round.xml").write_text(xml)

manifest = ROOT.parent / "AndroidManifest.xml"
if manifest.exists():
    text = manifest.read_text()
    if "android:roundIcon" not in text:
        text = text.replace('android:icon="@mipmap/ic_launcher"',
                            'android:icon="@mipmap/ic_launcher"\n        android:roundIcon="@mipmap/ic_launcher_round"')
        manifest.write_text(text)

if "--web" in sys.argv:
    # Same icon for the PWA (any + maskable) and iPhone home screen.
    web = Path("web/icons")
    for n in (192, 512):
        legacy(n).save(web / f"Icon-{n}.png")
        full = background(n * 2)
        full.alpha_composite(badge(n * 2, .66))
        full.resize((n, n), Image.LANCZOS).save(web / f"Icon-maskable-{n}.png")
    apple = background(720)
    apple.alpha_composite(badge(720, .84))
    apple.resize((180, 180), Image.LANCZOS).convert("RGB").save(web / "apple-touch-icon.png")
print("Nohut brand Android icons created")
