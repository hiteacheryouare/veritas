# Design tokens

The rules these tokens serve are in `system.md`, the design system's entry point. `tokens.css` is the source of truth for values. Names are platform-neutral so they map one to one onto Swift (`Color.moneyAvailable`, `Font.figures`, `Spacing.s4`, `Motion.fast`). Drop the `--color-` style prefix and camelCase the rest.

Direction: Quiet native's layout and grouped lists, with drain bars, semantic color for every money state, and SF Pro Rounded figures. Colors come from Ryan's brand (`brand/colors.txt`, D80); the logo and its rules are in `design/brand/README.md`.

## Type

| Token | Value | Use |
|---|---|---|
| `font-text` | SF Pro Text (`-apple-system`) | All words |
| `font-figures` | SF Pro Rounded (`ui-rounded`), tabular | Every amount, date number and percentage |
| `font-mono` | SF Mono (`ui-monospace`) | Not used in the UI yet; reserved for exports and debug views |
| `font-paper` | New York (`ui-serif`) | Statement PDFs only |
| `text-caption` | 11 | Column heads, notes, sidebar group names |
| `text-body` | 13 | Default (macOS body size) |
| `text-heading` | 15 | Toolbar titles, group heads in charts |
| `text-title` | 20 | Dialog titles, section titles |
| `text-headline` | 28 | Onboarding questions, empty-state titles in full-window layouts |
| `text-display` | 40 | To Budget and other single hero figures |
| `text-showcase` | 64 | Wrapped share cards |
| `text-hero` | 96 | Wrapped's full-window figure |
| `weight-*` | 400, 500, 600, 700 | Figures in rows use 500; available and totals 600; heroes 700 |

## Color

Every color has a light and a dark value. There is no pure black or white anywhere, except `color-shadow`, `color-surface-scrim`, the text on the all-assigned card and light mode's snow.

