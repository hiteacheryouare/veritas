# Components

The rules behind these are in `system.md`. Veritas uses Apple's controls and styles them through public API: Liquid Glass for the floating layer and buttons, solid surfaces for content. The pieces live in `VeritasDesign` (`ButtonStyles.swift`, `Components.swift`, and the new `TakeoverDialog`, `Notice`, `Tone`) and, for the ones that read app preferences, `VeritasMacUI/Components`. Every piece reads the accent setting, so changing the accent recolors all of them. `ComponentEnforcementTests` fails the build if a screen uses a stock bordered button, a grouped `Form`, a bordered text field, a `ButtonStyle` defined outside VeritasDesign, `.sheet`, `.alert` or `.confirmationDialog`.

## Buttons

`.buttonStyle(...)` with one of seven kinds. Size follows `.controlSize`: small 24, regular 28, large 36, extraLarge 44.

| Kind | Built from | Look | Use |
|---|---|---|---|
| `.primary` | `.glassProminent`, `.tint(accent.fill)` | Prominent glass in the accent, `accent.on-fill` label, semibold | The one action a view or dialog is for: Save, Add transaction, Import. One per view |
| `.secondary` | `.glass` | Clear glass, `text-primary` label, medium | Every other button with a background: Cancel, Choose…, Back Up Now |
| `.ghost` | Veritas | `accent.ink` label, no fill; `accent.soft` on hover, `accent.wash-strong` pressed | Actions among content: Show all, Clear, a row's Paid. Not `.plain`, which SwiftUI owns |
| `.destructive` | `.glass` | Clear glass, `danger.ink` label | Delete, Discard, Remove, where a confirm follows |
| `.destructiveProminent` | `.glassProminent`, `.tint(danger.fill)` | Prominent glass in red, `danger.on-fill` label | Only the confirming button of a danger confirm |
| `.icon` | Toolbar: system glass. Content: Veritas | Symbol only; in content `text-secondary`, `surface-hover` on hover, `radius-field` | Row and header buttons: ⓘ, ×, + |
| `.accentLink` | Veritas | `accent.ink`, no padding, 70% pressed | Inline links inside a sentence |

- Glass kinds keep the system's border shape and press response. Veritas never draws a gradient, highlight, inner glow or shadow on a button.
- Custom kinds (`.ghost`, content `.icon`, `.accentLink`) spring to 97% on press (`press`) and tint on hover (`instant`).
- No glass button inside a repeated row. Rows use `.ghost` and `.icon`.
- Toolbars: items are the system's glass. The screen's primary action takes `.primary` and stands alone (`.sharedBackgroundVisibility(.hidden)`); related items group between `ToolbarSpacer(.fixed)`.
- Disabled: system dimming on glass, 45% on custom kinds.

Accessibility:
- **Reduce Motion:** no press scale on custom kinds.
- **Increase Contrast:** `.ghost`, `.destructive` and `.accentLink` labels use `ink-strong`; custom kinds gain a 1 pt border in their ink; glass gets the system border.
- **Reduce Transparency:** glass goes opaque on its own.
- `ContrastTests` holds every label on its own background, hovered and pressed, for every accent.

Menus and context menus are the system's. Alerts and confirmations are not: they are takeover confirms.

## Toggles and segmented controls

