# Components

The rules behind these are in `system.md`. Veritas uses Apple's controls and styles them through public API: Liquid Glass for the floating layer and buttons, solid surfaces for content. The pieces live in `VeritasDesign` (`ButtonStyles.swift`, `Components.swift`, and the new `TakeoverDialog`, `Notice`, `Tone`) and, for the ones that read app preferences, `VeritasMacUI/Components`. Every piece reads the accent setting, so changing the accent recolors all of them. `ComponentEnforcementTests` fails the build if a screen uses a stock bordered button, a grouped `Form`, a bordered text field, a `ButtonStyle` defined outside VeritasDesign, `.sheet`, `.alert` or `.confirmationDialog`.

## Buttons

`.buttonStyle(...)` with one of eight kinds. Size follows `.controlSize`: small 24, regular 28, large 36, extraLarge 44.

| Kind | Built from | Look | Use |
|---|---|---|---|
| `.primary` | `.glassProminent`, `.tint(accent.fill)` | Prominent glass in the accent, `accent.on-fill` label, semibold | The one action a view or dialog is for: Save, Add transaction, Import. One per view |
| `.secondary` | `.glass` | Clear glass, `text-primary` label, medium | Every other button with a background: Cancel, Choose…, Back Up Now |
| `.ghost` | Veritas | `accent.ink` label, no fill; `accent.soft` on hover, `accent.wash-strong` pressed | Actions among content: Show all, Clear, a row's Paid. Not `.plain`, which SwiftUI owns |
| `.destructive` | `.glass` | Clear glass, `danger.ink` label | Delete, Discard, Remove, where a confirm follows |
| `.destructiveProminent` | `.glassProminent`, `.tint(danger.fill)` | Prominent glass in red, `danger.on-fill` label | Only the confirming button of a danger confirm |
| `.icon` | Toolbar: system glass. Content: Veritas | Symbol only; in content `text-secondary`, `surface-hover` on hover, `radius-field` | Row and header buttons: ⓘ, ×, + |
| `.accentLink` | Veritas | `accent.ink`, no padding, 70% pressed | Inline links inside a sentence |
| `.figure` | Veritas | The figure as drawn, 70% pressed | A figure that opens its field or a popover. Never dims when disabled: a read-only budget is still read |

- Glass kinds keep the system's border shape and press response. Veritas never draws a gradient, highlight, inner glow or shadow on a button.
- Custom kinds (`.ghost`, content `.icon`, `.accentLink`) spring to 97% on press (`press`) and tint on hover (`instant`).
- No glass button inside a repeated row. Rows use `.ghost` and `.icon`.
- Toolbars: items are the system's glass. The screen's primary action takes `.primary` and stands alone (`.sharedBackgroundVisibility(.hidden)`); related items group between `ToolbarSpacer(.fixed)`.
- Disabled: system dimming on glass, 45% on custom kinds.
- A button that writes money ignores a double-click's second click (`NSEvent.isRepeatClick`), since the first can bring another button under the pointer. It also ignores a press while the first is saving.

Accessibility:
- **Reduce Motion:** no press scale on custom kinds.
- **Increase Contrast:** `.ghost`, `.destructive` and `.accentLink` labels use `ink-strong`; custom kinds gain a 1 pt border in their ink; glass gets the system border.
- **Reduce Transparency:** glass goes opaque on its own.
- `ContrastTests` holds every label on its own background, hovered and pressed, for every accent.

Menus and context menus are the system's. Alerts and confirmations are not: they are takeover confirms.

## Toggles and segmented controls

