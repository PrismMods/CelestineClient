# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

A desktop app: the page in `app/web` runs inside a native shell (WKWebView on macOS, WebKitGTK on Linux), with a Dart backend (`cmm backend`) behind it. Windows has install scripts only.

## Users

ADOFAI players on macOS and Linux, newcomers to modding and players who already know UMM and MelonLoader, in equal measure. They open Celestine Client to get a mod loader working, find and install mods, keep them updated, or switch loaders, usually just before playing.

## Product Purpose

Celestine Client (formerly FINAL) installs a mod loader and mods for A Dance of Fire and Ice, on both the legacy Unity 2022 build (v2.x) and the Unity 6 build (v3.x+). Success is a player going from no mods to a working, up-to-date set without learning how loaders, launch options or Rosetta work.

## Positioning

- Mac and Linux that work: Apple Silicon, Rosetta, JALib mods under MelonLoader, and the Linux setup are handled, not left to the player.
- One app for everything: loader install and switch, mod browse, install, upgrade and removal, and problem reports in one window.
- Small and native: about 16 MB on macOS and 8 MB on Linux, a native shell instead of a bundled browser, plus the `cmm` CLI and a TUI.
- Picks the right versions: chooses the mod build that fits the game version and the loader.
- Planned: Celestine, the owner's own mod loader, as Celestine Client's backend loader.

## Operating Context

- The game may be running while Celestine Client is open: changes queue and apply once it closes.
- Celestine Client edits Steam's launch options and the game folder, so trust and clear reporting of what changed matter.
- The mod list comes from `mods.json` in this repo, fetched at launch; it can fail offline.
- A Report button collects logs and state (with the home folder, user name and Steam IDs hidden) and sends them, or saves them as a file.

## Capabilities and Constraints

- The page only shows what the backend reports and sends what the user asks for; every decision about files, loaders and mods is the backend's.
- Backend and catalog text is untrusted and reaches the page only as text nodes.
- Every visible string lives in `app/web/strings.js`, in English and Korean; both must stay complete.
- Window minimum 800×600. Light and dark both follow the system (`color-scheme: dark light`).
- No network fonts or remote assets: the page must render offline.
- `app/web/mock.js` (`index.html?mock=…`) renders every screen in a plain browser without a backend.

## Brand Commitments

- Name: Celestine Client, shown as "Celestine Client for ADOFAI"; its command line is `cmm` (Celestine mod manager). Plain, direct copy; no hype.
- English and Korean are both first-class.

## Evidence on Hand

- `README.md`, `README.kr.md`, `INFO.md`: features, commands, requirements.
- `mods.json`: the real mod catalog.
- No testimonials, user counts or benchmarks exist; do not invent any.

## Product Principles

1. Never leave the game broken: say what will change before it changes, and how to undo it.
2. The safe default for newcomers, the details one step away for people who know loaders.
3. Small and fast beats feature-rich: every addition has to earn its weight.
4. Say what happened in plain words, in the player's language.
