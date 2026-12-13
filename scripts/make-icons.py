#!/usr/bin/env python3
"""Rebuilds the app's icon files from the SVG sources in Resources/Brand.

Writes:
  Resources/AppIcon.icns                    app icon, 16 to 1024 px
  Resources/MenuBarIconTemplate.pdf         18 x 18 pt menu bar template (vector)
  Resources/Brand/sunbaba-social-preview.png  1280 x 640, for GitHub's social preview

Needs Python 3 and cairosvg (python3 -m pip install cairosvg). Runs on macOS or
Linux; it writes the .icns itself, so iconutil isn't needed. Run it after
changing any of the SVGs, and commit the results with them.
"""
import struct
import sys
from pathlib import Path

try:
    import cairosvg
except ImportError:
    sys.exit("make-icons.py needs cairosvg: python3 -m pip install cairosvg")

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "Resources" / "Brand"
APP_ICON = BRAND / "sunbaba-app-icon.svg"
# Simplified drawing (no wing, bigger eye, thicker bars) for 16 and 32 px.
APP_ICON_SMALL = BRAND / "sunbaba-app-icon-small.svg"

# The entries iconutil writes for a full .iconset: (type, pixel size).
ICNS_ENTRIES = [
    ("icp4", 16),    # 16 pt @1x
    ("ic11", 32),    # 16 pt @2x
    ("icp5", 32),    # 32 pt @1x
    ("ic12", 64),    # 32 pt @2x
    ("ic07", 128),   # 128 pt @1x
    ("ic13", 256),   # 128 pt @2x
    ("ic08", 256),   # 256 pt @1x
    ("ic14", 512),   # 256 pt @2x
    ("ic09", 512),   # 512 pt @1x
    ("ic10", 1024),  # 512 pt @2x
]


def png(svg: Path, size: int) -> bytes:
    return cairosvg.svg2png(url=str(svg), output_width=size, output_height=size)


def write_icns(out: Path) -> None:
    cache: dict[tuple[Path, int], bytes] = {}
    chunks = []
    for kind, size in ICNS_ENTRIES:
        svg = APP_ICON_SMALL if size <= 32 else APP_ICON
        data = cache.setdefault((svg, size), png(svg, size))
        chunks.append(kind.encode("ascii") + struct.pack(">I", 8 + len(data)) + data)
    body = b"".join(chunks)
    out.write_bytes(b"icns" + struct.pack(">I", 8 + len(body)) + body)


def main() -> None:
    resources = ROOT / "Resources"
    write_icns(resources / "AppIcon.icns")
    # dpi=72 so the SVG's 18 px canvas becomes an 18 pt page.
    cairosvg.svg2pdf(
        url=str(BRAND / "sunbaba-menubar-template.svg"),
        write_to=str(resources / "MenuBarIconTemplate.pdf"),
        dpi=72,
    )
    cairosvg.svg2png(
        url=str(BRAND / "sunbaba-social-preview.svg"),
        write_to=str(BRAND / "sunbaba-social-preview.png"),
    )
    print("Wrote Resources/AppIcon.icns, Resources/MenuBarIconTemplate.pdf and "
          "Resources/Brand/sunbaba-social-preview.png")


if __name__ == "__main__":
    main()
