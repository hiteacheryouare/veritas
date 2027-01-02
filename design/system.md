# Veritas design system

The entry point. These rules are binding for every screen, sheet and string in the Mac app, and they are written so a WinUI or GTK port can follow them without the Mac code open. The detail lives in four files that must agree with this one:

| File | Holds |
|---|---|
| `tokens.css` | Every value. The source of truth; Swift mirrors it and `TokenParityTests` holds them together |
| `tokens.md` | What each token is for, with contrast notes |
| `components.md` | Each component's API, variants and states |
| `motion.md` | Every motion, its token and its Reduce Motion form |
| `layouts.md` | Wireframes and measurements for the big screens |

If a screen needs something this file does not describe, stop and ask (see "Ask Ryan first").

## 1. Principles

1. **Glass floats, content is solid.** Liquid Glass belongs to the layer that floats over content: toolbar, sidebar, floating controls, the command palette's shell. Anything people read or edit sits on a solid surface. Money is never on glass.
2. **Roles, never hexes.** A view names a role (`danger.ink`, `surface.raised`). A hex in a view is a bug.
3. **Fill and ink are different colors.** A brand color is exact when it fills a shape. When it draws text, a symbol or a ring, it uses its ink, which is measured to 4.5:1 on every surface. Anything drawn as ink uses the ink token. No exceptions, including the app tint.
4. **One recipe per tone.** Accent, info, success, warning, danger and neutral each fill the same nine slots. A new tone costs nine values, never a new pattern.
5. **One rhythm.** Every gap, pad and size is a token on a 4 pt grid. The one exception is `space-0` (2), for a line that belongs to the line above it.
6. **Native first, Veritas second.** Use the system control when one exists and style it through public API. Build a custom control only when the system has none or cannot meet a rule here.
7. **Every feature has a front door.** A feature reachable only from the menu bar, ⌘K, a context menu or Settings is hidden. Each one also surfaces where people look for it (section 10).
8. **Delight comes from craft.** Playfulness is a well-timed detail on a surface that allows it. Money figures, errors and anything seen dozens of times a session stay plain.
9. **Measure, don't eyeball.** A design change is checked at 1280×800 and at the minimum window size, in light and dark, with Increase Contrast and Reduce Transparency on, and the contrast numbers come from `ContrastTests`, not a guess.

## 2. Token architecture

Tokens have three tiers. Views use only tier 3.

| Tier | Example | Who reads it |
|---|---|---|
| 1. Brand | `#23169c`, `#007ea7`, `#db162f`, `#56e39f`, `#f5b700` | Only tier 2 |
| 2. Tone slots | `color-danger-fill`, `color-danger-ink` | Components, and screens that draw state |
| 3. Roles | `color-surface-raised`, `color-text-secondary`, `color-money-overspent` | Every view |

Names are platform-neutral: `color-danger-ink` in CSS is `Color.tone(.danger, .ink)` in Swift and `{ThemeResource DangerInk}` in a WinUI port.

### The nine slots

Every tone has these nine slots, in light and dark.

| Slot | What it is | Floor |
|---|---|---|
| `fill` | The tone as a solid shape: prominent buttons, the To Budget card, chart fills | Brand exact where possible |
| `on-fill` | Text and symbols on `fill` | 4.5:1 on `fill` |
| `ink` | The tone as text, a symbol or a link on any surface | 4.5:1 on every surface, selected and hovered rows included |
| `ink-strong` | `ink` under Increase Contrast | 7:1 on every surface |
| `wash` | Background of a notice or a toned block: the tone mixed into the window, opaque | `text-primary`, `text-secondary` and `ink` all 4.5:1 on it |
| `wash-strong` | `wash` hovered or pressed | Same as `wash` |
| `edge` | Hairline border of a toned block or field | Decorative; Increase Contrast swaps it for `ink` |
| `ring` | Focus and selection ring in that tone | 3:1 on every surface |
| `mark` | A chart line or a small graphic | 3:1 on window, grouped and raised |

The accent has a tenth: `soft`, its ink at 10% (light) or 14% (dark), for the selected rows of the register, envelopes and the ⌘K palette, choice tiles and question bubbles.

### The six tones

Brand colors anchor every tone. Values are in `tokens.css`; this is the map.

| Tone | Brand anchor | Means | Used for |
|---|---|---|---|
| `accent` | Primary #23169c (the person's accent choice) | Act here | Primary buttons, selection, focus, links, the action notice |
| `info` | Secondary #007ea7 | Veritas is telling you something | Info notices, income, To Budget at $0 |
| `success` | Good #56e39f | It worked, it's healthy | Success notices, available money, goals on track |
| `warning` | Warning #f5b700 | Look before it hurts | Warning notices, low envelopes, goals behind |
| `danger` | Bad #db162f | Something is wrong or will be lost | Error notices, overspent, destructive buttons |
| `neutral` | Graphite #6e6e78 | No opinion | Zero amounts, spending in charts, quiet blocks |

Money tokens (`money-available`, `money-low`, `money-overspent`, `money-income`, `money-neutral`) are aliases of the success, warning, danger, info and neutral inks. Amounts use the money names, UI uses the tone names, so a change to one never silently changes the other.

### The tint rule

