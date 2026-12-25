#!/usr/bin/env python3
# make-icon.py: turn Resources/Icon/AppIcon.svg into Resources/AppIcon.icns,
# the icon the Dock and Finder show for PentaxAI.
#
# Usage:  python3 scripts/make-icon.py
#
# Only needed after changing AppIcon.svg: the .icns is kept in the repository,
# so building the app (scripts/build-app.sh) doesn't need Python or this
# script. Needs the cairosvg library (python3 -m pip install cairosvg). Works
# on any system: it writes the .icns itself rather than using macOS's
# iconutil, with each size stored as a PNG, the way iconutil stores them.
# On a Mac, check the result with:
#   iconutil -c iconset Resources/AppIcon.icns -o /tmp/AppIcon.iconset

import os
import struct
import sys

try:
    import cairosvg
except ImportError:
    sys.exit("error: cairosvg is missing; install it with: python3 -m pip install cairosvg")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SVG = os.path.join(ROOT, "Resources", "Icon", "AppIcon.svg")
ICNS = os.path.join(ROOT, "Resources", "AppIcon.icns")

# The .icns entry types for each size in pixels, as an .iconset has them:
# icon_16x16 (icp4), icon_16x16@2x (ic11), icon_32x32 (icp5),
# icon_32x32@2x (ic12), icon_128x128 (ic07), icon_128x128@2x (ic13),
# icon_256x256 (ic08), icon_256x256@2x (ic14), icon_512x512 (ic09),
# icon_512x512@2x (ic10).
ENTRIES = [
    ("icp4", 16), ("ic11", 32),
    ("icp5", 32), ("ic12", 64),
    ("ic07", 128), ("ic13", 256),
    ("ic08", 256), ("ic14", 512),
    ("ic09", 512), ("ic10", 1024),
]


def main():
    pngs = {}
    chunks = []
    for kind, size in ENTRIES:
        if size not in pngs:
            pngs[size] = cairosvg.svg2png(url=SVG, output_width=size, output_height=size)
        data = pngs[size]
        chunks.append(kind.encode("ascii") + struct.pack(">I", 8 + len(data)) + data)
    body = b"".join(chunks)
    with open(ICNS, "wb") as f:
        f.write(b"icns" + struct.pack(">I", 8 + len(body)) + body)
    print(f"==> Wrote {os.path.relpath(ICNS, ROOT)} ({8 + len(body)} bytes, {len(ENTRIES)} sizes)")


if __name__ == "__main__":
    main()