- `.veritasToggle()` on a `Toggle` with `.switch` or `.checkbox` sets `.tint(accent.fill)` so the white knob or check sits on the fill. Without it the toggle would read the root tint, which is ink.
- `.segmentedChoice()` on a `Picker`: the system segmented control, two to five short options, labels hidden, sized to its content, the selected segment on `accent.fill`. More than five options, or long names: a menu button.
- `ToolbarSegments` for a segmented choice in the toolbar (Magic Money's Ask | Connect | Suggestions, Bills | Rules). The system draws a toolbar's selected segment in neutral glass whatever its tint, so this one draws its own: the selected segment a capsule on `accent.fill` with an `accent.on-fill` label, the others `text-primary`, on the toolbar item's glass. Each segment is its own button to VoiceOver and UI tests, marked selected when it is, so its frame is the drawn segment's. One keyboard stop; the arrow keys move the selection.
- `.toggleStyle(.button)` in a toolbar (Ask, Done) takes `.tint(accent.fill)` too.

## Fields

- `.veritasField()` on a `TextField`: `surface-field`, a hairline `edge-control`, `radius-field`, height = the control size, and a 2 pt `accent.ring` ring outside while focused. The ring follows the field's own focus, so a caller's `.focused` binding keeps working (`ComponentBehaviorTests`).
- Invalid: the edge becomes `danger.edge` and `ProblemNote` shows under the field in `danger.ink` (not `money-overspent`), saying what to type.
- Amount fields keep `AmountTextField`, which draws the same ring and the same invalid state.

## Cards and grouped rows

- `.cardSurface()` is the surface every grouped block sits on: `surface-grouped`, radius `radius-section`, a hairline `edge-grouped` and `shadow-card`. Increase Contrast swaps the edge for `text-tertiary`; Reduce Transparency drops the shadow.
- `.card()` adds `space-4` padding. `Card("Title", subtitle:) { … } accessory: { … }` adds a section header.
- `GroupedRows { LabeledRow("Name") { control } … }` (VeritasMacUI) is a card of label–control rows. It replaces `Form` with `.formStyle(.grouped)`.
- `.cardSurface(tone:)` is the toned card: the tone's `wash` and `edge` in place of `surface-grouped` and `edge-grouped`, the same radius and shadow. `nil` gives the plain card, so a card that changes state keeps one modifier. Only Bills' missed (`danger`) and due-today (`warning`) cards use it (system.md §5, Cards). `text-primary`, `text-secondary` and the tone's `ink` all hold 4.5:1 on a wash (`ContrastTests`), so a toned card's words and figures keep their usual tokens.
- Cards never nest and never sit on glass.

## Section headers

`SectionHeader("Title", subtitle: "One line") { trailing control }`: heading size, semibold, with the header trait. The subtitle is caption size in secondary text, `space-0` under the title.

## Notices

`Notice(.danger, "The last backup failed. The disk is full.", action: ("Open Backups", openBackups), dismiss: {...})`. Replaces `NoticeBanner`.

| Kind | Tone | Symbol |
|---|---|---|
| `.error` | danger | `xmark.octagon.fill` |
| `.warning` | warning | `exclamationmark.triangle.fill` |
| `.success` | success | `checkmark.circle.fill` |
| `.info` | info | `info.circle.fill` |
| `.action` | accent | `arrow.forward.circle.fill` |

- `wash` background, `radius-section`, inset `space-5` from the page edges and `space-3` under the toolbar, padding 12 by 8, min height 36.
- Symbol in the tone's `ink`, message in `text-primary` body, at most two lines; one `small` `.secondary` action; optional `small` `.icon` ×.
- `NoticeStack` shows at most two, ordered danger, warning, action, info, success.
- Folds in with `settle`, content fading in over the second half; folds out with `exit`. Announced once to VoiceOver.
- Increase Contrast: `edge` border in `ink`, symbol in `ink-strong`.
- Mode bars (reconcile, find) are not notices. They keep a full-width strip on `accent.soft` with a hairline under it.

## Takeover dialogs

`.takeover(isPresented:, size: .small) { TakeoverDialog("Move money") { body } footer: { buttons } }` and `.takeoverConfirm(...)` for confirmations. Mounted once on the window (as Settings is today), so the blur covers the sidebar and page together. Replaces every `.sheet`, `.alert` and `.confirmationDialog` that Veritas draws.

A confirm's actions take their look from their role: Cancel is secondary, a destructive action is prominent red, and anything else is primary. The last action takes Return. A confirm has one primary, so mark any other action `.confirmSecondary()` (Open Anyway beside Open Read-Only). `ComponentEnforcementTests` fails a confirm with two.

| Size | Width | Height |
|---|---|---|
| `.confirm` | 400 | Hugs |
| `.small` | 440 | Hugs, max window − 48 |
| `.medium` | 560 | Hugs, max window − 48 |
| `.large` | 800 | 540, shrinks to window − 48 |

- Backdrop: the window content blurs by `blur-scrim` (8) under a `surface-scrim` layer. Reduce Transparency: no blur, `surface-scrim-opaque`.
- Card: `surface-raised`, `radius-dialog`, `edge-grouped` hairline, `shadow-dialog`.
- Title row 56: `text-title` semibold, leading `space-5`; × as an `.icon` button, 28, trailing `space-4`.
- Body padded `space-5`, scrolls when taller than the space left.
- Footer 64: buttons trailing, `space-3` apart, Cancel before the primary, `large` size. Its top hairline shows only while the body scrolls under it.
- Motion: `overlay` for scrim, blur and card; the card rises 8 pt. Reduce Motion: a 150 ms fade.
- Keys: Esc closes, Return triggers the primary, focus starts on the first field and returns to the page on close. The page is disabled and hidden from VoiceOver while covered.
- Stacking: a dialog opened from a dialog replaces it. A confirm stacks over its dialog with a second scrim, no second blur.
- A loading dialog opens at its final minimum size with `ScreenState` centered, so its height never jumps.

Confirm: no title row and no ×. Title as a question in `text-title` semibold, one sentence of consequence in `text-secondary`, then Cancel and the confirming button, padding `space-5`. Irreversible: `.destructiveProminent` confirm, Cancel takes Return. Undoable: the confirm takes Return.

The system keeps open and save panels, the quit-time prompt and permission prompts.

## Popovers

`.veritasPopover` anchored to the control that opened it, on solid `surface-raised` (a bare `.popover` is glass on macOS 26 and later, and `ComponentEnforcementTests` fails it), for a task tied to one thing with at most three fields and `size-popover` (320) wide or less: `NamePrompt`, the note editor, the emoji and color pickers, `WhatsThis`, the month range picker, cover overspending. Anything bigger is a takeover. A popover is never opened from another popover. An AppKit popover, such as the register's note, the tag color picker or the tag suggestions, comes from `NSPopover.raised { popover in … }`, which fills it to the edge and under the arrow; a bare `NSPopover()` fails the same test.

## Command palette

⌘K. A glass shell (`.glassEffect(.regular, in: .rect(cornerRadius: Radius.dialog))`), 640 wide, its top edge at 20% of the window's height, no scrim. The search field sits on the glass; results sit on `surface-raised` inside, rows 32, the selected row `accent.soft`. It indexes every menu command, every screen, account, envelope, goal and report by name.

## Empty states

`EmptyState(titles: ["No bills yet 🧾", "Quiet month for bills."], symbol: "calendar", message: "Bills you add show here with their next due date.") { Button(…).buttonStyle(.primary) }`

- The symbol in a soft accent circle that settles from 85% as the words fade in (`sheet`), a `text-heading` title (`text-headline` in full-window layouts), one sentence that says what fills the screen, at most two actions.
- `titles` is the rotating pool (`system.md` §9). One is picked per visit; the message and actions never rotate.
- One emoji may end a title. It is drawn and not spoken (`interaction.md`, Emoji).
- Every page-level empty view uses this component, including Mo Nee's and Custom reports'.

## Loading

`ScreenState(kind: .loading)`: nothing for 250 ms, then a spinner that fades in over `fast`. After `delay-loading-line` a loading line fades in under it and changes every `period-loading-line`. Determinate work shows a linear progress bar on `track` with the line under it. Every sheet and dialog that loads uses this, never a bare `ProgressView`.

## Sidebar rows

- System sidebar list; symbol in `text-secondary`, label in `text-primary`; the current row on neutral `surface-selected`.
- A count is the system `.badge(n)`, only when something waits on the person.
- Section rows drag to reorder (`.onMove`), with a context menu: Move Up, Move Down, Hide from Sidebar. See `layouts.md` §8.
- The budget switcher's context menu starts with Rename…, which edits the name in place.

## Accent picker

Settings › Appearance. Sixteen swatches in two rows of eight, 28 circles, `space-3` apart, each showing its fill; the selected one has a 2 pt `accent.ring` 2 pt outside. The preset's name under the grid in body. The Custom swatch opens the system `ColorPicker` (no opacity) and shows the derived fill and ink as a real `.primary` button, a `.ghost` button and a link, in light and dark side by side. Hovering a swatch previews the window in it.

## App icon picker

Settings › Appearance, under the accent picker, and built the same way. 40 pt icon tiles in three rows, `space-3` apart: Standard and Match accent, the five fun icons, then the six coins from the penny to the golden dollar. The selected tile has a 2 pt `focus-ring` ring 2 pt outside its squircle. Under the rows, the chosen or hovered icon's name in body and a short caption saying the Dock shows it only while Veritas is open. Tiles show the light or dark form the Dock would, which follows the system's appearance rather than Veritas's. Hovering doesn't preview anything on the Dock. The December snow cap has its own checkbox under Snow in Seasonal touches.

## More menus

`MoreMenu(identifier: "budget.more") { Button(…) … }`: the `…` (ellipsis.circle) menu that holds a screen's or a row's less common actions. Advanced actions go below a `Divider()` at the end. Every row with a context menu also shows a `…` on hover with the same items, so no action is right-click only. Every action a menu holds stays reachable from the menu bar or ⌘K. In the toolbar it takes the toolbar's glass; in a row of glass buttons on a page, such as Connect's, it passes `isGlass: true` to match them.

## More Options

`MoreOptions(identifier: "whatIf.more", isExpanded: $showsMore) { … }`: a collapsed block for controls most people never change, in dialogs and settings. It opens with `settle` and remembers nothing; it starts closed.

## Explainers

How much plain-English help shows depends on the experience answer from onboarding (`ExperienceLevel`; Settings, Celebrations & nudges, "Explanations and hints").

| Level | `Explainer` lines | `WhatsThis` ⓘ buttons |
|---|---|---|
| New to budgeting | Shown | Shown |
| Some experience (default, and for anyone who skipped onboarding) | Hidden | Shown |
| Experienced | Hidden | Hidden |

- `Explainer("…")`: a caption line with a lightbulb in `accent.ink`, under the part of a screen it explains. One sentence, plain words, no reassurance.
- `WhatsThis("To Budget", "…")`: a small ⓘ (`.icon`) that opens a popover with the term and a sentence or two.
- Tooltips (`.help`) stay on every control at every level.

## Depth

Screens show what the median person touches day to day. Everything else is one click deeper, never removed, and never only behind a right-click:
- screen-level occasional actions in the toolbar's `MoreMenu`;
- row-level occasional actions in the row's hover `…` and its context menu, which hold the same items;
- rarely changed fields in dialogs in `MoreOptions`.
