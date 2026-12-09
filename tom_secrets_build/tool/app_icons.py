#!/usr/bin/env python3
"""Renders the apps' icons from design/tsm-icon.svg (macOS: Quick Look
renders the SVG, Pillow resizes it).

    python3 tom_secrets_build/tool/app_icons.py   (from app_secrets_manager)

Writes:
- the iOS/iPadOS icon set of tom_secrets_mobile (opaque, every size its
  Contents.json names);
- the iOS launch image of tom_secrets_mobile (LaunchImage.imageset: the icon
  with rounded corners, 160 points, on the launch screen's white);
- the Android launcher icons of tom_secrets_mobile (mipmap-*/ic_launcher.png);
- the macOS icon set of tom_secrets_app (the square shrunk to macOS's grid,
  824 of 1024 px, with rounded corners on transparency);
- the Windows icon of tom_secrets_app (windows/runner/resources/app_icon.ico)
  and its MSIX package's logos (windows/packaging/Assets);
- the Linux icon theme files of tom_secrets_app
  (linux/packaging/icons/hicolor/<size>x<size>/apps/de.kyaw.tomSecretsApp.png),
  which the Debian package installs;
- design/tsm-icon-1024.png and design/tsm-icon-512.png for the store listings;
- design/play-feature-graphic.png, Google Play's 1024 x 500 feature graphic
  (the icon on its own background, the name and a tagline in Roboto from the
  Flutter SDK: FLUTTER_ROOT, else the flutter on PATH).

Needs macOS (qlmanage) and Pillow. Run it again after changing the SVG and
commit what it wrote.
"""

import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(__file__).resolve().parents[2]
SVG = ROOT / "design" / "tsm-icon.svg"


def render(svg: pathlib.Path, size: int = 1024) -> Image.Image:
    """The SVG as an RGB image of size x size, rendered by Quick Look."""
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(
            ["qlmanage", "-t", "-s", str(size), "-o", tmp, str(svg)],
            check=True,
            capture_output=True,
        )
        image = Image.open(pathlib.Path(tmp) / f"{svg.name}.png")
        image.load()
    # Opaque: the SVG paints every pixel; the alpha channel is dropped.
    return image.convert("RGB").resize((size, size), Image.LANCZOS)


def save(image: Image.Image, path: pathlib.Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    image.resize((size, size), Image.LANCZOS).save(path, "PNG", optimize=True)


def ios(square: Image.Image) -> None:
    folder = ROOT / "tom_secrets_mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset"
    contents = json.loads((folder / "Contents.json").read_text())
    for entry in contents["images"]:
        name = entry.get("filename")
        if not name:
            continue
        points = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].rstrip("x"))
        save(square, folder / name, round(points * scale))


def ios_launch(square: Image.Image) -> None:
    """The launch screen's image: the icon with rounded corners on
    transparency, 160 points at 1x, 2x and 3x."""
    folder = ROOT / "tom_secrets_mobile/ios/Runner/Assets.xcassets/LaunchImage.imageset"
    rounded = square.convert("RGBA")
    mask = Image.new("L", rounded.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, rounded.width - 1, rounded.height - 1), radius=225, fill=255
    )
    rounded.putalpha(mask)
    for scale, name in ((1, "LaunchImage.png"), (2, "LaunchImage@2x.png"), (3, "LaunchImage@3x.png")):
        rounded.resize((160 * scale, 160 * scale), Image.LANCZOS).save(
            folder / name, "PNG", optimize=True
        )


def android(square: Image.Image) -> None:
    res = ROOT / "tom_secrets_mobile/android/app/src/main/res"
    for density, size in {
        "mdpi": 48,
        "hdpi": 72,
        "xhdpi": 96,
        "xxhdpi": 144,
        "xxxhdpi": 192,
    }.items():
        save(square, res / f"mipmap-{density}" / "ic_launcher.png", size)


