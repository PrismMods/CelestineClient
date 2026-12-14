# Prism mods refract light on Home

Approved by the owner 2026-12-12 ("Yes, build it"). Changed 2026-12-13: the spectrum line is now the default, and the
refraction a choice in Settings.

## Why

The owner asked for Celestine Client to recognize Prism mods, and for a cool effect on Home when any are present.

## Approaches

1. **Refraction** (picked first, now the second choice): a beam enters Home's crystal and leaves as one coloured ray per Prism mod. The boldest, and
   the PrismWebsite's own picture. Uses the empty space beside the crystal.
2. Crystal cluster: a small gem per mod at the crystal's foot. Compact, but the gems are hard to tell apart.
3. **Spectrum line** (the default): a thin band of the mods' colours along the window's edge. Cheapest, and easy to miss,
   so it glows a little.

## Recognizing a Prism mod

The backend decides, and adds `prism` (which mod it is, e.g. `quartz`) to an item of the `installed` query when either holds:

- its catalog entry's repo or project page is under `github.com/PrismMods/`;
- its slug, Info.json `Id` or file name is Quartz, Topaz, Sapphire, Amethyst, CamDisplay or Facet, ignoring case. This
  covers copies installed by hand, mods no catalog lists, and being offline.

The author field is not used: Topaz says "PrismMods", Sapphire "QuartzTeam" and Quartz "koren". PrismLib is a library,
not a mod, and gets no ray.

## The effect

Settings, Prism effect: Crystals (the default), Spectrum line, Light rays or Off. Each is shown only while at least one Prism mod is turned on.
It is there from the first frame: the installed list waits for the catalog, so until then it shows the last run's mods.

**Spectrum line:** a 2 px band along Home's bottom edge, above the footer, with a soft glow. Each mod has an equal part,
its colour whole in the middle and running into the next. Its name shows above its part while the pointer is there.

**Light rays:**

- A thin beam comes in from the window's left edge to the crystal. The rays fan out from its other side to the right
  edge, evenly spread, ordered by colour from red to purple.
- Colours, for both, are the website's: Quartz `#e5484d`, Topaz `#f0703c`, Sapphire `#3a6ff0`, Amethyst `#8b5cf6`. Any other mod
  gets a colour by itself: the middle of the widest gap left in the spectrum.
- A ray shows its mod's name near the right edge only while the pointer is on it.
- Light mode: a dark beam and stronger ray colours, as on the website, since white light can't be seen on white.
- It sits behind the crystal, the text and the buttons, takes no clicks, and is hidden from screen readers.

**Crystals:** (added 2026-12-13)

- The mods' own crystals, PrismMods' logos without the tile, stand beside Home's on the same ground, half on each side,
  in the spectrum's order. CamDisplay and Facet have none: their marks are a small centred row at the bottom of the
  window, as is a mod newer than the client, as a plain gem in its colour.
- A crystal's or mark's name slides up under it while the pointer is there, as the line's names do.
- With Settings, Floating, off at first, the crystals, Home's too, float and turn slowly, each at its own speed and some
  the other way, as on PrismMods' website: `crystals.js` draws them with the website's own code (WebGL). They hold still
  while the game is open, and stop on the other tabs.
- With Floating or Animation off, or where WebGL doesn't work, they are pictures. Those are in `app/web/crystals`, made from the
  logos: `logos/render.mjs --crystals` in PrismWebsite.

## Motion

All of it follows the Animation setting, and at Off nothing moves.

- The line draws in as the client opens, and the crystals fade and slide in, the nearest to Home's first. The rays only fade in with the rest of Home, and only the crystals move by themselves.
- When Play is pressed, and when Home is opened from another tab, the light comes in again: the line outward from under
  Play, the beam and then the rays, or the crystals.

## Not doing

No badges in Browse or Installed.

## Building it

One small inline SVG per ray in Home, drawn by `app.js`, with `el.animate` for motion. Tests: a backend test for recognition (by
repo, by Info.json `Id`, by file name, and a mod that isn't one), then a look on the mock page in dark and light, with
none, one and six mods, in an 800×600 window and a wide one.