- The app's root tint is `accent.ink`, never `accent.fill`. System links, tinted symbols, text buttons, progress bars and sliders read the tint, so they read as ink.
- A control that puts a white glyph on the tint takes `accent.fill` locally: the prominent button, checkboxes and switches (`.veritasToggle()`), and the selected segment.
- The AccentColor asset is a neutral gray (#6b6b6b / #9e9e9e). macOS draws with it only before the chosen accent applies, so it goes with every accent.

This is the fix for purple text on dark: the old tint was the fill (#3b2fc0 on #1e1e22, about 1.9:1).

## 3. Surfaces and elevation

Elevation is a ramp of solid surfaces plus hairlines. Glass is a separate layer on top, never a step in the ramp.

| Level | Token | Where |
|---|---|---|
| 0 | `surface-window` | Page background |
| 1 | `surface-grouped` | Cards, grouped rows, the budget table |
| 2 | `surface-raised` | Dialogs, popovers, the command palette's field and list, the undo toast |
| 2 | `surface-field` | Text and amount fields |
| Floating | Liquid Glass (system) | Toolbar, sidebar, floating controls, palette shell |
| Over everything | `surface-scrim` + `blur-scrim` | Behind a takeover dialog |

A selected row in the sidebar, or in a list or table in a dialog, is neutral `surface-selected` with the row's own words, `text-primary` on `surface-raised`. The register, envelope rows, choice tiles and the ⌘K palette keep `accent.soft`.

### Where Liquid Glass is used

| Surface | API (macOS 26+) | Notes |
|---|---|---|
| Toolbar | System, automatic | Group items with `ToolbarSpacer(.fixed)`. The screen's primary action stands alone with `.sharedBackgroundVisibility(.hidden)` and `.buttonStyle(.glassProminent)`, and `.visibilityPriority(.high)`, so a narrow window sends other items to the » menu first. Tabs that navigate a section (Reports, Automations) get `.high` too: a tab in a menu isn't a tab |
| Sidebar | System, automatic (`NavigationSplitView`, `.listStyle(.sidebar)`) | Never paint a background behind it |
| Buttons | `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)` | See Buttons. Not inside repeated rows |
| Floating control groups | `GlassEffectContainer(spacing: Spacing.s2)` around controls with `.glassEffect(.regular.interactive(), in: .rect(cornerRadius: Radius.control))` | Wrapped's top bar, the onboarding preview's controls |
| Command palette shell | `.glassEffect(.regular, in: .rect(cornerRadius: Radius.dialog))` | Its field and result list are solid `surface-raised` inside |
| Media behind chrome | `.backgroundExtensionEffect()` | Onboarding preview art and Wrapped's surface extend under the sidebar and toolbar |
| Scroll edges | `.scrollEdgeEffectStyle(.soft, for: .top)`; `.hard` under pinned column heads, and where the bar holds a bare text row, such as Settings | Multi-month budget uses `.hard` |

Glass bans: no glass on glass, no glass behind amounts, no glass in list rows or cards, no tinted glass except a prominent button, no `.clear` glass except over Wrapped's brand surface. Morphing between glass shapes uses `glassEffectID(_:in:)` with `GlassEffectTransition.matchedGeometry`, only for controls that really become each other.

## 4. Spacing, radius, type, sizes

### Spacing (4 pt grid, plus one 2 pt step)

| Token | pt | Rule of use |
|---|---|---|
| `space-0` | 2 | A title to its subtitle line, a figure to its caption |
| `space-1` | 4 | Icon to its label, figure to its state word |
| `space-2` | 8 | Between controls in a group, label to field |
| `space-3` | 12 | Between rows of a stack inside a card, notice padding |
| `space-4` | 16 | Card padding, between cards in a grid |
| `space-5` | 24 | Page gutter up to 1440 wide, dialog padding |
| `space-6` | 32 | Between sections of a page, page gutter above 1440 |
| `space-7` | 48 | Full-window layouts: pane padding |
| `space-8` | 64 | Full-window layouts: hero spacing (onboarding, Wrapped) |

Rhythm: a gap inside a thing is smaller than the gap around it. If two gaps are equal, the grouping is wrong.

### Radius

Radii are roles. Nested shapes are concentric: inner radius = outer radius minus the padding between them, or `ConcentricRectangle()` where the system can compute it.

| Token | pt | Shape |
|---|---|---|
| `radius-bar` | 3 | Drain bars, progress tracks |
| `radius-field` | 6 | Fields, row icon buttons |
| `radius-control` | 8 | Custom controls, segmented items, glass groups |
| `radius-section` | 12 | Cards, grouped lists, notices, popovers' inner blocks |
| `radius-dialog` | 20 | Takeover dialogs, the palette shell |
| Window, sidebar, glass buttons | System | Never override |

### Type

One family per job. Sizes follow a 1.4 step.

| Token | pt | Use |
|---|---|---|
| `text-caption` | 11 | Column heads, notes, state words |
| `text-body` | 13 | Default |
| `text-heading` | 15 | Toolbar titles, card titles, dialog section heads |
| `text-title` | 20 | Dialog titles, page section titles |
| `text-headline` | 28 | Onboarding questions, empty-state titles in full-window layouts |
| `text-display` | 40 | To Budget and other single hero figures |
| `text-showcase` | 64 | Wrapped share cards |
| `text-hero` | 96 | Wrapped's full-window figure |

Faces: words in SF Pro; every amount, date number and percentage in SF Pro Rounded with tabular digits (`Font.figures`). Weights: 400 body, 500 row figures and buttons, 600 titles and totals, 700 hero figures. No all-caps labels, no letter-spaced eyebrows, no italic for emphasis.

### Control sizes

| Size | Height | Text | Where |
|---|---|---|---|
| `small` | 24 | body | Notices, row actions, dense toolbars |
| `regular` | 28 | body | Default |
| `large` | 36 | heading | Dialog footers, empty states |
| `extraLarge` | 44 | heading | Onboarding's Continue, Wrapped's Watch |

Glass buttons size themselves from `.controlSize`; custom controls (fields, segmented items, row buttons) match these heights. Before the migration lands, measure the system glass button at each size on macOS 27 and adjust these numbers to match, so custom and system controls line up.

## 5. Components

The full API is in `components.md`. Every component reads tokens only and supports light, dark, Increase Contrast, Reduce Transparency and Reduce Motion.

### Buttons

| Kind | macOS | Look | Use |
|---|---|---|---|
| `primary` | `.glassProminent` + `.tint(accent.fill-glass)` | Prominent glass in the accent, `on-fill` label | The one action a view or dialog is for. One per view |
| `secondary` | `.glass` | Clear glass, `text-primary` label | Every other button with a background |
| `ghost` | Veritas `.ghost` | `accent.ink` label, `accent.soft` on hover, no glass | Actions among content: Show all, Clear, a row's Paid |
| `destructive` | `.glass`, label `danger.ink` | Clear glass, red label | Delete or Discard |
| `destructiveProminent` | `.glassProminent` + `.tint(danger.fill)` | Prominent glass in red | Only the confirming button of a danger confirm |
| `icon` | Toolbar: system glass. Content: Veritas `.icon` | Symbol only. In content: `text-secondary`, `surface-hover` on hover | ⓘ, ×, + |
| `link` | Veritas `.accentLink` | `accent.ink`, no padding | Inline in a sentence |

Rules:
- Glass buttons keep the system border shape (`.automatic`). The system decides capsule or rounded rectangle; Veritas never forces one.
- No gradient, gloss, inner highlight or drop shadow on any button. The old primary's white top-half gradient is gone.
- Disabled is the system's dimming for glass and 45% opacity for custom kinds. Never hide a disabled primary.
- Press: the system's glass response. Custom kinds take the `press` motion; Reduce Motion drops the scale.
- Every button label is a verb phrase in Title Case, as are menu items, following macOS: "Add Transaction", "Keep This One". Headings, window titles and choices in a picker stay sentence case. The confirm button repeats the action it confirms ("Delete Budget"), never "OK" or "Yes".

### Fields

`.veritasField()`: `surface-field`, `edge-control` hairline, `radius-field`, height = control size, 2 pt `accent.ring` outside on focus. Invalid: `danger.edge` border and a `danger.ink` caption under the field that says what to type. Amount fields are the same shape.

Search is one component, `SearchField`: a magnifier, the text and a clear button in field chrome. Every place that filters a list uses it. A form row's picker is as wide as its longest choice, up to the column, and truncates beyond it (`components.md`, Form rows).

### Page summary

Every page that has a figure to lead with starts with one `PageSummary`. It comes in three forms, and no page builds its own: `hero` (Budget only), `lead` (one figure, with up to three beside it) and `even` (two to four figures of equal weight, Bills' form). See section 14.

### Details

`Details` is the one disclosure for facts, as `MoreOptions` is for controls. A page or card shows what most people need and puts the rest under Details. It never hides a warning, an amount the person is about to approve, or the only copy of an action. See section 15.

### Cards

`.cardSurface()`: `surface-grouped`, `radius-section`, `edge-grouped` hairline, `shadow-card`. Padding `space-4`. Cards never nest. A card holds one subject; a row of identical cards needs a reason beyond "it filled the space".

A toned card (`.cardSurface(tone:)`) sits on its tone's `wash` with the tone's `edge` hairline in place of `surface-grouped` and `edge-grouped`, and is otherwise a card. It marks content that needs the reader now, and the tone says why. Three places use one: a missed bill's card on `danger` and one due today on `warning` (Ryan, 2026-12-24), a suggestion whose figures have changed since it was made on `warning`, and Tax's undecided items on `warning` (round 4). Everything else stays plain. The tone never stands alone: the card also carries the state's icon and word beside its amount, so the wash is never the only signal. A screen that wants a toned card anywhere else asks first (section 13).

### Card faces

A picture of a card in someone's wallet: art over a solid strip (`components.md`, Card face). It is the only place in the app where art sits beside an amount, and the strip is why that works: words and figures are always on a solid color with its own text colors, never on the art. Use it for a gift, credit, debit or transit card and nothing else. Don't use the art as a background, an empty state for another page or a header.

### Notices

The colored strip at the top of a page. Tone by meaning:

| Kind | Tone | Symbol | Example |
|---|---|---|---|
| Error | danger | `xmark.octagon.fill` | "The last backup failed. The disk is full." |
| Warning | warning | `exclamationmark.triangle.fill` | "Read-only. A newer Veritas made this budget." |
| Success | success | `checkmark.circle.fill` | "Imported 214 transactions into Checking." |
| Info | info | `info.circle.fill` | "Rent is due tomorrow. Veritas posts it in the morning." |
| Action | accent | `arrow.forward.circle.fill` | "Your first paycheck is waiting to be assigned." |

Look: `wash` background, `radius-section`, inset `space-5` from the page edges and `space-3` below the toolbar, symbol in `ink`, message in `text-primary`, one `small` secondary action, and always a × to dismiss. At most two notices show, the window's and the page's together, highest tone first (danger, warning, what the person just did, action, info, success); a third waits. Under Increase Contrast the edge becomes `ink` and the symbol `ink-strong`.

Dismissing hides that message, not the problem: a new or changed problem shows again. How long each one stays hidden is in `layouts.md` §9. A problem that can lose data is not a notice at all; it takes over the window.

### Takeover dialogs

Every sheet, confirmation and alert Veritas draws is a takeover: the window behind blurs by `blur-scrim` and darkens with `surface-scrim`, and a solid `surface-raised` card arrives in the middle. This is the Settings popup's look, now shared (`TakeoverDialog`).

| Size | Width | Height | For |
|---|---|---|---|
| `confirm` | 400 | Hugs content | Confirmations and alerts |
| `small` | 440 | Hugs, max window − 48 | One task with a few fields: rename, move money |
| `medium` | 560 | Hugs, max window − 48 | A task with a list or a preview: import review, Connect an AI app, closing an envelope or a goal |
| `large` | 800 | 540, shrinks to window − 48 | Two-pane tools: Settings, CSV mapping, rules editor |

Anatomy: title row 56 tall (`text-title` semibold, × on the trailing edge; a long title takes a second line and the row grows), body padded `space-5`, footer 64 tall with buttons trailing and `space-3` apart, Cancel left of the primary. The footer's top hairline shows only while the body scrolls under it. Card: `radius-dialog`, `edge-grouped` hairline, `shadow-dialog`.

Behavior: Esc and × close (and a click on the scrim, except while a form has unsaved edits). Return triggers the primary. The page behind is disabled and hidden from VoiceOver; focus goes to the first field, or the primary when there is none, and returns to the page on close. Opening a dialog from a dialog replaces it, except a confirm, which stacks over its dialog with a second scrim and no second blur.

Only what Undo can't bring back gets a confirm (Ryan, 2027-01-01): a whole budget, a file, a saved CSV mapping, a forgotten card password. Anything else is deleted at once and offers the undo toast.

Confirm variant: 400 wide, no × (Cancel does that), title states the action as a question ("Delete "Groceries 2025"?"), one sentence of consequence, then Cancel and the confirming button. It may have one switch above the buttons, when the choice changes what the message says. The card holds the height of the taller message. An irreversible destructive confirm uses `destructiveProminent` and makes Cancel the Return button.

**Tone.** A dialog can carry one of four tones when its meaning is more than a question: info, success, warning, danger. The tone colors a header band and its symbol, and nothing else on the card. Most dialogs have none: a tone on every dialog would mean nothing.

| Tone | Use | Symbol | Confirming button |
|---|---|---|---|
| none | Forms, tools, and ordinary confirms ("Archive this envelope?") | None | `primary` |
| info | Something to know before going on, with no risk | `info.circle.fill` | `primary` |
| success | A long job finished and there is something to do next: an import, a restore | `checkmark.circle.fill` | `primary` |
| warning | It is allowed, and has a consequence worth reading: connecting an AI app, opening a budget another Mac has open | `exclamationmark.triangle.fill` | `primary`, or Cancel takes Return when it can't be taken back |
| danger | It destroys something | `xmark.octagon.fill` | `destructiveProminent`, Cancel takes Return |

Tone follows meaning, never mood. The title and body still say the whole thing, so the color and symbol are never the only signal.

**Critical takeover.** When going on could lose data, the whole window is replaced: no blur, no page behind, no ×. It says what happened, what is safe, what isn't, and offers ways out. See `layouts.md` §12.

The system keeps: open and save panels, the quit-time "keep changes" prompt, and the system's own permission prompts.

### Popovers

System `NSPopover` via `.veritasPopover` (or `NSPopover.raised` from AppKit), which sets its background to `surface-raised` so the system's glass never sits behind money, anchored to the control that opened it. A popover is right when the task is anchored to one thing, has at most three fields, and fits in 320 wide: rename a row, pick an emoji or a color, a WhatsThis ⓘ, a tag list. Anything bigger is a takeover.

### Command palette

⌘K. A glass shell 640 wide, `radius-dialog`, top edge at 20% of the window height. No scrim, no blur: it is navigation, it floats. The field and the results sit on `surface-raised` inside the shell, so nothing behind it tints what you type.

### Empty states

`EmptyState`: symbol, `text-heading` title (`text-headline` in full-window layouts), one plain sentence that says what fills the screen, at most two buttons (one primary). Each screen has a pool of three to five titles that rotate per visit; the sentence and the buttons never rotate. See section 9.

### Loading

When a page's figures can't load, `ScreenState(kind: .failed)` takes the content's place with what happened and Try Again. Old figures never stay up after a failed reload, since the page can't vouch for them.

`ScreenState(kind: .loading)`: nothing for 250 ms, then a spinner. Any spinner, once shown, stays at least 400 ms, and old figures dim to 55% while new ones take more than 400 ms. Past 1.2 s a loading line fades in under it and changes every 3.5 s. A wait with the whole page to itself draws a rosette in the spinner's place past 1.2 s. An import shows a bar once the core has counted its rows.

### Segmented controls

System `Picker` with `.segmentedChoice()`. Two to five short options, all visible. More than five, or options with long names: a menu button. The selected segment takes `accent.fill`.

The toolbar is the exception. A system segmented control there draws its selection in neutral glass whatever its tint, so a toolbar's segmented choice is `ToolbarSegments`: segments drawn as capsules (the shape of the system's own toolbar segments, not `radius-control`), the selected one on `accent.fill`. Each segment is a button to VoiceOver, marked selected when it is, inside a group named for the choice. The control is one keyboard stop, and the arrow keys move the selection, as they do in the system's.

### Sidebar rows

System sidebar list. Row height system default; symbol in `text-secondary`, label in `text-primary`. Current row: neutral `surface-selected` with `text-primary` (accent-free, so every accent reads). A count sits at the row's trailing edge in `text-secondary` with monospaced digits, inside the current row's fill (the system `.badge(n)` shrinks the row, so the fill would stop before it). It shows only for something waiting on the person (suggestions to approve, interest to check). Sections reorder by drag in the sidebar itself (see `layouts.md`).

### Working strip

A job that takes more than 400 ms (an export, a PDF, undo, redo, deleting a budget) shows in a strip at the bottom of the window: what is running, a bar when its size is known, and Cancel where the job can stop and leave nothing behind. A saved file stays on it for 6 s with Show in Finder. It shares the bottom with the undo toast, which stands above it (`components.md`, Working strip).

### Toasts

One kind, for undo (Ryan, 2026-12-20): after a delete, an archive, approving Suggestions, closing an account or a goal or ending a bill (2026-12-21), or posting a bill, paycheck or scheduled transaction, marking one paid or received, or moving one with File As (2026-12-26), or adding interest, by the person or by us (2026-12-27), a toast on solid `surface-raised` (`radius-section`, `edge-grouped` hairline, `shadow-dialog`; never glass, since it sits over rows) rises at the bottom center of the content area with what happened and an Undo button ("Deleted 3 transactions" · Undo). A long message wraps at `size-dialog-small` (440, about 70 characters) however wide the window is, or sooner where there's less room, and is never cut off. A short one is only as wide as its text. Undo stays at the trailing end, centered on the lines. It stays 6 s, longer while the pointer is over it or a dialog covers it, and never covers a figure: it sits in the bottom safe area and pushes nothing. One toast at a time; a new one replaces the old. VoiceOver announces it, and ⌘Z does the same as its button. The one toast with no Undo says a card's number or PIN was copied, because copying shows nothing else (`components.md`, Private details). No other use.

Each toast starts with one icon for what happened (`ToastIcon`, required, so a new toast can't ship without one; in color, Ryan, 2027-01-02). It is an outline symbol at `text-body` in a `size-symbol` column, `space-2` before the message and on its first line, and VoiceOver skips it. A toast that says two things takes the icon of the first.

| What happened | Icon | Color |
|---|---|---|
| Deleted | `trash` | `danger.ink` |
| Posted, marked paid or received, approved, saved | `checkmark.circle` | `success.ink` |
| Moved to another page or date | `arrow.right` | `accent.ink` |
| Budget moved between envelopes | `arrow.left.arrow.right` | `accent.ink` |
| Added, or brought back | `plus.circle` | `accent.ink`, not green, since added interest can be money owed |
| Changed | `pencil` | `accent.ink` |
| Archived, closed, ended, put away | `archivebox` | `text-secondary` |
| Removed from a page, dismissed | `minus.circle` | `text-secondary` |
| Copied | `doc.on.doc` | `text-secondary` |

## 6. Motion

Every motion is a named token (`motion.md`). Screens never write a duration, curve or spring; `MotionEnforcementTests` fails the build if they do. Springs never bounce. Exits are faster than entrances. Reduce Motion turns movement into a fade of at most `fast` and turns loops off.

| Group | Tokens |
|---|---|
| Durations | `instant` 90, `fast` 150, `sheet` 220, `overlay` 300, `page` 200 (+60 delay), `story` 480 |
| Springs | `press` 0.20 s, `settle` 0.32 s, `push` 0.32 s, `morph` 0.40 s, `turn` 0.48 s, all bounce 0 |
| Curves | `standard`, `exit`, `overlay`, `linear` (determinate progress only) |
| Set pieces | `launch`, `launchDrawOn`, `confetti`, `goalReached`, `fireworks`, `leaves`, `snowfallFar`, `snowfallMid`, `snowfallNear`, `snowSettle` |

Takeover dialogs use `overlay` for the scrim, blur and card. Notices fold in with `settle`. The seasonal layers, the loading line and a wait's rosette are the only loops, and each has a Reduce Motion test.

## 7. Accessibility

| Setting | What changes |
|---|---|
| Reduce Motion | Movement becomes a `fast` fade or nothing; loops stop; confetti, fireworks and falling snow draw nothing (the snow shows its settled cap and drift); a goal closes plainly; press scale off |
| Reduce Transparency | System glass goes opaque on its own; the takeover scrim stops blurring and darkens to 65% (light) or 80% (dark); `shadow-*` drop to the hairline only |
| Increase Contrast | `ink` becomes `ink-strong`; every `edge` becomes the tone's `ink`; cards and fields get a `text-tertiary` hairline; glass gets the system border |
| VoiceOver | Rows read as a sentence (`interaction.md`); emoji are drawn, never spoken; a takeover is modal; notices are announced once when they appear |
| Keyboard | Every action has a keyboard path; focus rings are `accent.ring`, keyboard focus only; dialogs trap focus |

Contrast tests (`ContrastTests`, both appearances):
- Every `ink` and every text token: 4.5:1 on window, grouped, raised, field and sidebar, each plain, hovered, selected, and tinted with `accent.soft`.
- Every `ink-strong`: 7:1 on the same set.
- `on-fill` on `fill` for every tone and every accent: 4.5:1.
- `on-fill` on a prominent button's glass: 4.5:1. `.glassProminent` lifts its tint by about 20/255 on every sRGB channel (measured on macOS 27), so the primary and destructive prominent buttons tint with `fill-glass`: the fill, darkened along its hue only as far as the lifted glass needs.
- `text-primary`, `text-secondary` and the tone's `ink` on its own `wash` and `wash-strong`: 4.5:1.
- Every `ring` and `mark`: 3:1 where it is drawn.
- Every accent preset, and 10,000 random custom colors run through the derivation, pass all of the above.

## 8. The accent system

### Presets

Sixteen named presets plus Custom, in Settings › Appearance, shown as two rows of eight swatches: vivid on top, deep and muted below, each row in hue order. Amethyst is the default and is pinned to the approved brand values; every other preset is the derivation's output for its seed, so the test can regenerate it.

| Name | Ink light | Ink dark | Fill light | Fill dark |
|---|---|---|---|---|
| **Amethyst** (default, brand primary) | #23169c | #98acff | #23169c | #3b2fc0 |
| Cobalt | #0257d0 | #8ab7ff | #0559d2 | #0559d2 |
| Harbor (brand secondary) | #006789 | #5fc0ec | #00769d | #00769d |
| Lagoon | #006972 | #61c4d0 | #007983 | #007983 |
| Sea Foam | #006c5c | #61c6b1 | #007c6a | #007c6a |
| Matcha | #446a00 | #96c265 | #517817 | #517817 |
| Marigold | #954b00 | #ff9e57 | #ac5700 | #ac5700 |
| Bubblegum | #b4136c | #ff93bf | #c82e7c | #c82e7c |
| Pine | #2b6241 | #89c29c | #2b6241 | #2b6241 |
| Moss | #62631e | #b7ba76 | #666723 | #666723 |
| Cinnamon | #874c30 | #e8a587 | #874c30 | #874c30 |
| Rosé | #884e5c | #e5a3b1 | #905563 | #905563 |
| Sage | #4b6550 | #9fbba4 | #516b56 | #516b56 |
| Slate | #505f71 | #a5b6ca | #505f71 | #505f71 |
| Latte | #6c5c4a | #c4b39f | #70604e | #70604e |
| Graphite | #4b4b55 | #b4b4c0 | #4b4b55 | #51515c |

Why these sixteen: hue families stay at least 15° apart in OKLCH, or differ clearly in chroma, so dark-mode inks (which all land near the same lightness) still tell apart. The red-orange band (OKLCH 10° to 40°) is left out so no accent reads as danger, gold (70° to 95°) so none reads as warning, and violet to magenta (285° to 340°) by Ryan's rule; Amethyst is the one violet.

The swatch shows the fill. The selected swatch takes a 2 pt `accent.ring` outside, and the preset's name shows under the grid ("Sea Foam"). Hovering a swatch previews the whole window in it; leaving restores.

### Custom accent

The Custom swatch opens the system color picker (`ColorPicker`, opacity off). Every slot is derived from the one picked color P, in OKLCH, holding P's hue throughout. Chroma at any lightness is P's chroma, reduced only as far as the sRGB gamut requires.

1. **Fill, light:** P, if `on-fill` (#f5f5f7) reaches 4.65:1 on it. Otherwise lower L in 0.005 steps until it does.
2. **Fill, dark:** L = max(P's L, 0.44), but never above the highest L where #f5f5f7 still reaches 4.65:1. A very dark pick lifts so it doesn't sink into the dark window.
3. **Ink, light:** P, if it reaches 4.65:1 on every light test surface (section 7, `soft` tint included). Otherwise lower L until it does.
4. **Ink, dark:** start at max(P's L, 0.5) and raise L until 4.65:1 on every dark test surface.
5. **Ink strong:** keep moving L the same way until 7:1.
6. **Soft:** ink at 10% (light) and 14% (dark).
7. **Wash:** fill mixed 12% into `surface-window` (light); ink mixed 16% into `surface-window` (dark). Wash strong: 18% and 22%.
8. **Edge:** fill at 40% (light), ink at 40% (dark), over the window.
9. **Ring and mark:** the ink.

4.65 is a margin over the 4.5 floor so rounding to hex never fails. Under the picker, Settings shows the derived fill and ink in both appearances as real buttons and a link, not as swatches with numbers. Two notes may appear under it, as plain facts: "Close to the red Veritas uses for errors." when P sits in 10° to 40° with chroma above 0.08, and "Close to the yellow Veritas uses for warnings." for 70° to 95°. They never block the choice. A pick with chroma under 0.02 is treated as neutral (hue ignored).

The accent is an app preference (`accent`, with `accentCustom` holding P as a hex), never stored in a budget file.

## 9. Delight

### Where playfulness is allowed

| Allowed | Never |
|---|---|
| Empty-state titles, loading lines, the launch splash, Wrapped, onboarding's hello and last screen, the About window, celebrations, seasonal layers, release notes | Amounts and anything next to one, errors, confirmations, notices, the register, the budget grid, Settings descriptions, Magic Money's answers |

A joke is always paired with the plain fact. Never two exclamation points, never more than one emoji in a line, never an emoji in place of a word, never a joke about the person's own money.

### Copy pools

Each pool is a list in code, picked at random per visit (empty states) or per line change (loading). Starter lines, for tone:

Loading lines (each ends with a single "…" character):
- "Carrying the one…"
- "Lining up the decimal points…"
- "Licking the envelopes…"
- "Asking the receipts what happened…"
- "Checking under the couch cushions…"
- "Finding the receipt from March…"
- "Ironing the twenties…"
- "Balancing the books on one finger…"

Empty states (rotating title, fixed sentence):
- Bills: "Quiet month for bills." / "No bills on the calendar." with "Bills you add show here with their next due date."
- Goals: "No goals yet. Dream a little. 🎯" / "Nothing to save for? Lucky." with "A goal is an envelope with a target amount and, if you like, a date to reach it by."
- Suggestions: "Your AI hasn't sent anything back." / "Inbox zero, AI edition." with "Changes an AI app suggests land here for you to approve."

The full pools (40+ loading lines, 3 to 5 titles per empty screen) are written with the content-writer pass and reviewed by Ryan.

### Celebrations

Each plays once per event, never on reopening a screen that is already in that state, and never under Reduce Motion (the state change still shows). Settings › Celebrations & nudges has one toggle per celebration.

| Event | Where | What |
|---|---|---|
| All assigned (To Budget reaches $0) | To Budget card | Card turns `info.fill` with a check and "All assigned"; about 70 pieces of paper fly up, flip and flutter down, and fade one by one |
| Goal reached | Its goal card and the Goals page | The closing run: a bright point runs the ring's last stretch, the ring swells once, one ripple leaves it and the check draws itself. No confetti |
| Debt paid off | Liability account reaching $0 | The register header shows "Paid off." with the burst; the account row in the sidebar gets a one-time check that fades after 3 s |
| A gift card used up | The card's register, or its face in the Wallet | The lamp passes over the card once, showing its other form. Ryan asked for a small celebration here on 2026-12-26; the lamp is how we drew it. No confetti (`layouts.md` §22) |
| A month fully covered | Budget, when the last overspent envelope is covered | Every drain bar that was red glows once (`BarSnap`, exists) |

### Seasonal layers

Real dates in the person's time zone. Drawn shapes, never emoji or clip art. A color a layer needs that the brand doesn't have is a `color-seasonal-*` token, never a money color: fireworks are the accent, brand secondary and `color-seasonal-spark`. The Halloween coin keeps its warning fill. Settings › Appearance › "Seasonal touches" is the master toggle with one toggle per layer under it.

| Layer | Dates | Surfaces | Reduce Motion |
|---|---|---|---|
| Snow | Dec 1 to Dec 31 | Sidebar header behind the lockup: 30 flakes in three depths on one wind, the four near ones turning crystals, passing behind text at 15%. Over about two minutes a cap settles on the lockup's coin and a thin drift along the header's bottom edge, then holds. Wrapped's surface gets the same snow, up to 60 flakes. The Dock icon can wear a snow cap (its own toggle) | The settled cap and drift, still |
| New Year | Dec 31 from 6 pm to Jan 1 end of day | One fireworks burst in the empty right part of the sidebar header, level with the lockup, the first time the app is active in that window; the January stepper title gets a one-time sparkle | Nothing moves; the lockup shows a small static spark |
| Autumn leaves | US Thanksgiving week, Monday to Sunday | A few leaves drift down the sidebar header and settle at its bottom edge | Leaves rest at the bottom edge, still |
| Halloween | Oct 31 | The lockup's coin becomes a jack-o'-lantern coin for the day | Same, it doesn't move anyway |
| Budget birthday | The day a budget turns one year old (first month with a transaction) | One fireworks shell in the empty right part of the sidebar header and the switcher subtitle reads "One year old today" | No shell; the subtitle still shows |

Rules: snow is off by default for regions in the southern hemisphere (by the system region), where it is summer. Layers pause when the window is inactive and stop after 60 s of no input, resuming on the next input. No layer ever covers a figure, a control or text. The sidebar layer sits behind the lockup and never inside the list.

Testing: Settings › Appearance › "Pretend it's" picks Real date, December, New Year's Eve, New Year's Day, Thanksgiving week, Halloween or Budget birthday. UI tests pass `-VeritasPretendDate 2026-12-24`. Both override only the seasonal layers, never budget dates.

## 10. Discoverability

Every feature has one front door where a person would look first, and keeps its menu, ⌘K and shortcut paths as second doors.

- A screen's main actions are in its toolbar or inline next to what they act on. The menu bar lists them too.
- A feature that applies to the whole budget has a sidebar home, with a count there when something waits (Magic Money).
- An empty state's buttons start the thing the screen is for.
- Context menus repeat inline actions; they never hold the only copy of one.
- Settings holds preferences. An action that also sits in Settings (Back Up Now) lives where it acts as well.
- The audit of today's hidden features is `design/audit-2026-12.md`; each fix lands with the screen it touches.

## 11. Portability

Tokens and component names stay. Each platform maps them to its native piece.

| Veritas | macOS (SwiftUI) | Windows (WinUI 3) | Linux (GTK 4 + libadwaita) |
|---|---|---|---|
| Floating layer | Liquid Glass | Mica on the window, Acrylic on flyouts | Solid `headerbar` and sidebar colors; no blur |
| `primary` | `.glassProminent` + fill tint | `AccentButtonStyle` | `.suggested-action` |
| `secondary` | `.glass` | Default `Button` | Default button |
| `ghost` | Veritas `.ghost` | `Button` with subtle fill brushes | `.flat` |
| `destructive` / `destructiveProminent` | `.glass` red label / prominent red | Custom style on `SystemFillColorCritical` | `.destructive-action` |
| Takeover dialog | Veritas overlay with blur | `ContentDialog` (its smoke layer is the scrim) | `AdwDialog` |
| Popover | `.popover` | `Flyout` | `GtkPopover` |
| Notice | Veritas `Notice` | `InfoBar` (severity per tone; action as `ActionButton`) | `GtkBox` with tone CSS classes; `AdwBanner` has one style only |
| Segmented | `Picker(.segmented)` | `SelectorBar` | `AdwToggleGroup` |
| Sidebar | `NavigationSplitView` sidebar | `NavigationView` (Left) | `AdwNavigationSplitView` with `.navigation-sidebar` |
| Command palette | Glass shell | `AutoSuggestBox` in a light-dismiss popup | `GtkSearchEntry` in a popover |
| Menu bar | Mac menu bar | `MenuBar` in the title bar | Primary menu (`GtkPopoverMenu`) with the same sections |
| Accent | Root tint = ink; fill local | Override `SystemAccentColor*` resources with fill and ink | `--accent-bg-color` = fill, `--accent-color` = ink |
| Springs | `.spring(duration:bounce: 0)` | `SpringScalarNaturalMotionAnimation` | `AdwSpringAnimation` |
| Words face / figures | SF Pro / SF Pro Rounded, tabular | Segoe UI Variable, `tnum` | Adwaita Sans, `tnum` |

The nine-slot tones, the surfaces ramp, spacing, radii, type sizes and motion tokens carry over unchanged. A port is done when its contrast tests run the same matrix as `ContrastTests`.

## 12. Bans

Never, unless this file is changed first:
- Pills, chips and tags as decoration. (Actual's tag colors in notes stay, because they are the person's data.)
- Eyebrow labels, all-caps labels, letter-spaced labels.
- Numbered sections (01, 02, 03) for content that is not a sequence.
- Marquees, tickers, auto-advancing carousels.
- Status-dot clutter: a dot or badge that doesn't mean "this needs you".
- Gradients as decoration. The launch splash's gradient is the one gradient.
- Candy gloss: highlight gradients, inner glows, bevels, drop shadows on buttons.
- Glass on content, glass on glass, tinted glass for decoration.
- A hex, a point size, a duration or a spring written in a view.
- A one-off `ButtonStyle` outside VeritasDesign.
- Copy: em dashes, reassurance ("Don't worry", "Nothing is lost", "It's kept as it is"), captions that describe implementation, first person from the app in onboarding.

## 13. Ask Ryan first

Stop and ask before adding any of these:
- A kind of element the system doesn't have: badges beyond the sidebar count, progress rings outside goals, illustrations, avatars. The round 4 brief approves this set, which Ryan asked for: `PageSummary`, `Details`, toned dialogs, the critical takeover, `IconTile` and its picker, the bill calendar, the card gallery and editor. The Wallet adds the card face, its design picker and the password-locked rows, which Ryan asked for on 2026-12-26.
- A new glass surface, a new tone, a new type size, a new dialog size, a new radius.
- A new loop or ambient animation, a new celebration, a new seasonal layer.
- A new setting or a changed default.
- A new top-level menu or sidebar section.
- Anything that sends data off the Mac (Veritas stays offline).

## 14. Page structure

Budget, Bills and Goals set the pattern. Every page follows it, so moving between them feels like staying in one app.

```
┌─ toolbar: [back, stepper]   [ tabs or switcher ]   [ view segments ] [⋯] [ Primary ] ─┐
│ notices                                                      at most two              │
│ PageSummary                                                  the page's figures       │
│ Explainer                                                    newcomers only           │
│ Section title                                      ghost action                       │
│ ┌ card, grid of cards, grouped rows or chart ┐                                        │
│ Section title                                                                         │
│ ┌ … ┐                                                                                 │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

1. **One order.** Notices, summary, explainer, sections. Nothing sits above the summary but a notice.
2. **One rhythm.** `space-5` around the page, `space-6` between sections, `space-2` from a section's title to its card, `space-4` between cards. The background is `surface-window` and everything on it is a card or a title.
3. **Full width.** A page fills the width it has. Three exceptions: the reading column (`size-conversation`, 680, centered) for Magic Money, the statement's paper (612), and the To Budget card (820).
4. **One primary.** The toolbar's trailing end holds at most: view segments, the ⋯ menu, then the page's one `primary`. A page with nothing to create has no primary.
5. **One place for switching.** Sibling pages (Reports' four tabs, Forecast and What-ifs) switch with `ToolbarSegments` in the toolbar's center. Views within a page (List and Calendar, Scheduled and Rules) switch with one at the trailing end.
6. **One title.** The window's title names the page. A page never repeats it in its content.
7. **Sections have titles.** A page with one section and nothing to confuse it with may drop the title.
8. **Charts sit in cards** with their legend above the plot, and take `chart-*` tokens only.

The measurements and each page's changes are in `layouts.md` §10.

## 15. Information levels

There is one layout for everyone. Someone budgeting for the first time and someone who has done it for ten years open the same page and find the same things in the same places.

The answer from onboarding (`ExperienceLevel`) changes three things and nothing else:

| | New to budgeting | Some experience | Experienced |
|---|---|---|---|
| `Explainer` lines | Shown | Hidden | Hidden |
| `WhatsThis` ⓘ buttons | Shown | Shown | Hidden |
| `Details` starts | Closed | Closed | Open |

- The level never changes a page's order, columns, figures, controls or defaults, so advice from one person to another always works.
- Once someone opens or closes a Details, that kind of Details keeps their choice everywhere, whatever their level. Changing the level in Settings clears those choices. `MoreOptions` keeps its own rule: closed each time.
- A page has one Explainer, under its summary. A second one is a sign the page is confusing.
- `WhatsThis` goes on a term the page can't avoid (To Budget, Cleared, Debt paydown), once per page, beside the first use.

Decide where a fact goes with these questions, in order:

1. Does it change what the person does next? It leads: the summary, a card's face, a warning.
2. Does it explain a figure on screen? Details, next to that figure.
3. Is it a setting for how something behaves? `MoreOptions`, in the editor.
4. Is it finished business (paid, ended, done, earlier)? A collapsed lane at the bottom with a count.
5. None of these? It goes, unless Fred's specs require it. Then it is Details.

A Details never holds: a warning, something that couldn't be counted in a figure (the face says so in one line and Details lists it), the amounts in a change the person is approving, or the only copy of an action.

The page-by-page table is in `layouts.md` §11.