| Token | Light | Dark | Use |
|---|---|---|---|
| `color-accent-ink` | #23169c | #98acff | The accent as text, a symbol, a link or a ring. The app's root tint. Never money |
| `color-accent-fill` | #23169c | #3b2fc0 | The accent as a solid shape: primary buttons, checkboxes, switches, the selected segment, the To Budget card. Its text is `color-accent-on-fill` (#f5f5f7) |
| `color-accent-soft` | rgba(35, 22, 156, 0.1) | rgba(152, 172, 255, 0.14) | The register's selected and editing rows, envelope rows, choice tiles, the ⌘K palette's selected result, question bubbles. Lists and tables in dialogs use `color-surface-selected` |
| `color-<tone>-<slot>` | | | The nine slots of each tone. See Tones below |
| `color-to-budget-over` | #8e0b20 | #8e0b20 | The To Budget card when it is below zero. Text is `color-accent-on-fill` |
| `color-to-budget-done` | #007ea7 | #007ea7 | The To Budget card when the core says all assigned (To Budget is $0 and something was budgeted or held, not an empty month): Ryan's secondary as a fill, with a check and "All assigned" |
| `color-text-on-to-budget-done` | #ffffff | #ffffff | Its text. #f5f5f7 on #007ea7 is 4.2:1, under 4.5 for small text, so this is the one white in the system. Every text on the card, the stats and the legend included, draws in it at full strength: at 85% it is 3.79:1 and at 90% 4.05:1. The hover wash darkens the fill (the scrim at 20%) so the text only gains contrast. `ContrastTests` checks every strength the card draws |
| `color-shadow` | rgba(0, 0, 0, 0.18) | rgba(0, 0, 0, 0.4) | Drop shadows under paper, coach marks and takeover dialogs |
| `color-brand-secondary` | #00688b | #59bbe6 | Ryan's secondary as text: links and secondary emphasis |
| `color-brand-secondary-fill` | #007ea7 | #007ea7 | Ryan's secondary as a fill |
| `color-brand` | #23169c | #23169c | Ryan's primary in both appearances: Wrapped's cards. Its text is `color-text-on-brand` (#f5f5f7) |
| `color-money-available` | #036f46 | #56e39f | Good. Available amounts above the low threshold, on-track goals |
| `color-money-low` | #7c5b02 | #f5b700 | Warning. Envelope at or under 20% left, goals behind schedule |
| `color-money-overspent` | #c30225 | #ff908a | Bad. Overspent envelopes, losses, shortfalls |
| `color-money-income` | #00688b | #59bbe6 | Secondary. Income, To Budget, money received |
| `color-money-neutral` | #5f5f68 | #afafb7 | Zero amounts. 4.5:1 or better on every surface, selected and hovered rows included |
| `color-money-*-fill` | | | Bar, ring, dot and chart fills: Ryan's colors exactly, in both appearances. Available #56e39f, low #f5b700, overspent #db162f, income #007ea7 |
| `color-chart-expense` | #6e6e78 | #a5a5ae | Spending in charts. Spending is not a warning, so it is graphite |
| `color-chart-savings` | #56e39f | #56e39f | Savings in Net Profit and the Sankey (good) |
| `color-chart-debt-paydown` | #8b5e34 | #c99a6b | Debt paydown in Net Profit and the Sankey |
| `color-chart-series-1..6` | | | Chart series: custom reports, dashboard cards, Sankey groups, net worth lines, Wrapped's mini charts. See Chart palette |
| `color-brand-deep` | #1b107e | #120a4e | The splash's gradient runs from `color-brand` down to this |
| `color-text-on-brand-secondary` | #cfcbf2 | #cfcbf2 | The splash's sentence, under `color-text-on-brand` |
| `color-chart-baseline` | #3a3a42 | #e2e2e8 | The baseline line of a what-if chart. The compared what-ifs take chart series 1, 2 and 3 |
| `color-seasonal-snow` | #ffffff | #eef1ff | Snowflakes, the coin's cap and the header's drift in December, and the app icon's snow cap. Decoration only: never text, never money |
| `color-seasonal-snow-edge` | rgba(46, 54, 86, 0.3) | transparent | The faint edge that keeps white snow visible on a light surface |
| `color-seasonal-leaf-rust` / `-ochre` / `-umber` / `-olive` | #b4532a / #c8901e / #8a5a2b / #8c8a32 | same | Thanksgiving week's leaves, so autumn never borrows overspent red or low yellow |
| `color-confetti-sky` | #59bbe6 | same | All assigned's sky-blue confetti, the brand secondary's light form, so it shows on the card's info fill |
| `color-seasonal-spark` | #d4931c | #f5c04a | The New Year's and the budget birthday's gold sparks, beside the accent and brand secondary |
| `color-surface-*` | | | window, sidebar (system glass; the token paints mockups only), grouped, raised (dialogs, popovers), field, paper, scrim (black at 50%, 65% in dark, behind every takeover dialog), scrim-opaque (65%, 80% in dark: the scrim under Reduce Transparency, which also drops the blur) |
| `color-text-*` | | | primary, secondary, tertiary, paper. Secondary is #5d5d66 / #b0b0b9 and tertiary #5f5f68 / #afafb7: every text token reaches 4.5:1 on every surface, including rows tinted by selection or hover |
| `color-surface-selected` | rgba(20, 22, 30, 0.08) | rgba(240, 240, 250, 0.12) | The current row of the sidebar and of every list and table in a dialog (components.md, Selectable lists). Neutral, so it works with any accent. Its text is `color-text-primary`; over `surface-grouped`, `color-text-secondary` also reads |

### Tones

Every tone fills the same nine slots (`system.md` §2): `fill`, `on-fill`, `ink`, `ink-strong`, `wash`, `wash-strong`, `edge`, `ring`, `mark`. The accent adds `soft`. Brand colors anchor them; the shades come from `tools/brand/palette.py` and the derivation in `system.md` §8.

| Tone | Fill | On fill | Ink, light / dark | Ink strong, light / dark | Wash, light / dark |
|---|---|---|---|---|---|
| accent (Amethyst) | #23169c / #3b2fc0 | #f5f5f7 | #23169c / #98acff | #23169c / #d2dcff | #dad8eb / #323545 |
| info | #007ea7 | #ffffff | #00688b / #59bbe6 | #004a65 / #ade4ff | #d6e5ed / #273741 |
| success | #56e39f | #16161c | #036f46 / #56e39f | #004f30 / #6bf5b0 | #e0f1ec / #273e36 |
| warning | #f5b700 | #16161c | #7c5b02 / #f5b700 | #5a4100 / #ffd88b | #f3ecd8 / #40361d |
| danger | #db162f | #f5f5f7 | #c30225 / #ff908a | #900018 / #ffd2ce | #f0d8de / #423033 |
| neutral | #6e6e78 | #f5f5f7 | #5d5d66 / #b0b0b9 | #44444d / #dbdbe5 | #e3e3e7 / #35353a |

