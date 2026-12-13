#!/usr/bin/env python3
"""Writes the app's icon variants, app/web/icons/*.png, by recolouring icon.svg. Needs rsvg-convert (librsvg)."""
import pathlib
import re
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
svg = (root / 'icon.svg').read_text()
tile, crystal = svg.split('<g stroke-width', 1)

rgb = lambda h: [int(h[i:i + 2], 16) for i in (1, 3, 5)]
luma = lambda h: sum(a * b for a, b in zip(rgb(h), (0.2126, 0.7152, 0.0722)))
gray = lambda v: '#' + f'{round(v):02x}' * 3
tones = [luma(h) for h in re.findall(r'fill="(#\w+)"', crystal)]
spread = lambda h, low, high: gray(low + (luma(h) - min(tones)) / (max(tones) - min(tones)) * (high - low))

# The tile's edge and shadow, its face, and what each colour of the crystal becomes.
variants = {
    'blue': ('#164364', '#22577e', lambda h: h),
    'light': ('#bfd3e3', '#dce8f1', lambda h: '#a9c5db' if h == '#d1dee9' else h),  # else lost in the tile
    'dark': ('#15181d', '#2a2f38', lambda h: h),
    'mono': ('#2c2c2e', '#48484a', lambda h: spread(h, 118, 255)),
}
for name, (edge, face, colour) in variants.items():
    out = tile.replace('#164364', edge).replace('#22577e', face) + '<g stroke-width' + re.sub(
        r'#[0-9a-f]{6}', lambda m: colour(m[0]), crystal)
    subprocess.run(['rsvg-convert', '-w', '512', '-o', root / f'app/web/icons/{name}.png'],
                   input=out.encode(), check=True)
