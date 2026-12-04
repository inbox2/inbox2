#!/usr/bin/env python3
"""The Apple Vision Pro app icon: a round, layered take on the classic tile.

visionOS masks the icon to a circle and lifts its layers apart as you look at
it, so the square iPhone tile (rim and all) does not fit. Back: the classic
violet with the brand rim as a ring at the edge of the circle. Front: the "2"
alone, so it floats above the back. Middle stays clear.

    python3 brand/make-vision-icon.py      # needs rsvg-convert
"""
import subprocess, sys, tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from importlib import import_module
alt = import_module("make-alt-icons")  # TWO, GLYPH_* (the brand "2" path)

ROOT = Path(__file__).resolve().parent.parent
STACK = ROOT / "ui/ios/Resources/Assets.xcassets/AppIcon-vision.solidimagestack"
VIOLET = "#5E4AE3"                                   # the classic tile
RIM = ["#9896FF", "#F400A5", "#FD0085", "#FAC066"]   # the classic rim, top to bottom
SIZE = 1024
GLYPH_H = 470                                        # px tall, centred

def render(svg, out):
    with tempfile.NamedTemporaryFile("w", suffix=".svg", delete=False) as f:
        f.write(svg)
    subprocess.run(["rsvg-convert", "-w", str(SIZE), "-h", str(SIZE), f.name, "-o", str(out)], check=True)

def back():
    stops = "".join(f'<stop offset="{i / (len(RIM) - 1):.2f}" stop-color="{c}"/>' for i, c in enumerate(RIM))
    return (f'<svg width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}" xmlns="http://www.w3.org/2000/svg">'
            f'<defs><linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">{stops}</linearGradient>'
            f'<radialGradient id="glow" cx="0.5" cy="0.3" r="0.7">'
            f'<stop offset="0" stop-color="#7A68F0"/><stop offset="1" stop-color="{VIOLET}"/></radialGradient></defs>'
            f'<rect width="{SIZE}" height="{SIZE}" fill="url(#glow)"/>'
            f'<circle cx="512" cy="512" r="490" fill="none" stroke="url(#rim)" stroke-width="44"/></svg>')

def front():
    s = GLYPH_H / alt.GLYPH_H
    tx, ty = 512 - alt.GLYPH_CX * s, 512 - alt.GLYPH_CY * s
    return (f'<svg width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}" xmlns="http://www.w3.org/2000/svg">'
            f'<defs><linearGradient id="ink" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="#FBFAFF"/><stop offset="1" stop-color="#DBD5FF"/></linearGradient></defs>'
            f'<path d="{alt.TWO}" fill="url(#ink)" transform="translate({tx:.2f} {ty:.2f}) scale({s:.4f})"/></svg>')

def main():
    render(back(), STACK / "Back.solidimagestacklayer/Content.imageset/icon.png")
    render(front(), STACK / "Front.solidimagestacklayer/Content.imageset/clear.png")
    print("✓ wrote the visionOS icon layers in", STACK.relative_to(ROOT))

if __name__ == "__main__":
    main()