- Washes are opaque: the fill mixed 12% into the light window, the ink mixed 16% into the dark window. `wash-strong` is 18% and 22%. Edges are 40%. Every text token and the tone's own ink reach 4.5:1 on its wash.
- On-fill: success and warning are too light for white, so their fills carry near-black #16161c (11:1 and 10:1). Info carries #ffffff (4.6:1), the one white besides the All assigned card.
- Money tokens alias the tone inks and fills (`money-available` = `success-ink`, `money-low` = `warning-ink`, `money-overspent` = `danger-ink`, `money-income` = `info-ink`, `money-neutral` = `neutral-ink`). Amounts use money names; UI uses tone names.

### Accent

The accent is the person's choice; the default is Amethyst, Ryan's primary #23169c (D80). As text, a ring or a link in dark mode it is #98acff: the same OKLCH hue, lightened until it reads at 4.5:1 on every dark surface, including rows tinted with `color-accent-soft`. As a fill in dark mode it is #3b2fc0 with #f5f5f7 text. It marks what can be acted on: selection, focus, primary buttons, links. Money keeps its own colors, so the accent never sits on an amount.

**The tint rule.** The app's root tint is `color-accent-ink`. System links, tinted symbols, text buttons, progress bars and sliders read the tint, so they draw as ink and read on dark. Controls that put a white glyph on the tint (the prominent button, checkboxes, switches, the selected segment) take `color-accent-fill` locally. The AccentColor asset is a neutral gray, for what macOS draws before the chosen accent applies. The old tint was the fill, which drew #3b2fc0 text on #1e1e22 at about 1.9:1.

**Fill under glass.** `color-accent-fill-glass` and `color-danger-fill-glass` tint the primary and destructive prominent glass buttons. `.glassProminent` lifts its tint by about 20/255 on every channel, so these are the fill darkened along its hue only as far as the lifted glass needs to keep `on-fill` at 4.5:1 (system.md §7). Amethyst's fill already reads, so its glass fill is the fill: #23169c / #3b2fc0. Danger's is #c40125 in both modes. Every accent preset and custom accent derives its own.

### Accent choices

Settings › Appearance offers sixteen named presets and Custom. The table of names and values, why each was picked, and the derivation for a custom color are in `system.md` §8. It is an app preference (`accent`, and `accentCustom` for a picked color), never part of a budget file. A choice recolors every accent slot, so the To Budget card, primary buttons, selected rows, focus rings and the tint follow it. `AccentChoiceTests` holds every preset, and 10,000 random custom colors run through the derivation, to the contrast matrix below.

What can't follow: the system's menus and the system focus ring where a control isn't ours. Alerts now follow, because Veritas draws its own (takeover confirm).

### Brand colors as text

Ryan's colors are used exactly for fills, bars, dots and chart marks. Where one is text or a small icon, it uses a shade of the same OKLCH hue, darker in light mode and lighter in dark mode (Ryan's choice, D80). A brand color that already reads keeps its own value. `tools/brand/palette.py` derives the shades, and the greys, to 4.65:1, a little over the 4.5:1 they must reach.

| Brand | Fill | Text, light | Text, dark |
|---|---|---|---|
| Primary #23169c | accent-fill, brand | #23169c | #98acff |
| Secondary #007ea7 | brand-secondary-fill, money-income-fill | #00688b | #59bbe6 |
| Bad #db162f | money-overspent-fill | #c30225 | #ff908a |
| Good #56e39f | money-available-fill, chart-savings | #036f46 | #56e39f |
| Warning #f5b700 | money-low-fill | #7c5b02 | #f5b700 |

### What the contrast test checks

`ContrastTests` in VeritasDesignTests fails if any of these drops below its threshold.

- **Splash, 4.5:1:** text-on-brand and text-on-brand-secondary on brand and on brand-deep, and text-on-brand on a splash button's fill and its pressed fill over each.
- **4.5:1, in both appearances:** accent-on-fill on `color-to-budget-over` and `color-text-on-to-budget-done` on `color-to-budget-done`; every text token (primary, secondary, tertiary, accent, brand-secondary) and every money text token (available, low, overspent, income, neutral) on the window, grouped, raised and field surfaces. The same holds on each of those surfaces tinted by selection (`color-accent-soft`) or hover, on the sidebar and its selected row, and on RuleApplySheet's reconciled-warning row (money-low at 8%). Also every tone's on-fill on its fill, every text token and the tone's ink on its wash and wash-strong, text-on-brand on brand, and the statement's notice on paper.
- **3:1, in both appearances:** the focus ring on the four surfaces (the accent fill too, in light mode), and every brand fill's chart edge and chart mark on the window, grouped and raised surfaces, where charts sit (dashboard cards draw on raised).
- **7:1:** primary text on the selected sidebar row, and every tone's ink-strong on every surface.