- `.veritasToggle()` on a `Toggle` with `.switch` or `.checkbox` sets `.tint(accent.fill)` so the white knob or check sits on the fill. Without it the toggle would read the root tint, which is ink.
- `.segmentedChoice()` on a `Picker`: the system segmented control, two to five short options, labels hidden, sized to its content (or, with `fills: true`, to the width it's given), the selected segment on `accent.fill`. More than five options, or long names: a menu button.
- `ToolbarSegments` for a segmented choice in the toolbar (List | Calendar, Scheduled | Rules, Dashboard | Statements | Tax | Wrapped). The system draws a toolbar's selected segment in neutral glass whatever its tint, so this one draws its own: the selected segment a capsule on `accent.fill` with an `accent.on-fill` label, the others `text-primary`, on the toolbar item's glass. Each segment is its own button to VoiceOver and UI tests, marked selected when it is, so its frame is the drawn segment's. One keyboard stop; the arrow keys move the selection. In a window too narrow for it, the toolbar's » menu lists every segment under the choice's name, with the chosen one checked.
- `.toggleStyle(.button)` in a toolbar (Done) takes `.tint(accent.fill)` too.

## Fields

- `.veritasField()` on a `TextField`: `surface-field`, a hairline `edge-control`, `radius-field`, height = the control size, and a 2 pt `accent.ring` ring outside while focused. The ring follows the field's own focus, so a caller's `.focused` binding keeps working (`ComponentBehaviorTests`).
- `SearchField("Search payees", text:, identifier:)` for every box that searches or filters: the field's chrome with a magnifier before the text and a × while there is any. The prompt starts with "Search". It filters as the person types, never on Return alone. A screen that moves focus to it passes `isFocused:`, never `.focused`, so the text, the ring and the screen share one focus state. ⌘K's field is the one exception: it is the top row of its own panel, `text-heading` and 48 tall, always focused, and Esc closes the panel.
- `.formPicker()` on a menu `Picker` in a form row: as wide as its longest choice, up to the column (`formColumn`, 300 unless the dialog sets it) or the limit passed in `upTo:`. It keeps that width when the choice changes, and a longer name shortens at the end. Never a fixed `.frame(width:)`, which centers a narrower button and leaves it short of the row's trailing edge. Never `.fixedSize()` on a picker whose choices are names a person typed (payees, accounts, envelopes, groups): it runs off the card.
- Invalid (`.veritasField(hasProblem:)`): the edge becomes 1.5 pt `danger.ink` and `ProblemNote` shows under the field in `danger.ink` (not `money-overspent`), saying what to type.
- Amount fields keep `AmountTextField`, which draws the same ring and the same invalid state.

### Search field

`SearchField("Search payees", text: $query)`. Settings' field is the model; this replaces it and every plain text field that filters.

```
┌──────────────────────────────────────┐
│ 🔍  coffee                        ⊗  │ 28
└──────────────────────────────────────┘
 8  14  6  text, body              14  8
```

- `surface-field`, `edge-control` hairline, `radius-field`, `size-control` tall. Width: ideal 260, minimum 220, or the full width of a list it heads (Settings' index, the gallery's groups).
- `magnifyingglass` and `xmark.circle.fill` at 14 in `text-tertiary`; the clear button only when there is text, `text-secondary` on hover, 24 pt hit area. The placeholder says what it searches.
- Filters as you type, 150 ms after the last key for a list the core filters and at once for one in memory. The register and Payees show the count of matches beside it as the core returns it.
- No matches: the list area shows an `EmptyState` with the search words in its sentence and a `secondary` Clear Search. The field stays put.
- Keys: ⌘F focuses it on any page that has one. Esc clears the text, and with no text returns focus to the list. ↓ moves into the results. Return opens the first match only where opening is what a row does.
- VoiceOver: a search field named for what it searches; the match count is announced once typing stops.
- Focus and Increase Contrast as for any field. The clear button and results never animate.
- Used in: registers, Payees, Accounts' bank picker, Settings, Rules, the Add Card gallery, the logo picker, All reports. The command palette keeps its own field (Command palette).

### Form rows

`LabeledRow` lays out a label and a control on fixed columns, so a long value can't push its control past the card.

| Dialog | Card inner width | Label | Gap | Control |
|---|---|---|---|---|
| medium 560 | 480 | up to 144 | 16 | up to 320 |
| small 440 | 360 | up to 104 | 16 | up to 240 |
| large 800, right pane | 468 | up to 144 | 16 | up to 308 |

- The control's column is trailing aligned. A pop-up button is as wide as its longest choice, up to the column, so it never changes width when the choice does. A chosen name longer than that truncates at the tail. Where the choices are names a person typed (payees, accounts, envelopes, groups), the call site adds `.help` with the full chosen name. A system `Picker` already gives VoiceOver the full name; a button drawn to look like one sets `.accessibilityValue` itself. `.fixedSize()` on a picker is what clipped names, and it goes.
- Menu items never truncate; the open menu is as wide as its longest item.
- Text fields fill the control column. Amount and date fields take 140, trailing.
- A label wraps to two lines before the control gives anything up. If the control still can't fit (large text, a translated label), the control drops under the label at full width (`ViewThatFits`).
- Row height 40 minimum, controls centered on the first line.
- The row is one VoiceOver element: label, value, hint.

## Cards and grouped rows

- `.cardSurface()` is the surface every grouped block sits on: `surface-grouped`, radius `radius-section`, a hairline `edge-grouped` and `shadow-card`. Increase Contrast swaps the edge for `text-tertiary`; Reduce Transparency drops the shadow.
- `.card()` adds `space-4` padding. `Card("Title", subtitle:) { … } accessory: { … }` adds a section header.
- `GroupedRows { LabeledRow("Name") { control } … }` (VeritasMacUI) is a card of label–control rows. It replaces `Form` with `.formStyle(.grouped)`.
- `.cardSurface(tone:)` is the toned card: the tone's `wash` and `edge` in place of `surface-grouped` and `edge-grouped`, the same radius and shadow. `nil` gives the plain card, so a card that changes state keeps one modifier. Bills' missed (`danger`) and due-today (`warning`) cards, a stale suggestion (`warning`) and Tax's undecided items (`warning`) use it (system.md §5, Cards). `text-primary`, `text-secondary` and the tone's `ink` all hold 4.5:1 on a wash (`ContrastTests`), so a toned card's words and figures keep their usual tokens.
- Cards never nest and never sit on glass.

## Page summary

`PageSummary(.lead(…))`. One component replaces Budget's card chrome, `BillsSummary`, `ForecastHero`, Net Profit's header, `Hero` in the standard reports and the register's balance line. Every figure, label and sentence comes from the core or the words files; the component does no arithmetic.

**`hero`**: the To Budget card as it ships, tone fills and all, on Budget and nowhere else.

**`lead`**: a page with one figure that matters most.

```
┌────────────────────────────────────────────────────────────────────────────┐
│ Label ⓘ                                    Label          Label            │ body, text-secondary
│ $18,402.16                                 18,110.40      291.76           │ 40 / 20 semibold
│ One line of context                                                        │ body, text-secondary
│ ▸ Details                                                                  │
└────────────────────────────────────────────────────────────────────────────┘
  16 padding                                 ◀─ 24 between, trailing ─▶
```

**`even`**: a page with two to four figures of the same weight.

```
┌─────────────────────────┬─────────────────────────┬────────────────────────┐
│ Label                   │ Label                   │ Label                  │ body, text-secondary
│ 1,240.00                │ 3,600.00                │ 2,360.00               │ 20 semibold
│ short note              │                         │                        │ caption, text-secondary
└─────────────────────────┴─────────────────────────┴────────────────────────┘
```

- `.cardSurface()`, padding `space-4`, full width. `lead` hugs its content (about 116 tall); `even` keeps today's Bills height. Dividers are `edge-grouped`, inset `space-3` top and bottom.
- The lead figure is `text-display`, semibold, `Font.figures`; supporting and even figures are `text-title`, semibold. They are `text-primary` unless the core gives a money state.
- `label` takes an optional `WhatsThis`. `context` is at most two lines. `lead` takes up to three supporting figures.
- Figures never scale, truncate or abbreviate. When the row doesn't fit, `ViewThatFits` tries in order: supporting figures under the lead in one row; `even`'s columns in a 2 × 2 grid with the third spanning the row when there are three; then one column. A range breaks before "to". `$1,234,567.89` needs 297 at 40 and 148 at 20, so a lead and two supporting figures of that length need 641 with their gaps. They fit one row at the reference window. At the minimum window, with 594 inside the card, they take the first fallback, and shorter figures stay in one row.
- A figure can be a button when it opens its transactions, or, for an account's interest rate, the popover that changes it: `surface-hover` behind it on hover, Return when focused.
- **An estimate** has the qualifier "about" before it and its figure in `text-secondary`, with "estimate" in its note. It is never the lead. Increase Contrast draws it in `text-primary`. An amount already in the books is not an estimate here, even when the bank hasn't confirmed it (`layouts.md` §23).
- States: loading holds the card's height with the figures blank; no data shows the label with the core's reason in place of the figure, never a zero it didn't compute; failed is the page's error state.
- A changed figure cross-fades (`motion.md`, Numbers and values). Increase Contrast and Reduce Transparency as for any card.
- VoiceOver: each figure is one element, "label, figure, note", in reading order, inside a group named for the page.
- In code: `PageSummary("Accounts", .even([SummaryFigure(…)]))`, with a trailing closure for its `Details`. A register's summary has the account's cards at its trailing edge (`AccountCards`, `layouts.md` §22). `PageScaffold` puts it, the explainer and the sections in order. `CollapsedLane` is the section-level form of `Details`. All four are in `VeritasMacUI/Components`.

## Details

`Details(.suggestion, isExpanded: …) { … }`: facts a click away. `kind` names what is being hidden, and the remembered choice is kept per kind (`system.md` §15).

- A `ghost` row with `chevron.right` at 10, turning to point down when open. In a card's footer it leads; under a summary it sits at the bottom of the card.
- Content opens under it, `space-3` below, on the same card: rows of label and value at body size, `text-secondary` labels, hairlines between groups. No second card inside.
- Opens with `settle`, content fading over the second half; closes with `exit`. Reduce Motion: at once.
- VoiceOver: a button whose value is "expanded" or "collapsed". Space or Return toggles.
- **Collapsed lanes** (Ended, Done, Earlier, Archive) are the same control at section level: the section title is the button, with the count after it in `text-secondary`. They start closed for everyone and remember nothing. This replaces `EndedBills`' own disclosure.

## Interest row

`InterestRow(.waiting(entry))`: one waiting question about an account's interest. It is a `GroupedRows` row, so it brings no surface of its own.

```
│ [tile]  January's interest                    about 36.64  Skip  Edit…  Add  ⋯ │ body medium · heading figure · ghost
│         4.40% APY, Jan 1 to 31                                          │ caption, text-secondary
```

- Used in Needs you on the account and on Accounts, in the reconcile strip, and at the top of the close and move dialogs. The tile shows only on Accounts, where the title is the account's name.
- Edit… opens the Mark Paid popover's two fields, date and amount, anchored to the button. The amount itself is text, not a button.
- `isNext` is true for an account's oldest month only. A later month has its amount and no buttons.
- A question that isn't about adding has two answers of its own and no Edit… ("Keep 36.64", "Use 34.95"). Every button stays `ghost`; none is ever `primary` or `danger`.
- Every string and figure comes from the core or the words file. VoiceOver and keyboard: `layouts.md` §23.

## Paying and splitting

### `BillPayPopover`

Mark Paid…, Mark Received… and the interest row's Edit…. A `veritasPopover`, `size-popover` wide, anchored to the button: the date, then the amount, focused and selected. Return confirms.

- **The third field** is a full-width `.segmentedChoice(fills: true)` under the amount, labeled with what's left over. It exists only while the amount is short of a bill's or paycheck's date, and opens with `settle`. Interest never shows it.
- One caption at most, under the amount.
- A divided bill, by lines or by a loan, uses the medium takeover instead (`layouts.md` §13), since it has more than three fields.
- It opens below its button (`arrowEdge: .bottom`), and the system moves it when there isn't room. The mockup flips it above to stay inside its window, which a real popover doesn't have to.

### `SplitLineRow`

One line of a split, in the transaction sheet and the bill editor.

```
│ [ Phone                        ⌃ ]              [    60.00 ]  ⋯ │
│ [ → Grad loan                  ⌃ ]           the rest 300.00  ⋯ │
│ [ Loan principal               ⌃ ]                              │
```

- The first pop-up lists envelopes, then accounts. Choosing an account outside the budget adds the envelope pop-up on a second line of the same row, `space-2` below and just as wide, so neither name is cut short. Notes go under both.
- The amount column is 156 wide. "the rest" and its figure take the field's place on the one line that is the remainder, side by side against the trailing edge, with the digits lined up with the fields. With no figure yet, "the rest" stands alone there.
- ⋯ has Make This the Rest and Remove Line. In the transaction sheet it has only Remove Line, because those amounts are all known.
- An amount is in the parent's direction. A typed minus reverses the line.
- VoiceOver: one group, "Grad loan, Loan principal, the rest, 300 dollars", with the ⋯ items as actions.

### `BeforeAfter`

`BeforeAfter("67.07", "44.71")` is a figure and what it becomes, with `ChangeArrow` between them. `isDate: true` is for a date, which takes the text font instead of `figures`.

- What it was is in `text-secondary`, and what it becomes is semibold in `text-primary`.
- The same value twice shows once, without the arrow.
- Neither side ever shortens or wraps. A row that can't fit its dates and amounts on one line stacks them, dates first.
- It has no words for VoiceOver, so its row reads the change as a sentence.

### `TransferPurposeSection`

The question Move money, the transaction sheet and Mark as Move Money ask when one side of a transfer is outside the budget: a `heading`, three radio rows, and a card with Envelope. `direction` picks the question, what a loan or debt means, and which envelopes are listed. `layouts.md` §24 has the rules for money in.

## Icon tile and picker

### `IconTile`

One tile for bills, paychecks, scheduled transactions, goals and accounts. It replaces `AccountTile` and the goal and bill glyphs.

| Size | Side | Radius | Where |
|---|---|---|---|
| large | 40 | `radius-control` | Pickers' preview, an editor's top row |
| regular | 24 | `radius-field` | Card heads, account and automation rows |
| small | 20 | `radius-field` | The calendar, menus, the sidebar |

| Content | Drawn |
|---|---|
| Symbol | SF Symbol at 0.56 of the side (0.46 for the bicycle, sofa and game controller, which are wide), `text-secondary` on `surface-selected`. A goal's symbol keeps its goal color on that color's wash |
| Emoji | 0.78 of the side, no ground |
| Image | Fills the tile, cropped to a square, `edge-grouped` hairline so a pale image has an edge |
| Bank logo | On `surface-paper` in both appearances, as today |
| None chosen | The first letter of the name at 0.42, semibold, on `surface-selected`. So a tile always shows something and the calendar never has a hole |

A tile never carries a state: paid, missed and paused are drawn beside it or at its corner by whoever uses it. It is decoration to VoiceOver, since the name is always next to it.

### `IconPicker`

A `medium` takeover, titled for the thing it belongs to.

```
┌────────────────────────── 560 ──────────────────────────────┐
│ [Icon for Rent]                                          ✕  │
├──────────────────────────────────────────────────────────────┤
│   ┌────┐  ┌──┐   Rent                                        │ preview at 40 and 24
│   │ 🏠 │  │🏠│   [ Use the Letter ]                          │ ghost
│   └────┘  └──┘                                               │
│            [ Symbol | Emoji | Image ]                        │ segmented (+ Logo for accounts)
│   [ 🔍 Search symbols                                     ]  │
│   ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐ ┌──┐          │ 40 tiles, 8 gap
│   └──┘ └──┘ └──┘ └──┘ └──┘ └──┘ └──┘ └──┘ └──┘ └──┘          │ scrolls, 280 tall
├──────────────────────────────────────────────────────────────┤
│                                     [ Cancel ]  [ Save ]     │
└──────────────────────────────────────────────────────────────┘
```

- **Symbol:** a bundled set in named groups (home, transport, food, health, services, giving, work). Ten 40 pt tiles a row with gaps of 8, which leaves room for a scroll bar that always shows. Bills put home and services first; goals put theirs first. Search matches words, not symbol names.
- **Emoji:** a field that takes one emoji, with a button that opens the system's picker, and a row of the last ten used.
- **Image:** a drop area 120 tall with Choose Image…, which also takes a paste. It is cropped to a square around its center, shrunk to 128 × 128 and kept in the budget under 128 KB. A picture that can't be read or is too large says so under the area.
- **Logo:** accounts only: the bundled banks, with their search.
- The current choice has a 2 pt `accent.ring` 2 pt outside. The preview changes at once; nothing saves until Save.
- Opens from the tile itself (a button on cards and in editors, "Change icon" to VoiceOver), from ⋯ and from the context menu. It is a dialog and not a popover because it holds a search, a grid and an upload.
- A new bill suggests a symbol from its name and category as it is typed, until the person picks one. The suggestion comes from a bundled word list, on the Mac.
- Keyboard: the grid is one stop and the arrows move the choice in it, ⌘Return saves, ⌘V pastes an image on any tab and switches to Image. VoiceOver reads each symbol's word.
- Stored inside the budget. An Actual export carries it in Veritas's own table, which Actual ignores, so it comes back on import.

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
- Symbol in the tone's `ink`, message in `text-primary` body, at most two lines; one `small` `.secondary` action; a `small` `.icon` × on every notice. `dismiss` is a required argument, so a notice that can't be dismissed doesn't compile. `NoticeDismissals` keeps what was hidden, by notice id and message (`layouts.md` §9).
- `NoticeStack` shows at most two, ordered danger, warning, what the person just did (`isJustDone`), action, info, success. The window's notices and its page's share that count: `sharesNotices(_:)` puts the window's above the page and tells each stack about the other.
- Folds in with `settle`, content fading in over the second half; folds out with `exit`. Announced once to VoiceOver.
- Increase Contrast: `edge` border in `ink`, symbol in `ink-strong`.
- Mode bars (reconcile, find) are not notices. They keep a full-width strip on `accent.soft` with a hairline under it.

## Takeover dialogs

`.takeover(isPresented:, size: .small) { TakeoverDialog("Move money") { body } footer: { buttons } }` and `.takeoverConfirm(...)` for confirmations. Mounted once on the window (as Settings is today), so the blur covers the sidebar and page together. Replaces every `.sheet`, `.alert` and `.confirmationDialog` that Veritas draws.

A confirm's actions take their look from their role: Cancel is secondary, a destructive action is prominent red, and anything else is primary. The last action takes Return. A confirm has one primary, so mark any other action `.confirmSecondary()` (Open Anyway beside Open Read-Only). `ComponentEnforcementTests` fails a confirm with two.

| Size | Width | Height |
|---|---|---|
| `.confirm` | 400 | Hugs, max window − 48 |
| `.small` | 440 | Hugs, max window − 48 |
| `.medium` | 560 | Hugs, max window − 48 |
| `.large` | 800 | 540, shrinks to window − 48 |

- Backdrop: the window content blurs by `blur-scrim` (8) under a `surface-scrim` layer. Reduce Transparency: no blur, `surface-scrim-opaque`.
- Card: `surface-raised`, `radius-dialog`, `edge-grouped` hairline, `shadow-dialog`.
- Title row 56: `text-title` semibold, leading `space-5`; a long title takes a second line and the row grows; × as an `.icon` button, 28, trailing `space-4`.
- Body padded `space-5`, scrolls when taller than the space left. In `.large` it takes all of that space even when it's short, so the title stays at the top of the card and the footer at the bottom.
- Footer 64: buttons trailing, `space-3` apart, Cancel before the primary, `large` size. Its top hairline shows only while the body scrolls under it.
- Motion: `overlay` for scrim, blur and card; the card rises 8 pt. Reduce Motion: a 150 ms fade.
- Keys: Esc closes, Return triggers the primary, focus starts on the first field and returns to the page on close. The page is disabled and hidden from VoiceOver while covered.
- A warning or a refusal can be below what a small window shows. `.revealsInDialog("moveMoney.countedTwice")` scrolls to it when it first appears, over `fast`, leaves `space-3` below it, and doesn't scroll again when its words change. While someone types, it goes only as far as leaves their field in view.
- A long list with nothing in it to focus takes `scrollsWithKeys: true`. The arrows, Page Up, Page Down, Home and End scroll it, and its scroll bar shows as it opens.
- The press that opens a dialog never answers it. A default button that saves something people should read first asks `OpeningPress` before it acts, so a held or second Return, or a double-click's second click, does nothing. The same goes for a warning or an answer that appears in a dialog that's already open: `shownAgain()` when it does. A confirm that can open again with new figures takes `ignoresOpeningPress: true`.
- Save goes ahead only for the lines that were on screen when it was pressed. A dialog that warns has a model with `linesToRead`, reads it with `.readsBeforeSaving(model.linesToRead, $press)`, and passes `press.lines()` to the save. The save goes through `workspace.checked`, which checks what's typed as Save is pressed, and again when the draft or the budget changed during the check, so it never stops without a reason. When that finds something the person hasn't read, nothing is saved, the line shows, and VoiceOver says it. That goes for a line that isn't a warning too, such as "This pays off the loan". Give every one of these lines `.revealsInDialog`, because one below the fold hasn't been read.
- Anything we filled in that the save writes has to have been on screen too, whether it's an amount, an envelope, an account or a date. The model gives it to `linesToRead` as a note, for as long as the person leaves it. What they typed or picked needs none, and a list or a plan is compared whole. Compare what the core keeps in no order without its order. Reading again never replaces what the person typed.
- The check ends after five tries that were overtaken. Then nothing is saved, and an alert says so.
- Save waits for one kind of line: what the amounts typed leave over, such as a loan's principal or what a split's other rows leave (`isLeftOver` on the note). It goes ahead when that's the only thing that is new and the budget is the one the figures on screen came from. A model that has one gives `linesToRead` its `form`, which is everything the person typed or picked. A `form` that changes during the wait stops the save. What we filled in is never part of it.
- Save is gray only when the reason is already on screen, when there's nothing to save, or when nobody can save yet: a read-only budget, a form still loading, a save in progress. Otherwise it stays on, and a press names the first thing missing, from the top of the form (`LinesToRead.missing`). Nothing is said before that press, so a dialog that just opened asks for nothing. A menu that must be answered starts on "Choose an envelope", never on "Uncategorized", which is an answer.
- A press that saves nothing says so. The dialog shows `SaveWords.stopped` as a `WarningLine` over its footer, outside the part that scrolls, and VoiceOver says it after what's new. A popover puts `SaveStopLine` over its buttons. The line goes when what's on the form changes or Save is pressed again, and it isn't shown when the dialog already says why. When the form still needs something, `LinesToRead.missing` says what in place of asking for another press.
- Save with `$press.save(…)` and a `SaveButton`. A second press during the save does nothing. After 250 ms the button is disabled and shows a small spinner where its title was.
- Leaving takes the press back until it writes: Cancel, ×, Esc, a click outside and `closeTop`. While it writes the dialog stays, and then closes by itself. If they tried to leave meanwhile (`press.triedToLeave`), nothing opens after it. A popover asks `press.mayLeave()` in its Cancel.
- Stacking: a dialog opened from a dialog replaces it. A confirm stacks over its dialog with a second scrim, no second blur.
- A loading dialog opens at its final minimum size with `ScreenState` centered, so its height never jumps.

Confirm: no title row and no ×. Title as a question in `text-title` semibold, one sentence of consequence in `text-secondary`, then Cancel and the confirming button, padding `space-5`. A message taller than the space left, such as a long export review, scrolls over a hairline and the buttons stay put. A confirm may have one switch, for a choice that goes with the question (`ConfirmOption`). It sits above the buttons and stays put with them. When it changes what the message says, the card is sized for the taller of the two messages, so flipping it never moves the buttons. Irreversible: `.destructiveProminent` confirm, Cancel takes Return. Undoable: the confirm takes Return.

### Tone

`.takeoverConfirm(tone: .warning, facts: [ … ])` and `TakeoverDialog(tone:)`. `nil` is today's dialog.

```
┌──────────────────────── 440 ────────────────────────┐
│ ▓ ⚠  Title as a question, up to two lines         ▓ │ wash, padding 24 × 16
├──────────────────────────────────────────────────────┤ edge hairline
│ One or two sentences of consequence.                 │ text-primary
│                                                      │
│ 👁  What it can see                                   │ facts: up to three
│ 🏢  Who else may receive it                           │ symbol 15, text-secondary
│ ✓   What still needs your approval                   │ 12 between
│                                                      │
│                       [ Cancel ]  [ Confirming verb ] │
└──────────────────────────────────────────────────────┘
```

- The band: the tone's `wash`, full width, clipped to `radius-dialog`, tone `edge` hairline below. Symbol 20 in `ink`, 12 before the title, aligned to its first line. Title `text-title` semibold, `text-primary`.
- The body stays on `surface-raised`. Buttons keep their usual kinds; a warning's primary is the accent, never yellow.
- Facts are rows with a symbol, for consequences someone should weigh one by one. Three at most, one or two lines each. They are not links or checkboxes.
- `confirm` (400) without facts, `small` (440) with them. A toned `TakeoverDialog` puts the band in the title row's place and keeps its ×.
- Dark mode uses the same slots. Increase Contrast: the hairline becomes `ink`, the symbol `ink-strong`. Reduce Transparency: nothing changes, since the band is opaque.
- Motion is the dialog's own. The band never pulses, and no tone plays a sound.
- VoiceOver: the dialog's label starts with the tone's word (Warning, Error) and the title, then the body and facts as one list. Focus starts on the Return button.

The system keeps open and save panels, the quit-time prompt and permission prompts.

## Popovers

`.veritasPopover` anchored to the control that opened it, on solid `surface-raised` (a bare `.popover` is glass on macOS 26 and later, and `ComponentEnforcementTests` fails it), for a task tied to one thing with at most three fields and `size-popover` (320) wide or less: `NamePrompt`, the note editor, the emoji and color pickers, `WhatsThis`, the month range picker, cover overspending. Anything bigger is a takeover. A popover is never opened from another popover. An AppKit popover, such as the register's note, the tag color picker or the tag suggestions, comes from `NSPopover.raised { popover in … }`, which fills it to the edge and under the arrow; a bare `NSPopover()` fails the same test.

## Command palette

⌘K. A glass shell (`.glassEffect(.regular, in: .rect(cornerRadius: Radius.dialog))`), 640 wide, its top edge at 20% of the window's height, no scrim. The search field and the results both sit on solid `surface-raised` inside; the field row is 48, result rows 32, the selected row `accent.soft`. It indexes every menu command, every screen, account, envelope, goal and report by name.

## Empty states

`EmptyState("No bills or paychecks yet.", message: "…") { Button(…).buttonStyle(.primary) }`

- A blank coin (`BlankCoin`, 64, or 88 in a full window) that fades in with the words (`sheet`), a `text-heading` title (`text-headline` in full-window layouts), one sentence that says what fills the screen, at most two actions.
- A search that found nothing isn't an empty page, so it passes a `symbol`, which takes the coin's place in a soft accent circle.
- Each screen has one title. It never changes between visits (`system.md` §9).
- One emoji may end a title. It is drawn and not spoken (`interaction.md`, Emoji).
- Every page-level empty view uses this component, including Magic Money's and Reports'.

## Loading

`ScreenState(kind: .loading)`: nothing for 250 ms, then a spinner that fades in over `fast`. When we know what the wait is for, `line` says so in plain words: it fades in under the spinner after `delay-loading-line` and stays. Otherwise the spinner is alone. Every sheet and dialog that loads uses this, never a bare `ProgressView`.

With `isFullPage`, the wait drawing takes the spinner's place after `delay-loading-line`: `WaitRosette`, 72 pt, one closed line of seven turns and eighteen petals. The whole line is there at 18%, and the accent draws it as far as the work has gone. When the size isn't known, a short stretch of it travels round instead, so it never reads as an amount. With Reduce Motion that stretch isn't drawn, the rosette is still, and the plain spinner sits under it, beside the line when there is one. Pages use it through `.waits(_:)`, which also keeps a spinner up for its 400 ms with what loaded dim under it.

Every other wait goes through `busyGate`: nothing for 250 ms, then shown for at least 400 ms.

| Component | What it is |
|---|---|
| `WorkingMark` | The small spinner for fields, rows and card headers |
| `WhenBusy` | Content that appears only once a wait is noticeable |
| `BusyButton` | A button whose title gives way to a spinner |
| `ProgressBar` | Determinate progress on `track` |
| `.dimsWhileReloading` | After 400 ms, old figures dim to 55% with a spinner at the top. Never blank a figure |
| `WorkingStrip` | A long job at the bottom of the window, below |

### Working strip

```
┌──────────────────────────────────────────────────┐
│  Exporting Home Budget   ━━━━━━━━────    Cancel  │   36 tall, radius-section
└──────────────────────────────────────────────────┘
```

Shows a job that takes more than 400 ms: an export, a PDF, undo, redo, or deleting a budget..

- The undo toast's surface with a smaller shadow, so it doesn't darken a toast above it, at the bottom of the window under the middle of the page's column. It sits over dialogs, so a job can be cancelled while one is up. A dialog's tallest size leaves room for it.
- A spinner until the core has counted the work, then a 140 pt bar. The counts are rows from the core, or pages of a PDF. Never a guess.
- **Cancel** only where the work can stop and leave no file and no change. Undo, redo and delete have none.
- A saved file replaces it with "Saved {file}" and **Show in Finder**, for 6 s and for as long as the pointer is over it. This shows however quick the save was. One saved file at a time; jobs still running stack above each other.
- **With the undo toast:** the strip keeps the bottom and the toast stands `space-2` above it, moving with `settle`. The page's room under its last row covers both.
- **The seal** (`SealedPage`): after a statement, tax or Wrapped PDF is saved, the strip shows the first page, 56 by 73, and a blind seal comes down on it over `duration-seal`, with the budget's name round the dollar sign and the year under it. It is on screen only; the file never has it. A name over 22 characters is cut. With Reduce Motion the seal is already there.
- VoiceOver hears the start after 1.2 s, and the finish.

A `SearchField` with `isSearching` swaps its magnifier for a spinner. A confirm made with `waitingFor:` stays up until its work is done.

### When figures can't load

`ScreenState(kind: .failed(message, retry:, details:))`, for a page or a card.

```
                         ⚠   28, danger.ink on danger.wash circle 56
                What couldn't be shown              text-heading
        What happened, and that the budget is unchanged   body, text-secondary, max 440
                [ Try Again ]  [ Copy Details ]
                  primary        ghost
```

- **Page:** centered in the content area, in the place an empty state goes. The toolbar stays, so the person can leave, step the month or switch tabs. The summary goes too: a page either stands behind its figures or shows none.
- **Card** (a dashboard card, one Forecast chart): the symbol at 15 and the message on one line inside the card at its usual size, with a `ghost` Try Again. The rest of the page stands.
- **A later page of a register:** the card, two rows (63, which leaves the hairline under them) tall, where the first missing row on screen would be. It stands on the table's own `surface-field`, scrolls with the rows and stops under the header while more of them are missing. The rows around it stay. Nothing asks for the page again until Try Again or the register's next reload.
- The words come from the error (`content-writer` writes them) and say what happened without a code. Copy Details puts the technical text on the clipboard with no amounts, names or file paths in it.
- Try Again shows the spinner in the same spot after its 250 ms. If it fails the same way twice, a second line points to Check Budget for Problems….
- It is never used for "no data" (that is an empty state) or for damage to the file (that is a critical takeover, Takeover dialogs).
- Arrives with the `fast` cross-fade the content would have had. VoiceOver announces the title, and focus goes to Try Again.
- A debug menu item shows every error the app can draw, page and card, so they can be checked in both appearances.

## Sidebar rows

- System sidebar list; symbol in `text-secondary`, label in `text-primary`; the current row on neutral `surface-selected`.
- A count sits at the row's trailing edge, inside the current row's fill, only when something waits on the person.
- Section rows drag to reorder (`.onMove`), with a context menu: Move Up, Move Down, Hide from Sidebar. See `layouts.md` §8.
- The budget switcher's context menu starts with Rename…, which edits the name in place.

## Selectable lists

- Only the main sidebar uses `.listStyle(.sidebar)`. A `List` in a dialog or on a page is `.inset` with `.scrollContentBackground(.hidden)`, so its surface shows through, and its rows hide their separators.
- A selectable `List` or `Table` marks its current rows the way the sidebar does, and never relies on the system highlight. Every row carries `NoRowHighlight`, which turns off the highlight of the table the row is in, so a table SwiftUI builds again is turned off by its own new rows. A `List` row draws `CurrentRowFill`; a `Table` draws `TableRowFill` from its first column, across the whole row less 10 pt at each end, taking the row's width from the table so a scroll bar is allowed for. Several rows can be selected at once, and each takes the fill (`SelectedListRowTests`). A selectable table has no stripes (`.alternatingRowBackgrounds(.disabled)`): they sit too close to the fill. The statement packet's pages, Open Budget's list and the payees table do this.
- Rows keep their own ink. On `surface-raised`, a dialog's own surface, a selected row's words are `text-primary`: `text-secondary`, the money inks and the accent are under 4.5:1 there in dark. On `surface-grouped`, a card, `text-secondary` reads on the fill.

## Accent picker

Settings › Appearance. Sixteen swatches in two rows of eight, 28 circles, `space-3` apart, each showing its fill; the selected one has a 2 pt `accent.ring` 2 pt outside. The preset's name under the grid in body. The Custom swatch opens the system `ColorPicker` (no opacity) and shows the derived fill and ink as a real `.primary` button, a `.ghost` button and a link, in light and dark side by side. Hovering a swatch previews the window in it.

## App icon picker

Settings › Appearance, under the accent picker. Icons sit in named categories, each a small heading over a grid of 40 pt tiles. 

```
│ App icon                                                          │ body, the row's title
│ [The Dock shows this icon while Veritas is open…]                 │ caption
│                                                                   │ 16
│ Veritas                                                           │ caption, text-secondary
│ ▢ ▢                                                               │ 40 tiles, 12 apart
│                                                                   │ 16
│ Pictures                                                          │
│ ▢ ▢ ▢ ▢ ▢                                                         │
│                                                                   │
│ Coins                                                             │
│ ▢ ▢ ▢ ▢ ▢ ▢                                                       │
│                                                                   │
│ Bank notes                                                        │
│ ▢ ▢ ▢ ▢ ▢ ▢ ▢ ▢                                                   │ wraps at the pane's width
│ ▢ ▢ ▢ ▢ ▢                                                         │
│                                                                   │ 24
│ [Name of the chosen icon]                                         │ body
│ [What it is based on]                                             │ caption, bank notes only
```

| Category | Icons, in order | What belongs here |
|---|---|---|
| **Veritas** | Standard, Match accent | The mark by itself. Standard is always the first tile |
| **Pictures** | Ledger, Envelope, Receipt, Night deposit, Pixel | A scene or an object with the coin in it. New one-off ideas go here |
| **Coins** | Penny, Nickel, Dime, Quarter, Half dollar, Golden dollar | One coin on a plain ground, by value |
| **Bank notes** | $1, $10, $20, $100, €50, €10 of the next series, £20, 10 Fr, 50 Fr, ¥1,000, ¥10,000, ₹500, Australian $50 | The notes below: by currency, then by value. A currency's notes stay together |

- **Headings** are `text-caption` in `text-secondary`, sentence case, `space-2` over their tiles and `space-4` under the tiles above. They carry the header trait. No count, no line, no box: the space does it.
- **The grid** is adaptive: 44 pt cells (the tile and room for its ring) with gaps of `space-3`, leading aligned, as many as fit. At the pane's 468 that is eight across. A row is never stretched to fill and tiles never shrink.
- **Selected:** a 2 pt `focus-ring` ring 2 pt outside the squircle, as today. One choice across all categories.
- **The name line** shows the hovered or focused icon, otherwise the chosen one. Bank notes get a second caption line that says what the icon is based on, and for the next euro series that it isn't a note yet. The line keeps its height when it is empty, so nothing below moves.
- **Tiles** show the form the Dock would, light or dark, following the system's appearance and not Veritas's. Hovering previews nothing on the Dock.
- **Keyboard:** the whole picker is one Tab stop and opens on the chosen icon. ← and → move through every icon in order and cross from one category to the next. ↑ and ↓ go to the nearest tile in the row above or below, across headings. Home and End go to the first and last icon. Moving only moves focus; Space or Return chooses, because choosing changes the Dock. The focus ring is the system's, outside the selection ring.
- **VoiceOver:** the picker is a group named "App icon". Each category is a group named by its heading, so the rotor's headings jump between them. A tile reads its name, "selected" when it is, and its place in its category ("3 of 13"). A note's description follows as its hint.
- **Search:** Settings' search finds each category by its name and by the words for what is in it (swan, kingfisher, yen, coin). A result scrolls to the category and not only to the picker.
- **Increase Contrast** gives each tile a hairline in `edge-control`, since several notes are pale at the edge.
- **As it grows:** a new icon joins the category whose rule it fits, in that category's order. A category needs at least two icons to exist. Over 24 icons in one category, it shows its first three rows and a `ghost` "Show All 31"; the chosen icon always shows. Over about 60 in all, the picker moves into a `medium` takeover like `IconPicker`, with a search field, and Settings keeps the chosen icon and a Change… button. None of that is needed now.
- **In code:** `AppIconChoice.rows` becomes `AppIconCategory`, an enum whose cases each list their icons, so a test can check that every choice is in exactly one category.

### Bank note icons

Thirteen notes. Each has its own layout, colors and motif, and the coin carries that currency's symbol. By day an icon is the note; in dark mode it is the same note under a UV lamp. `design/mockups/bank-notes.html` is the spec for geometry and color, light and dark, at 128, 40, 32 and 16. `?large` draws them at 300 and `?covered` leaves the numerals off. What each real note does, the sources and the reproduction rules are in `design/bank-notes.md`.

| id | Layout and motif | Coin: center, size, symbol | What glows in the dark form |
|---|---|---|---|
| `note-dollar-1` | Gray-green, an engraved frame with a badge in each corner, a black oval, laurel | 512 500, 472, $ | Nothing on the note does. The lamp lights the engraving |
| `note-dollar-10` | Peach and straw rays, a red torch, dark bars top and bottom | 596 530, 548, $ | An orange thread, right |
| `note-dollar-20` | Green edges, a peach center, a blue wing, dark bars | 590 546, 588, $ | A green thread, left |
| `note-dollar-100` | Blue-gray, a woven blue ribbon, a quill in a copper inkwell | 320 512, 470, $ | A pink thread, left |
| `note-euro-50` | An orange wall of diamond tiles, a stone arch with five stars, the coin as the sun over a domed town and a river | 566 520, 420, € | Yellow stars, a green quarter circle, three-color fibers |
| `note-euro-rivers` | Red land, a pale river seen from above, a kingfisher diving at the ring its splash makes | 610 620, 470, € | Our guess: the ripples and the bird's back |
| `note-pound-20` | A tall ship at dusk in purple, the coin as a low sun on the water | 640 420, 500, £ | A second 20, checked in red and yellow-green |
| `note-franc-10` | Yellow over a blue column, a white cross, watch wheels, a hand with a baton, a white foot | 680 560, 500, Fr | A green globe, top right, and colored flecks |
| `note-franc-50` | Green, a dandelion clock with the coin as its heart, seeds blowing off, mountains, a white foot | 560 446, 470, Fr | A green globe, bottom right. The loose seeds are the flecks |
| `note-yen-1000` | Our own great wave in blue, a small Fuji, a pale round watermark | 632 470, 500, ¥ | Yellow-green lines in the wave, an orange sun |
| `note-yen-10000` | Brown engraving, a blue strip of blossoms, cherry blossom, a domed station | 600 484, 540, ¥ | Yellow-green engraving, orange blossoms |
| `note-rupee-500` | Stone gray, sweeping bands, octagon corners, a dashed thread, the Red Fort's skyline | 370 464, 556, ₹ | The thread in yellow, the numeral, fibers in two colors |
| `note-dollar-au-50` | Gold sky, a black swan on a teal lake, a branch of wattle | 640 440, 520, $ | A green swan, a red-pink branch |

- **The coin** is the brand mark's two rings with the symbol in the middle: an outer ring 5 wide and an inner ring 2 wide on the 64-unit grid. $ is the brand's own. €, £, ¥, ₹ and Fr are drawn to match it, with 4.8 stems and 3.3 crossbars. Only bank note icons change the symbol. Every other use of the mark keeps its $.
- **The dark form** has three parts. The paper is a deep version of the note's own color, pulled toward blue-violet the way a lamp does. One soft violet light falls from the top. Then only the things the table names glow. Ordinary ink stays dull, so the glow means something. Most real notes glow far less than this.
- **Glow without filters:** a shape is drawn four times, three wide ones at 10, 16 and 30% under the solid one. Threads are 22 wide so they survive at 32.
- **Contrast:** the coin's ink holds at least 5.4:1 on its face in light and 9.9:1 in dark.
- **At 40** the colors, the coin and one motif carry the icon. At 16 the coin's ring, the color and the brightest glow are left. Numerals are texture under 40.
- **Building them.** The builder redraws each in `tools/brand/build-brand.swift` beside `receipt()`, one function per note over shared `coin(symbol:)`, `numeral`, `lace`, `rosette`, `glow` and `fibres`. At most four layers: coin, numerals, motif and glow, then paper and pattern. No filters. An outlined numeral is two paths, a wide one under a plain one, since ictool may not honor `paint-order`, and the £20's checks are the numeral intersected with diamonds, not a clip. Everything is a path, with no font. The snow cap sits on each variant's own coin.
- **Never on them:** a face, a name, a word, a serial number, a signature, a seal, a coat of arms, a bank's logo or a flag. No tracing. No cluster of small rings, which copiers read as a mark of real money.
- Adding a note means its own layout, from its own research into the note, its UV and its issuer's rules. Never a recolor of one of these.

## Card face

`CardFace(design:strip:size:)`. Ryan asked for it (2026-12-26). One card from a person's wallet: art with a solid strip along the bottom that carries the words and the figure. `design/mockups/wallet.html` draws it, and `?show=states` puts every state on one page. The art is in `design/card-art.md`.

```
╭──────────────────────────────────────╮
│                                      │
│              the art                 │  856 × 540, corner = width × 0.0371
│                                      │
│                                      │
├──────────────────────────────────────┤  no line; the strip's color is the edge
│ [Corner Coffee]               18.40  │  body semibold / title semibold, Font.figures
│ [Last used Dec 24]             left  │  caption / caption
╰──────────────────────────────────────╯  strip 52, padding 14 sides, 7 bottom
```

- **Size:** as wide as its grid cell (240 at least), height follows from 856:540. The strip is `size-card-strip`, 52, at every width, so text never scales.
- **Colors:** the strip and its two text colors come with the design and its colorway (`CardTints`), in both appearances. A picture someone added gets `surface-grouped`, `text-primary` and `text-secondary`. Text never sits on art, so no picture can make a card unreadable. The art is clipped at the strip's top edge so it can't show at the rounded corners.
- **Edge:** `edge-grouped` hairline inside, `shadow-card` outside. Increase Contrast: the hairline is `edge-control`.
- **Leading:** the name on one line, cut at its end, with the full name as `help`. Under it one caption line.
- **Trailing:** the figure, never cut or shortened, with one caption word under it. It gets its width first. `1,234,567.89` is 148 wide at this size and leaves the name 85 at the narrowest real card (273, in a 1440 window).
- Both captions share a baseline.

What goes in the four places (WAL-2.1). Words are placeholders.

| Card | Caption under the name | Figure | Word under it |
|---|---|---|---|
| Gift | [Last used Dec 24], or [Added Dec 12] before the first purchase | What is left | [left] |
| Gift, below 0 | same | How much it is short, no minus | [short] |
| Transit, tracked | [As of Dec 22], the latest row | What is left | [left] |
| Transit, counted when loaded | [Counted when you load it] | none | none |
| Credit | •••• and the last four, or nothing | What is owed, no minus | [owed], [credit], or [nothing owed] with 0.00 |
| Debit | •••• and the last four, or nothing | The account's balance, signed as the sidebar has it | [in Checking] |
| Two faces on one account | Credit: [Shares a balance with Second Card], or [Shares a balance with 1 other card] when the names match or there are more. Debit: as above | The same figure on both | Debit: [shared in Checking] |
| Put away | [Used up Nov 8] | 0.00 | [left] |
| Date about to pass | `clock` and [Runs out Jan 31], in `warning.ink`. It replaces the caption from the first day of the month before | as above | as above |
| Date passed | `clock` and [Date passed Nov 30], in `warning.ink` | as above | as above |

- A gift or transit card never shows a digit of its number here, not even the last four (WAL-2.1). A face never shows a meter, a percentage, a limit or a due date.
- When a credit card shares its account, the shared line replaces the last four. The last four is in the card's details.

**States**

| State | Look |
|---|---|
| Hover | Rises 2 pt with a deeper shadow (`settle`), and a ⋯ button appears at the top trailing corner: 28 × 24, solid `surface-raised`, 8 in. Not glass: it sits on content |
| Pressed | Back down to rest (`press`) |
| Focused, or its menu is open | 2 pt `accent.ring`, 2 pt outside. The ring sits on the page and never on the art, so it reads with any design and any accent |
| Dragged | Rises as on hover; its slot stays open |
| Put away | The art at 35% saturation. The strip stays as it is, so contrast doesn't drop |
| Used up (`CardPunch`) | The picture drained to one ink, with SPENT punched through it. Below |
| Loading | The strip in its color with no words, `ground` above it |

**Used up:** a gift card with nothing left on it. Ryan chose both parts (2027-01-02), and they belong to this state alone.

- **Drained picture:** one ink in the card's own hue, chroma 0.05 at most. The picture's own light and dark are kept in a narrow range: OKLCH lightness 0.38 to 0.53 in light mode, 0.635 to 0.83 in dark. An added picture has no hue of its own, so it drains to a cool gray.
- **Punched word:** round holes across 72% of the card's width, centered on the art and clear of the strip. The holes show `surface-window`, with a shaded upper lip and a lit lower one. The word needs each of its letters in `PunchedWord.strokes`.
- **Contrast:** the holes are at least 4.5:1 against every part of the picture, for every design, colorway and added picture (`CardPunchTests`).
- A card that is used up and put away has both looks. VoiceOver skips the word, since the figure already says 0.00 left.

**Without the strip:** `CardFace(.art)` is the whole card with nothing on it: the register's header, the design picker's tiles, the empty page. Use it where the name and figure are right beside it.

**VoiceOver:** one button: name, kind, figure with its word, caption. "Corner Coffee, gift card, 18.40 left, last used December 24." The design is not read. The ⋯ menu's items are its actions.

### Card in the sidebar

A credit account and a card account show their card in place of the round-cornered tile: 22 × 14, corner 2, `edge-control` hairline, centered in the tile column. The shape alone says it's a card. It shows the art zoomed to the design's `focus`, since a whole card at this size is noise. A picture is centered and filled. The column is 22 wide for every account row, so names line up and nothing else in the row moves.

An account whose person has picked an icon, a bank logo or an image keeps it: what someone chose wins. The debit card's art never replaces its account's tile, because one account can have several cards.

## Card design picker

A `large` takeover, titled [Choose a design]. It is the app icon picker's idea at a bigger size: named categories, one choice across all of them.

```
┌──────────────────────────────── 800 × 540 ─────────────────────────────────┐
│ [Choose a design]                                                       ✕  │
├──────────── 264 ───────────┬───────────────────────────────────────────────┤
│ ╭────────── 216 ─────────╮ │ [ Search designs                            ] │ SearchField
│ │ the person's own card, │ │                                               │
│ │ name and figure on it  │ │ Transit                                       │ caption, text-secondary
│ ╰────────────────────────╯ │ ▭ ▭ ▭ ▭                                       │ four across, 12 apart
│ One more nickel            │ ▭ ▭ ▭ ▭                                       │
│ Daylight                   │ ▭                                             │
│ ◐ ◐ ◐                      │ Everyday                                      │
│ [ Use a Picture… ]         │ ▭ ▭ ▭ ▭                                       │ scrolls
├────────────────────────────┴───────────────────────────────────────────────┤
│                                           [ Cancel ]  [ Use This Design ]  │
└────────────────────────────────────────────────────────────────────────────┘
```

- The preview is the real card, so the person sees their own name and figure on it. Under it: the design's name in body semibold, the colorway in body `text-secondary`, and a 28 pt swatch per colorway, split down the diagonal into its `ground` and `main` inks and ringed like the accent picker's.
- **Tiles** are `CardFace(.art)`. The chosen one has the 2 pt ring, 2 pt outside. Picking a design keeps the colorway's place in the list when the new design has one there. Tiles show the first colorway.
- **Order:** the category that suits the kind comes first. Gift opens on Food and drink, credit on Credit, debit on Everyday, transit on Transit. The rest follow in catalogue order, and Patterns is always last. It scrolls to the chosen design.
- **Search** looks in each design's name, its category's name, its colorways' names and its search words in `card-words.md`. Split what was typed at the spaces. A design is found when every piece is the start of some word in those four, ignoring case and accents and treating a hyphen as a space. "phil tro" finds the Philadelphia trolley, and "ride" doesn't find "bride". Results keep the picker's order and their headings, and an empty heading goes. There is no ranking. When only a colorway's name matched, the tile still shows the first colorway. Nothing found: the `EmptyState` from Search field.
- **Keyboard:** search, tiles, colors, Use a Picture… and the footer are one Tab stop each. Arrows move among the tiles and across headings as in the app icon picker. Moving only moves focus; Space chooses; Return is the footer's primary.
- **VoiceOver:** each category is a group. A tile reads its name, then its day sentence from `card-words.md` in both appearances, then "selected" and its place in its category.
- In the smallest window it is 512 tall and still 800 wide, so tiles stay four across.

### Use a picture

[Use a Picture…] opens the system's file picker. A drop or ⌘V anywhere in the picker does the same. Then a `medium` takeover replaces it, titled [Place your picture].

- A 300 tall stage with the picture filling it, dimmed outside the card. The card is 380 wide, with the real strip, name and figure over it, so what the strip covers is plain to see.
- Drag to move, pinch or the slider to zoom (100% to 400%), a `small` [Center] button. Arrow keys move the picture 1, ⇧ arrows 10, + and − zoom. The picture always covers the card, so no gap can be made. Double-click centers.
- It opens zoomed to fill the part above the strip, centered there.
- Saved as the crop alone, 1284 × 810 at most, JPEG, under 400 KB, in the budget, with location and camera data left out. The original is not kept. Editing it later starts from the crop.
- An unreadable or tiny picture (under 428 wide) says so in the picker, under the button, and nothing changes.
- [Use Picture] goes back to the picker with it chosen, where it leads the list as its own tile. Cancel goes back with nothing changed.

## Private details

`PrivateRow("Number")`. The two rows on a gift or transit card that need the budget's card password. Nothing else in the app uses it.

- A label, eight dots, [Show], [Copy]. Always eight dots, so the row doesn't give away the length. No row when nothing is saved; the card's ⋯ has [Edit Card…].
- **Show** swaps the dots for the digits (`fast`), in groups of four, tabular, and turns into [Hide]. The digits can't be selected, because ⌘C would make a plain copy that never clears and can reach other devices. A long number wraps under its label at the smallest size and is never cut.
- **Copy** doesn't show anything. The toast says what was copied and never the digits. The pasteboard item is marked concealed and for this Mac only, and is cleared after 60 seconds if it is still ours.
- Either one asks for the password when the budget's cards are locked, then does what was asked.
- **They stay unlocked** for five minutes after the last use, and lock at once when the budget closes, the Mac sleeps or the screen locks. Leaving the card hides its digits right away. While unlocked, ⋯ has [Lock Card Details].
- Digits are never in a window title, `help`, a menu, undo's name, a log or a screenshot fixture.
- VoiceOver: "Number, hidden", then the digits one at a time once shown. Showing announces "shown", not the number.

## More menus

`MoreMenu(identifier: "budget.more") { Button(…) … }`: the `…` (ellipsis.circle) menu that holds a screen's or a row's less common actions. Advanced actions go below a `Divider()` at the end. Every row with a context menu also shows a `…` on hover with the same items, so no action is right-click only. Every action a menu holds stays reachable from the menu bar or ⌘K. In the toolbar it takes the toolbar's glass; in a row of glass buttons on a page, such as Connect's, it passes `isGlass: true` to match them.

## More Options

`MoreOptions(identifier: "whatIf.more", isExpanded: $showsMore) { … }`: a collapsed block for controls most people never change, in dialogs and settings. It opens with `settle`, closes with `leave` and remembers nothing; it starts closed. Its chevron lines up with the text above it. `trailing:` puts a card's own actions on the same row, as a suggestion's footer does.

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

## Chart legends

`ChartLegendRow` names a chart's lines and bars on one row when they fit, and in a column when they don't. Each `LegendSwatch` is a 10 pt bar or a 16 pt stroke. A stroke takes the dash pattern of the line it names, from the same constant the chart draws with (`ChartDash`, or `ForecastColors.dash` on Forecast), so the two can't drift apart. Two lines on one chart never differ by colour alone: one of them gets a dash.

`ReportLegend` is the column beside the chart on a full page: a custom report's groups, or a stacked Net worth card's accounts, each with its colour dot. On a custom report card it's a grid read across, in ring order for a donut and top of the stack first for a stack, with every column as wide as the widest name needs, its dot and gap included, and at least 88 pt, 16 pt between columns, 8 pt between rows and each row one caption line tall. The card's grid never scrolls and never cuts a name: it shows whole or not at all, and a name wider than the card leaves it out. The page's column and the stacked Net worth card don't change.

A donut slice under 2% of the total draws with no gap between slices (`angularInset` 0), and every other slice keeps 1 pt. A tiny slice is never widened, and a group at zero draws nothing.

### With Differentiate Without Color on

Views read the setting through `@WithoutColor`, which a test or screenshot overrides with `.environment(\.withoutColorOverride, true)`. With the setting off, nothing changes. With it on:

- Bars that sit side by side take a `BarFill`: expenses are `chartExpenseSoft` inside a `chartEdge` outline, and Overspending is the `DrainBar` hatch inside an edge. The legend's `BarSwatch` draws the same fill.
- Stacked bars get a 1 pt gap between segments (`StackGap`), stacked areas a 1 pt line, and the legend lists them top of the stack first.
- Lines take `ForecastLineStyle.dash`.
- A custom report card spends its room by `CardChartRoom`, decided from the room it really has, not its columns and rows. The chart keeps 88 pt first: a donut's ring, or any other chart's whole height with its axis labels. Donut names come next, then the legend, each only from room beyond that, with half a point of tolerance. With room for neither, the card's size and layout match the setting off, but lines keep their dashes and stacks their gaps.
- On a card, the room for a donut's names is all or none, though a single slice can still go without a name by the placing rules below. Each side's margin is the widest name plus 8 pt, the same on both sides, measuring only the slices whose outer arc is 16 pt on the largest ring the room allows. A name is at most 72 pt and then truncates, so a margin is at most 80 pt. If those margins and 8 pt above and below would leave a ring under 88 pt, the card draws no names and none of that padding.
- The card's legend shows only if every group fits and the chart still keeps 88 pt after the legend and its 8 pt gap, with a named donut's 16 pt of padding too. A donut whose slices are all named at its size without a legend gets no legend.
- Donut slices are named by `DonutLabels`. On the page the plot is padded 112 pt each side and 8 pt top and bottom. Only a slice whose outer arc is at least 16 pt gets a name. The name's middle sits level with its slice's middle, on that slice's side, 4 pt off the ring. Names are placed largest first, ties in legend order. A name faces its slice when the point of its line box nearest the ring's center falls within its slice's angle. One that would overlap a placed name, leave the chart or not face its slice moves by the least that clears all three, trying every half point up to 8 pt either way, nearest first, and the exact heights that clear a neighbour or an edge. If nothing within 8 pt works, the name is left out, and a placed name never moves. A slice without a name keeps it in the legend.
- A balance or net worth chart that crosses zero draws the zero line.
- A selected or highlighted row gets the goal card's 2 pt `focusRing` outline (`selectionOutline`).

## Depth

Screens show what the median person touches day to day. Everything else is one click deeper, never removed, and never only behind a right-click:
- screen-level occasional actions in the toolbar's `MoreMenu`;
- row-level occasional actions in the row's hover `…` and its context menu, which hold the same items;
- rarely changed fields in dialogs in `MoreOptions`.
