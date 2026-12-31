# Veritas brand

Ryan's brand: the colors in `brand/colors.txt`, the logo he made in Canva (`brand/Veritas.png`) and the coin from Bootstrap Icons (`brand/coin.svg`, MIT). Everything here is generated from those three files by the scripts in `tools/brand/`.

![Every lockup and variant](preview.png)

## The logo

- **Wordmark.** "Veritas" in ITC Benguiat, traced from Ryan's PNG into outlines. No font file is used or shipped; the outlines are the only copy. [trace-comparison.png](trace-comparison.png) sets the trace over the PNG.
- **Coin.** A ring, an inner ring and a dollar sign, after Bootstrap Icons' coin. The $ is redrawn as a point-symmetric S, and the ring weights sit between the wordmark's hairlines and stems.
- **Small coin.** For 32 px and below: no inner ring and a heavier $, so it holds together at 16 px.
- **Horizontal lockup.** The coin is 1.08× the cap height, centred on the capitals, with a gap of 0.2× the cap height. Round forms look smaller than flat ones, and the V's slant opens the gap at mid-height, so both are tighter than in the PNG.
- **Stacked lockup.** The coin is 2× the cap height, centred over the wordmark, 0.42× the cap height above it.

## Lattice & Company

- **Horizontal.** The rosette, then the full name on one line. Use it everywhere it fits. The words, and the gap between the rosette and the name, are spaced as on Ryan's own one-line logo, which isn't in this repo: the gap is 14.8% of the rosette's width. The rosette is 2.3× the cap height, as ArenaSwap's footer sets it. It is centred on the capitals.
- **Stacked.** The rosette, then the name on two lines. Only for a space under about 190 px wide, where the horizontal one's thin strokes start to break up.
- Both are one color, near black on light and near white on dark, with a lighter ampersand. Keep clear space of the cap height on every side, and never set the name in a font.

## Colors

| Name | Hex | Use |
|---|---|---|
| Primary | #23169C | The logo, the accent, Wrapped's cards |
| Secondary | #007EA7 | Links, income, secondary emphasis |
| Bad | #DB162F | Overspent, losses |
| Good | #56E39F | Available, savings |
| Warning | #F5B700 | Low |

These exact values are for fills, bars, dots and chart marks. Text and small icons use same-hue shades that reach WCAG AA; `design/tokens.md` lists them.

## Pairings

| File suffix | Ink | Ground |
|---|---|---|
| `primary-on-light` | Primary | White or any light surface |
| `white-on-primary` | White | Primary |
| `white-on-dark` | White | #141418 or any near-black |
| `black` | Black | Light surfaces, one-color print |
| `white` | White | Photos and dark surfaces, one-color print |
| no suffix | `currentColor` | Inherits the text color: web pages, icons in other apps |

In the app, the logo takes `color-accent`: primary in light mode and #98ACFF in dark mode.

## Clear space and minimum size

- Keep clear space of half the cap height on every side of a lockup or the wordmark, and a quarter of the diameter around the coin. The `white-on-*` files include it in their background.
- Smallest sizes: the horizontal lockup at 11 px cap height (about 90 px wide), the wordmark at 10 px cap height, the full coin at 33 px. Below 33 px use the small coin; at 16 px use `favicon` or `small/coin-16-*`.

## Don't

- Don't set "Veritas" in a font. Use the outlines.
- Don't recolor the logo outside the pairings above, add gradients, outlines or shadows, or put it on a busy photo without the `white-on-dark` ground.
- Don't stretch, rotate or skew it, or change the spacing of a lockup.
- Don't use the full coin below 33 px or the small coin above 64 px.
- Don't put the logo on a financial statement's pages, on screen or in print. They belong to the budget's owner. An exported report's cover and back page are the exception (D81).

## Files

| Path | What |
|---|---|
| `svg/{wordmark,coin,coin-small,lockup-horizontal,lockup-stacked}.svg` | Masters in `currentColor` |
| `svg/*-{primary-on-light,white-on-primary,white-on-dark,black,white}.svg` | Color variants of each master |
| `small/coin-{16,32}-{primary,black,white}.{svg,png}` | The small coin, at 1× and 2× |
| `favicon/favicon.svg`, `favicon.ico`, `favicon-*.png` | A primary disc with a white $, for tabs, bookmarks and touch icons |
| `social/og.png` | The white horizontal lockup on primary at 1200 × 630, the website's link preview (`og:image`). `build-brand.swift social` rebuilds only this |
| `menubar/MenuBarTemplate.{svg,png}` | A black template image for the menu bar, 18 pt at 1×, 2× and 3×. macOS tints it; set `isTemplate` |
| `app-icon/AppIcon.icon` | The Icon Composer app icon: rings and $ as two glass layers on primary, with a dark appearance. The system draws the clear and tinted ones. The app uses a copy at `apps/macos/Veritas/AppIcon.icon` |
| `app-icon/png/icon_*.png` | The icon rendered by `ictool` at every size an `.appiconset` takes, for the web and for older macOS versions |
| `app-icon/png/appearance-*.png` | The icon in each appearance |
| `app-icon/variants/*.icon` | The App icon setting's fun icons and coins, one Icon Composer bundle each, with their dark forms as `image-name-specializations`. The Match accent bundles are generated into a temporary folder: they are Standard's recipe with a preset's colors |
| `app-icon/variants-preview.png` | Every App icon variant, light and dark, at 1024, 32 and 16 px, and the Pixel directions |
| `lattice/lattice-and-company-horizontal-{black,white}.svg` | Lattice & Company's logo with the name on one line, Ryan's own mark, for the About window and the website: black for light surfaces, white for dark. `trace-wordmark.swift --lattice` traces the lettering from `brand/latticeco-black.png` and draws the rosette from its geometry. VeritasDesign draws the same outlines as `LatticeLockup` |
| `lattice/lattice-and-company-stacked-{black,white}.svg` | The same logo with the name on two lines, for tight spaces. `LatticeStackedLockup` in VeritasDesign |
| `lattice/lattice-rosette-{black,white}.svg` | The rosette alone |
| `source/wordmark-traced.svg` | The trace, in units where the cap height is 700 and the baseline is 0 |
| `preview.png`, `trace-comparison.png` | Proof sheets |

## Regenerating

From the repository root, with nothing to install:

```sh
swift tools/brand/trace-wordmark.swift    # brand/Veritas.png → source/wordmark-traced.svg
swift tools/brand/build-brand.swift       # everything else, plus the app's AppIcon.icon and BrandArtwork.swift
swift tools/brand/build-brand.swift icons # only the App icon variants: their bundles, VeritasMacUI's AppIcons renders and AppIconArtwork.swift
swift tools/brand/trace-wordmark.swift --lattice # brand/latticeco-black.png → lattice/lattice-and-company-*.svg and LatticeArtwork.swift
python3 tools/brand/palette.py            # prints the text-safe shades for design/tokens.css
```

The tracer reads `brand/Veritas@4x.png` instead when it exists. Add `--overlay out.png` to see the fitted outline and its nodes over the upscaled source. The app icon PNGs need Xcode's Icon Composer (`ictool`).