The fills themselves are not 3:1 everywhere. In light mode the mint is 1.6:1 and the yellow 1.8:1; in dark mode the red is about 3:1 and the secondary 2.9:1 on raised. So:

- **Chart marks that take a stroke** keep the fill and draw a 1 pt edge in the fill's text shade (`ColorToken.chartEdge`): Sankey nodes, the calendar card's bars, the money in and out bars, and legend dots.
- **Chart marks that can't** (lines, and Swift Charts series) use `ColorToken.chartMark`: the fill where it reaches 3:1, else the edge shade.
- **Drain bars and goal rings are exempt.** The amount beside them, with its icon and word, carries the state, so the bar is decoration and keeps the plain fill.

### Chart palette

One token API colors every chart: `ChartPalette` in VeritasDesign (`Color.chartSeries(_:)` for a fill, `Color.chartSeriesMark(_:)` for a line or a Swift Charts series, `ChartPalette.series(_:)` for the token). Nothing else picks a chart color. A series passes its zero-based index and keeps that slot whatever else is on the chart.

| Slot | Name | Light | Dark |
|---|---|---|---|
| 1 | Raspberry | #b83f6a | #c24973 |
| 2 | Sky | #15bdfc | #12ace6 |
| 3 | Copper | #ab5803 | #b75f0b |
| 4 | Aqua | #1cc6c2 | #02b5b2 |
| 5 | Cobalt | #3a6cce | #4376d8 |
| 6 | Lime | #9dbd37 | #8ead20 |

- **Past the sixth series** the color is `ChartPalette.other`, graphite, the same as spending. The legend and the labels name those series, so the color is never the only cue.
- **Order is part of the palette.** Lightness alternates dark, light, dark down the list, which keeps neighbors apart for colorblind readers. Reordering breaks the validation.
- **Not money:** the slots avoid the hues of bad, warning and good, and avoid violet. Money states keep their own colors, and only a money state uses them.
- **Checks:** the dataviz validator passes both modes. Worst neighbor distance (OKLab x 100): normal vision 26.0 in light and 20.1 in dark, colorblind 23.2 in light and 17.1 in dark (targets 15 and 8). `ChartPaletteTests` holds those floors.
- **Contrast relief:** in light mode sky, aqua and lime are about 2.1:1 on a white surface, and in dark mode raspberry and copper sit just under 3:1. So every chart has a legend, direct labels or a table view, and a mark never relies on its color alone.
- **Monte Carlo:** money in takes the slots in order. Money out takes the slots from the last to the first, then graphite, so the two sides of the zero line share a color only when the two sides take more than six places between them, counting places kept for flows that aren't shown.
- **Sankey:** the spending groups take the series in order and skip sky and copper, because income is the secondary blue and debt paydown is brown. A category takes its group's color.
- **Calendar and money in and out** are not categorical. They use money in (`color-money-income-fill`) and money out (`color-chart-expense`), a light tint for a day with transactions and a solid fill for its share of the month. The Calendar report card is the exception: its days keep green for money in (`color-money-available-fill`) and red for money out (`color-money-overspent-fill`), with a Money in and Money out legend beside them (Ryan, 2026-12-29). Leave them green and red.


### Balance graphs