def mac_shape(square: Image.Image) -> Image.Image:
    """The square on macOS's icon grid: 824 px with rounded corners,
    centred in 1024 px of transparency."""
    inner = 824
    radius = 185
    body = square.resize((inner, inner), Image.LANCZOS).convert("RGBA")
    mask = Image.new("L", (inner, inner), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, inner - 1, inner - 1), radius=radius, fill=255
    )
    body.putalpha(mask)
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    offset = (1024 - inner) // 2
    canvas.paste(body, (offset, offset), body)
    return canvas


def macos(square: Image.Image) -> None:
    folder = ROOT / "tom_secrets_app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
    shaped = mac_shape(square)
    for size in (16, 32, 64, 128, 256, 512, 1024):
        save(shaped, folder / f"app_icon_{size}.png", size)


def windows(square: Image.Image) -> None:
    path = ROOT / "tom_secrets_app/windows/runner/resources/app_icon.ico"
    square.save(path, sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    # The MSIX package's logos (AppxManifest.xml names them): the Store
    # logo, the Start tile and the taskbar icon (plated and unplated).
    assets = ROOT / "tom_secrets_app/windows/packaging/Assets"
    for name, size in {
        "StoreLogo.png": 50,
        "Square150x150Logo.png": 150,
        "Square44x44Logo.png": 44,
        "Square44x44Logo.targetsize-44_altform-unplated.png": 44,
    }.items():
        save(square, assets / name, size)


def linux(square: Image.Image) -> None:
    icons = ROOT / "tom_secrets_app/linux/packaging/icons/hicolor"
    for size in (16, 32, 48, 64, 128, 256, 512):
        save(square, icons / f"{size}x{size}" / "apps" / "de.kyaw.tomSecretsApp.png", size)


def roboto(weight: str, size: int) -> ImageFont.FreeTypeFont:
    """Roboto of [weight] from the Flutter SDK's material fonts."""
    import os

    root = os.environ.get("FLUTTER_ROOT")
    if not root:
        flutter = shutil.which("flutter")
        if flutter is None:
            raise SystemExit("app_icons.py: no Flutter SDK (FLUTTER_ROOT or flutter on PATH)")
        root = str(pathlib.Path(flutter).resolve().parents[1])
    path = pathlib.Path(root) / "bin/cache/artifacts/material_fonts" / f"Roboto-{weight}.ttf"
    return ImageFont.truetype(str(path), size)


def feature_graphic(square: Image.Image) -> None:
    """Google Play's feature graphic, 1024 x 500: the icon at full height on
    the left, its background's vertical gradient carried on to the right
    (each row the colour of the icon's right edge), the name and a tagline."""
    icon = square.resize((500, 500), Image.LANCZOS)
    image = Image.new("RGB", (1024, 500))
    for y in range(500):
        image.paste(icon.getpixel((499, y)), (500, y, 1024, y + 1))
    image.paste(icon, (0, 0))
    draw = ImageDraw.Draw(image)
    light = sum(icon.getpixel((499, 250))) / 3 > 128
    ink = (20, 28, 26) if light else (255, 255, 255)
    soft = (60, 72, 70) if light else (215, 230, 226)
    draw.text((520, 140), "Tom Secrets", font=roboto("Bold", 64), fill=ink)
    draw.text((520, 215), "Manager", font=roboto("Bold", 64), fill=ink)
    for i, line in enumerate(
        ["Passwords and developer secrets", "in KDBX vaults on your own GitHub"]
    ):
        draw.text((522, 310 + i * 40), line, font=roboto("Regular", 28), fill=soft)
    image.save(ROOT / "design" / "play-feature-graphic.png")


def main() -> int:
    if shutil.which("qlmanage") is None:
        print("app_icons.py: needs macOS (qlmanage renders the SVG)", file=sys.stderr)
        return 2
    square = render(SVG)
    ios(square)
    ios_launch(square)
    android(square)
    macos(square)
    windows(square)
    linux(square)
    save(square, ROOT / "design" / "tsm-icon-1024.png", 1024)
    save(square, ROOT / "design" / "tsm-icon-512.png", 512)
    feature_graphic(square)
    print("wrote the iOS, Android, macOS, Windows and Linux icons, the store PNGs and the feature graphic")
    return 0


if __name__ == "__main__":
    sys.exit(main())
