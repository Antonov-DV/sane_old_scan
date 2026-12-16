# SaneOldScan

[English](README.md) | [Русский](README.ru.md)

A simple macOS scanning app (think "Windows Scan") for scanners that macOS
does not support natively. It works on top of the open-source SANE stack
(Homebrew `sane-backends`): anything visible in `scanimage -L` can be scanned
from here.

Features: preview with mouse-selected scan area, resolution and color mode
taken from the device capabilities, progress with cancel, PNG/JPEG output,
multi-page PDF, auto white balance. Russian localization included (follows
the system language).

## Features

- Detects SANE scanners over USB; if several are connected, pick one in the UI
- Preview (fast low-resolution scan) with **mouse-selected scan area** —
  Scan captures only the selected region (click the preview or press
  "Reset area" to scan the full page again)
- Resolution and color mode (color / grayscale / black & white) are read
  from the device capabilities (word lists and ranges)
- "Corrections" group: auto white balance (all scanners) and an aged white
  strip profile (Canon LiDE 100, see below)
- Progress bar with percentage and a Cancel button (proper `sane_cancel`)
- Save to PNG / JPEG with DPI metadata, named `Scan_YYYYMMDD-HHMMSS`;
  PDF pages use the physical size of the scanned area
- Settings persist between launches; files go to `~/Pictures/Scans` by default

## Requirements

- macOS 14+, Apple Silicon
- Homebrew SANE: `brew install sane-backends` — USB scanners with the
  genesys, epson2/epsonds, pixma, avision, hpaio and other backends are
  supported; what `scanimage -L` sees, SaneOldScan can scan
- The scanner must be used by only one SANE client at a time

## Build and install

```bash
./scripts/make_app.sh --install   # builds build/SaneOldScan.app and installs it to /Applications
```

Run: `open /Applications/SaneOldScan.app`, or launch from Launchpad/Spotlight.

### Install with the .pkg installer

Build an installer package (GUI wizard):

```bash
./scripts/make_pkg.sh   # produces build/SaneOldScan-1.0-arm64.pkg
```

Double-click the `.pkg` — the standard macOS installer (with the MIT license
step) copies SaneOldScan into `/Applications`.

Note: the package is ad-hoc signed. If it was downloaded from the internet,
Gatekeeper may refuse to open it — right-click the `.pkg` → **Open**, or
clear the quarantine flag:
`xattr -d com.apple.quarantine SaneOldScan-1.0-arm64.pkg`

## Usage

1. Connect a scanner over USB and open the app — the "Scanner" panel shows
   "<model> — ready to scan". With several scanners connected, pick one from
   the list.
2. "Preview" gives a fast draft scan; drag with the mouse to select an area
   if you need a fragment; "Scan" performs the full scan.
3. For PDF: scan pages one by one, then "Save PDF".

## Backend patch for Canon LiDE 100 (optional; applied on this machine)

The stock genesys backend has a bug
([sane-backends#888](https://gitlab.com/sane-project/backends/-/issues/888)):
`sanei_genesys_send_gamma_table()` writes 0 into the last gamma-table entry,
so any channel that reaches full scale (255) comes out as 0. On the LiDE 100
the internal white calibration strip also yellows unevenly with age — the
blue channel ends up boosted, producing yellow stripes, "confetti" noise and
a blue-violet background shift in color scans.

The installed backend is built with the patches from
[lide100-sane-fixes](https://github.com/mehdashti/lide100-sane-fixes)
(local copy: `~/Projects/lide100-sane-fixes`):

- `0001` — gamma table: last entry = 0xff (fixes yellow stripes and noise);
- `0002` — LED/gamma settings matching the Canon Windows driver;
- `0003` — per-pixel correction based on an aged strip profile;
- `0004` — debug images as PNM (used to generate the profile).

Files:

- active backend: `/opt/homebrew/lib/sane/libsane-genesys.1.so` (build of 2026-12-15, patches 0001–0004)
- original bottle version: `/opt/homebrew/lib/sane/libsane-genesys.1.so.orig`
- patched builds: `~/Projects/lide100-sane-fixes/build/`
- strip profile: `~/.sane/canon-lide-100-strip-profile.txt` (regenerate when
  colors drift: put a clean white sheet on the glass and run
  `LIDE100_SANE_PREFIX=/opt/homebrew python3 ~/Projects/lide100-sane-fixes/scripts/lide100-strip-profile.py`)

**A `brew upgrade sane-backends` overwrites the patch** — restore it:

```bash
chmod u+w /opt/homebrew/lib/sane/libsane-genesys.1.so
cp ~/Projects/lide100-sane-fixes/build/libsane-genesys.1.so /opt/homebrew/lib/sane/libsane-genesys.1.so
chmod 444 /opt/homebrew/lib/sane/libsane-genesys.1.so
```

(Requires the new backend to be ABI-compatible; when upgrading to a new
minor version of sane-backends, rebuilding with the patches from
`~/Projects/lide100-sane-fixes` is the safer route.)

## Auto white balance

Scanners calibrate against an internal white strip; on aged units the strip
yellows and scans get a color cast (on the LiDE 100 it is blue-violet,
about 10/255). The app applies auto white balance by default (the median of
bright pixels is aligned to the brightest channel, making paper
neutral-white). For photos and color documents where natural colors matter
more than paper whiteness, turn off the "Auto white balance" toggle.

## Known limitations

- When a scanner is connected for the first time, macOS may show a USB
  accessory permission prompt — allow it.
- Do not use the scanner from two applications at once
  (scanimage/xsane/SaneOldScan): the device will report "busy".
- Interpolated resolutions above a model's optical maximum are slow and add
  no quality — 150–300 dpi is fine for documents.
- Scan cancellation takes effect between data chunks: during warm-up/
  calibration it applies as soon as data transfer starts.

## Project layout

```
Sources/CSane/            — C shim over sane.h (links /opt/homebrew/lib/libsane.1)
Sources/SaneOldScan/Sane/    — SaneSession (init/discovery/open), SaneDevice (options,
                            scan with progress/cancel, geometry, CGImage assembly)
Sources/SaneOldScan/Image/   — AutoWhiteBalance, ImageEncoder (PNG/JPEG), PdfBuilder
Sources/SaneOldScan/         — ScanViewModel (state, settings, device selection),
                            Views/ContentView (UI + SelectablePreview)
scripts/make_app.sh       — .app bundle build (release, ad-hoc codesign, --install)
```

## License

[MIT](LICENSE)
