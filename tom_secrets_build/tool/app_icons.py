#!/usr/bin/env python3
"""Renders the apps' icons from design/tsm-icon.svg (macOS: Quick Look
renders the SVG, Pillow resizes it).

    python3 tom_secrets_build/tool/app_icons.py   (from app_secrets_manager)

Writes:
- the iOS/iPadOS icon set of tom_secrets_mobile (opaque, every size its
  Contents.json names);
- the Android launcher icons of tom_secrets_mobile (mipmap-*/ic_launcher.png);
- the macOS icon set of tom_secrets_app (the square shrunk to macOS's grid,
  824 of 1024 px, with rounded corners on transparency);
- the Windows icon of tom_secrets_app (windows/runner/resources/app_icon.ico)
  and its MSIX package's logos (windows/packaging/Assets);
- the Linux icon theme files of tom_secrets_app
  (linux/packaging/icons/hicolor/<size>x<size>/apps/de.kyaw.tomSecretsApp.png),
  which the Debian package installs;
- design/tsm-icon-1024.png and design/tsm-icon-512.png for the store listings.

Needs macOS (qlmanage) and Pillow. Run it again after changing the SVG and
commit what it wrote.
"""

import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw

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


def main() -> int:
    if shutil.which("qlmanage") is None:
        print("app_icons.py: needs macOS (qlmanage renders the SVG)", file=sys.stderr)
        return 2
    square = render(SVG)
    ios(square)
    android(square)
    macos(square)
    windows(square)
    linux(square)
    save(square, ROOT / "design" / "tsm-icon-1024.png", 1024)
    save(square, ROOT / "design" / "tsm-icon-512.png", 512)
    print("wrote the iOS, Android, macOS, Windows and Linux icons and the store PNGs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