The account page's balance graph is split at zero and changes color exactly where the balance crosses it.
- **Above zero:** green, for every account. An overpaid card is an asset that day (ST-2).
- **Below zero, asset accounts** (on or off budget): red. An overdrawn or negative asset is worth a look.
- **Below zero, liabilities:** neutral ink, for accounts the core places as liabilities (ST-9.1, the sidebar's Credit and Loans). A card or a loan sits below zero by nature, and red would make a loan being paid down look like trouble.

The line takes each fill's chart mark (`money-available`, `money-overspent` at 3:1) or `text-primary`. The area between the line and zero keeps the fills, faint.

### Tags

Tags in notes keep Actual's look, because the color is the person's data: the tag's stored `color` from Actual's `tags` table as the background and #fbfbfd text, caption size, radius 9. This is the one capsule label the system allows (`system.md` §12). In dark mode the background is mixed 12% toward white so dark tag colors stay distinct from the dark surface.

### Money states

Color is never the only signal. Every money state has an icon and a word next to the amount:

| State | Icon | Word | Example |
|---|---|---|---|
| Available | check in a circle | left | 93.38 left |
| Low (20% or less left) | arrow into a circle | low | 8.80 low |
| Overspent | triangle | over | −34.75 over |
| Income | tray | To Budget, Income | $312.40 To Budget |

The icon is 12 px at 80% opacity and the word is caption size, so a column of available amounts stays quiet. A zero amount is neutral grey with no icon or word. Negatives always use a real minus sign (U+2212). Statements follow accounting layout: liabilities are positive numbers under their own heading.

## Drain bars

A bar shows what is left: `available / (carried in + budgeted)`, clamped to 0–100%. A full bar is a full envelope. It is good (#56e39f) while more than 20% is left, warning (#f5b700) at 20% or under, empty at zero. An overspent envelope shows a bad (#db162f) hatched bar at full width with no fill. The hatch is the non-color signal.

## Spacing and size

| Token | Value |
|---|---|
| `space-0` | 2, a line that belongs to the line above |
| `space-1..8` | 4, 8, 12, 16, 24, 32, 48, 64 |
| `size-row` / `size-row-dense` | 40 / 24 |
| `size-control-small` / `size-control` / `size-control-large` / `size-control-xl` | 24 / 28 / 36 / 44. The system glass button is a step shorter: 20 / 24 / 28 / 36 at `.small`, `.regular`, `.large` and `.extraLarge` (ButtonGlassTests) |
| `size-dialog-confirm` / `-small` / `-medium` / `-large` | 400 / 440 / 560 / 800 wide; large is 540 tall |
| `size-palette` | 640, the command palette |
| `size-popover` | 320, the widest a popover gets |
| `size-conversation` | 680, the reading column: Magic Money |
| `size-pinned-header` | 32, the budget's column header, at rest and stuck |
| `size-calendar-row` | 104 minimum, a week in the bill calendar |
| `size-icon-tile-large` / `size-icon-tile` / `size-icon-tile-small` | 40 / 24 / 20, `IconTile` |
| `size-onboarding-pane` | 520, onboarding's question pane |
| `size-budget-envelope-column` / `size-budget-month-column` | 220 / 252 minimum, multi-month budget: four-digit figures on their 30/30/40 shares with two `space-4` gaps |
| `size-sidebar` | 252 |
| `size-bar` | 6 |
| `size-ring` / `size-ring-large` | 52 / 96 |

Round 4 needs these. None is in `tokens.css` yet, because `TokenParityTests` fails on a token Swift doesn't have. The builder who first needs one adds it to `tokens.css` and Swift in the same commit, then moves its row up.

| Token | Value | For |
|---|---|---|
| `size-search` / `size-search-min` | 260 / 220 | `SearchField` |
| `size-form-label` / `size-form-control` | 144 / 320 | `LabeledRow` in a medium dialog |
| `size-form-label-small` / `size-form-control-small` | 104 / 240 | `LabeledRow` in a small dialog |
| `size-gallery-tile` | 242 | Add Card gallery |
| `size-card-editor-controls` | 344 | Card editor's leading pane |
| `size-card-strip` | 52 | The strip on a card face |
| `size-card-mini` | 22 × 14, corner 2 | A card in the sidebar |
| `size-card-header` / `size-card-header-narrow` / `size-card-small` | 256 / 200 / 112 | The art in a card's register, the same under 900 of content, and in a bank account's register |


## Radii

| Token | Value |
|---|---|
| `radius-window` | 24, mockups only; the app uses the system's |
| `radius-panel` | 18, mockups only; the sidebar is system glass |
| `radius-dialog` | 20, takeover dialogs and the palette shell |
| `radius-section` | 12, cards, grouped lists, notices |
| `radius-control` | 8, custom controls and glass groups |
| `radius-field` | 6, fields and row icon buttons |
| `radius-bar` | 3, drain bars and tracks |
| Card face | Width × 0.0371, the corner of a real card. Drawn by `CardFace` and used nowhere else |

Glass buttons keep the system's border shape. Nested shapes are concentric: inner radius = outer radius minus the padding between them.

## Blur

| Token | Value |
|---|---|
| `blur-scrim` | 8, the window behind every takeover dialog. None under Reduce Transparency |

## Motion

`VeritasDesign/Motion.swift` mirrors these. Screens name a motion (`.motion(.settle, value:)`, `.motionTransition(.page)`, `Motion.perform(.morph) { }`) and never write a duration, curve or spring; `MotionEnforcementTests` fails the build if they do. The full system is in `motion.md`.

| Token | Value | Reduce Motion | Use |
|---|---|---|---|
| `duration-overlay` | 300 ms | 150 ms fade | A takeover dialog's backdrop darkening and blurring and its card arriving, eased with `easing-overlay` |
| `duration-instant` | 90 ms | 0 | Hover, press, focus |
| `duration-fast` | 150 ms | 0 | Selection, drain bars, a figure cross-fading after a commit, spinners |
| `duration-sheet` | 220 ms | 150 ms fade | Banners and bars arriving, question bubbles, the first screen's words and tiles |
| `duration-page` | 200 ms | 150 ms fade | A page arriving, after `delay-page` |
| `duration-page-exit` | 100 ms | 90 ms | A page leaving |
| `delay-page` | 60 ms | 0 | The arriving page waits for the old one to mostly fade |
| `duration-story` | 480 ms | 150 ms fade | Wrapped turns |
| `duration-stage` | 700 ms | none | The total budget for a staged entrance |
| `duration-launch` | 1200 ms | 150 ms fade | The launch logo on every launch. One even clock: the lockup fades up as it grows the last 4% (0–40%), eased with `easing-standard`, then holds |
| `duration-launch-draw-on` | 1800 ms | 150 ms fade | The launch logo the first time Veritas opens on a Mac. One even clock: the outer ring draws (0–34%), the inner ring (12–42%), the $'s outline (26–56%), the $ fills (48–64%), then the wordmark wipes in letter by letter from the V (50–100%), each eased with `easing-standard` |
| `duration-highlight` | 1400 ms | 1400 ms | How long a control opened from Settings search stays highlighted |
| `duration-confetti` | 1500 ms | no particles | The All assigned paper confetti (and onboarding's), from burst to the last piece gone. With Reduce Motion on nothing is drawn |
| `duration-goal-reached` | 1000 ms | nothing | A goal's closing run: the bright point, the swell, the ripple and the drawn check |
| `duration-fireworks` | 2400 ms | nothing | The New Year layer's one burst behind the lockup |
| `duration-leaves` | 9000 ms | resting | Thanksgiving week's leaves, from letting go to resting on the header's edge |
| `period-snowfall-far` / `-mid` / `-near` | 20000 / 13000 / 8700 ms | settled scene | One snowflake's fall through 100 pt at each depth, ±20% per flake |
| `duration-snow-settle` | 45000 ms | settled | The settling snow's time constant: the coin's cap and the header's drift reach 1 − e^(−t / this) |
| `delay-loading-line` | 1200 ms | same | When a loading line appears under the spinner |
| `period-loading-line` | 3500 ms | swaps at once | How long each loading line stays |
| `duration-seal` | 400 ms | nothing | The seal coming down on a saved statement, after 150 ms |
| `period-wait-rosette` | 6000 ms | nothing | One trip round the rosette while a wait's size isn't known |
| `spring-settle` | 320 ms, bounce 0 | 0 | Layout moves: reorder, drop, collapse, the coach mark |
| `spring-morph` | 400 ms, bounce 0 | 150 ms fade | A card growing into its page |
| `spring-push` | 320 ms, bounce 0 | 150 ms fade | A row's page pushing in |
| `spring-turn` | 480 ms, bounce 0 | 150 ms fade | Wrapped cards and spreads |
| `easing-standard` | cubic-bezier(0.2, 0.7, 0.2, 1) | | Everything that appears or changes |
| `easing-exit` | cubic-bezier(0.4, 0, 1, 1) | | Things that leave |
| `easing-overlay` | cubic-bezier(0.22, 1, 0.36, 1) | | Takeover dialogs: backdrop and card |

Springs never bounce: an overshooting bar would show an amount that isn't real. With Reduce Motion on, anything that moves, scales or resizes becomes a short fade, small changes happen at once, and nothing loops. In debug builds, the launch argument `-MotionTimeScale 5` slows every motion five times.
