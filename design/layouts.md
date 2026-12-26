# Layouts

Wireframes and measurements for the screens `system.md` changes. Reference window: 1280×800, the default size, with the toolbar at 52 and the sidebar at 252, so a page gets 1028×748. The minimum window is 927×560, the narrowest a window holds with the sidebar at 252 beside the one-month Budget page: a window asked for 910 grows to 927 and one at 927 stays, measured on macOS 27.3 (2026-12-21). Every page fits the 674 left beside the sidebar (PageMinimumWidthTests); each layout says what happens there.

Measurements are in points. Every number is a token from `tokens.css` unless marked "fixed".

## 1. Takeover dialogs

All four sizes share the scrim, blur, card and anatomy in `system.md` §5. The card is centered in the window and keeps `space-5` (24) from every edge, so a dialog never touches the window frame.

### Large (800 × 540): Settings, CSV and YNAB import, rules editor, bill editor, statement packet

```
┌──────────────────────────────────────────── window, blurred + scrim ──┐
│                                                                        │
│     ┌──────────────┬─────────────────────────────────────────────┐    │
│     │ 🔍 Search    │ Appearance                                ✕ │ 56 │
│     │──────────────├─────────────────────────────────────────────┤    │
│     │ Appearance   │                                             │    │
│     │ Sidebar      │  body, padded 24                            │    │
│     │ Budget screen│                                             │    │
│     │ …            │                                             │    │
│     │ Magic Money  │                                             │    │
│     │              │                                             │    │
│     │              │                                             │    │
│     │   252        │                     524                     │    │
│     └──────────────┴─────────────────────────────────────────────┘    │
│                          800 × 540, radius 20                          │
└────────────────────────────────────────────────────────────────────────┘
```

- Left list 252 (`size-sidebar`), rows 32, `surface-selected` on the current one.
- A large dialog with a footer (CSV mapping) puts it under the right pane only.
- At the 927×560 minimum the card is 800×512 and the body scrolls.

### Medium (560 wide): add or edit a transaction, import review, Set Up an AI app, CSV mappings

```
        ┌────────────────────────────────────────────────────┐
        │ Review the import                                ✕ │ 56
        ├────────────────────────────────────────────────────┤
        │                                                    │
        │  214 transactions from Chase checking.ofx          │
        │  ┌──────────────────────────────────────────────┐  │
        │  │ table on surface-grouped, radius 12           │  │
        │  │ rows 32                                       │  │
        │  └──────────────────────────────────────────────┘  │
        │                                                    │
        ├──────────────────────────────── hairline if scroll ┤
        │                         [ Cancel ] [ Import 214 ]  │ 64
        └────────────────────────────────────────────────────┘
                          560 wide, height hugs
```

### Small (440 wide): move money, close goal, add account, retarget a goal

```
            ┌──────────────────────────────────────┐
            │ Move money                         ✕ │ 56
            ├──────────────────────────────────────┤
            │  From      [ Checking          ▾ ]   │
            │  To        [ Savings           ▾ ]   │  rows 28 + 12 gap
            │  Amount    [            250.00 ]     │  label column 88
            │  Date      [ Dec 20, 2026      ▾ ]   │
            ├──────────────────────────────────────┤
            │            [ Cancel ] [ Move Money ] │ 64
            └──────────────────────────────────────┘
```

### Confirm (400 wide)

```
              ┌──────────────────────────────────┐
              │                                  │
              │  Delete "Groceries 2025"?        │ text-title, semibold
              │                                  │
              │  Its 1,204 transactions go too.  │ body, text-secondary
              │  This can't be undone.           │
              │                                  │
              │        [ Cancel ]  [ Delete ]    │ large buttons
              └──────────────────────────────────┘
                padding 24, gap 12, no ✕, no symbol
```

- Destructive and irreversible: Delete is `destructiveProminent`, Cancel takes Return.
- Destructive and undoable: Delete takes Return, and the action lands in Edit › Undo.
- A confirm opened over a dialog stacks over it with a second scrim, no second blur.

## 2. Onboarding, full window

The conversation replaces the window's content, sidebar and toolbar included. Two panes: the question on the left, a live preview of the budget being built on the right. The preview is drawn with the real components (sidebar rows, envelope rows, To Budget card) from the in-progress answers. It is never a screenshot and never takes clicks.

Copy speaks to the person in the second person or as plain instructions ("Name your budget"). Veritas never says "I".

```
┌──────────────────────────── 1280 × 800 ─────────────────────────────────────┐
│ ● ● ●                                                                    ✕  │ glass ✕, 28
│ ━━━━━━━━━━━━━━━━━━━━━━━━━━──────────                                        │ progress 3, left pane only
│                                  │                                          │
│  Name your budget                │   ┌────────────────────────────────────┐ │
│  28 semibold                     │   │ ┌─────────┐                        │ │
│                                  │   │ │ ◎ Veritas│  To Budget            │ │
│  It shows in the sidebar and     │   │ │ The Mull │  $2,400.00            │ │
│  in Finder. You can change it    │   │ │ ins budg │                        │ │
│  any time.                       │   │ │──────────│  Groceries   ▓▓▓▓░░    │ │
│  body, text-secondary            │   │ │ Budget   │  Rent        ▓▓▓▓▓▓    │ │
│                                  │   │ │ Checking │  Fun money   ░░░░░░    │ │
│  [ The Mullins budget         ]  │   │ │ Savings  │                        │ │
│  field, large (36)               │   │ └─────────┘                        │ │
│                                  │   │   preview: real components, 100%   │ │
│                                  │   │   surface-window, radius 12, edge  │ │
│                                  │   └────────────────────────────────────┘ │
│                                  │                                          │
│  [ Back ]            [ Continue ]│   right pane: 760, preview inset 32      │
│   secondary L    primary XL (44) │                                          │
│◀──────────── 520 ───────────────▶│◀──────────────────── 760 ───────────────▶│
└──────────────────────────────────────────────────────────────────────────────┘
```

Left pane:
- Width 520 (fixed), padding 48 sides, 32 top below the progress line, 48 bottom. The footer gets a hairline on top only while the step scrolls under it.
- The question in `text-headline` 28 semibold, max two lines. One sentence under it in `text-secondary`, max two lines.
- Controls start 32 below. Choice tiles: two columns, 206 wide each, 12 gap, 88 tall, `surface-grouped`, `radius-section`; the selected one takes a 2 pt `accent.ring` and `accent.soft`.
- Footer pinned to the bottom: Back (`secondary`, large) leading, Continue (`primary`, extraLarge) trailing. Return continues, Esc closes, ⌘[ goes back.

Right pane:
- Fills the rest (760 at 1280). `surface-window` darker step: the window color with `neutral.wash` over it, so the preview card reads as an object.
- Preview card inset 32, `radius-section`, `edge-grouped`, `shadow-card`. Its contents are cropped, not scaled, so text stays at real size.

What the preview shows per step:

| Step | Right pane |
|---|---|
| Hello | The coin lockup large on the brand surface with `.backgroundExtensionEffect()`, the only step with no preview card. December snow falls here when Snow is on |
| Coming from another app | An empty budget with the name placeholder |
| Have you budgeted before | Same |
| The lesson | The lesson itself: the $2,400 paycheck and five envelopes, dragged or clicked. The lesson moves from left to right; the left pane keeps the instructions |
| Name | The sidebar lockup shows the name as it is typed |
| Paycheck | To Budget fills with the paycheck figure |
| 401(k) and HSA | Income lines appear under To Budget |
| Accounts | Each account joins the preview sidebar with its balance |
| Starter envelopes | Rows appear and leave as tiles are picked |
| First assignment | The full budget. Assigning on the left drains bars on the right; reaching $0 plays All assigned in the preview |
| Import found | The imported budget as it will open: accounts, the latest month's envelopes |

Narrow windows: below 1100 wide the right pane hides and the left pane centers at 560 wide. The lesson then takes the whole window.

## 3. Wrapped, full-bleed

Each moment fills the window, over the sidebar, toolbar hidden. The brand surface runs edge to edge with `.backgroundExtensionEffect()`. The share card stays 540×675 for export; the on-screen moment is its own landscape layout.

```
┌──────────────────────────────── 1280 × 800, color-brand ─────────────────────┐
│ ━━━━━ ━━━━━ ━━━━━ ━━━━━ ─────  ─────  ─────  ─────     ( ◐  ⤴  ⎙  ✕ )        │ y 24
│   progress: 8 segments, 3 tall, 4 gap, inset 64            glass group      │
│                                                                              │
│                                                                              │
│   Groceries                              ┌──────────────────────────────┐   │
│   text-hero 96, bold, on-brand           │ ████████████████  Groceries  │   │
│                                          │ ██████████        Rent       │   │
│   took the largest share.                │ ███████           Dining     │   │
│   text-headline 28                       │ █████             Gas        │   │
│                                          │ ███               Utilities  │   │
│   23% of spending, January 1 to          │ ████████          Everything │   │
│   December 20.                           │                   else       │   │
│   body, text-on-brand-secondary          └──────────────────────────────┘   │
│◀────────────── cols 1 to 7 ─────────────▶ ◀──────── cols 8 to 12 ─────────▶ │
│                                                                              │
│   The Mullins budget · 2026                                     ( ‹ )  ( › ) │ glass, 44
└──────────────────────────────────────────────────────────────────────────────┘
          12-column grid, margins 64, gutters 24, figure block centered vertically
```

- Grid: 12 columns, margins 64 (`space-8`), gutters 24. At 1280 a column is 72.
- Figure block, columns 1 to 7. The figure in `text-hero` 96 bold Rounded when it is an amount or a year, and in `text-display` 40 semibold when it is a name, max two lines either way. The line under it in `text-headline` 28, the detail in body.
- Chart, columns 8 to 12 (424 at 1280), vertically centered, up to 420 tall. Labels are direct, never a legend.
- Top bar: progress segments on the left, the control group (Hide amounts, Share, Save as PDF, Close) on the right in a `GlassEffectContainer`, `.clear` glass over the brand surface.
- Bottom: budget name and year in caption on the left (the separator is a real middle dot because it joins two values on one line, not decoration), previous and next as large glass icon buttons on the right.
- December: Snow falls behind the figure block, never over it.

### The wall (last screen)

After the last moment, every moment returns as a tile on one screen, so the year reads at a glance and any moment reopens with a click.

```
┌──────────────────────────────────────────────────────────────────────────────┐
│   2026, all of it.                                    ( ◐  ⤴  ⎙  ✕ )         │
│   text-headline                                                              │
│  ┌───────────────┐ ┌───────────────┐ ┌───────────────┐ ┌───────────────┐    │
│  │ $84,210       │ │ Groceries     │ │ Trader Joe's  │ │ $6,400        │    │
│  │ came in.      │ │ largest share │ │ paid the most │ │ paid on debt  │    │
│  │ ▁▃▅▇          │ │ ████▌         │ │ ███▍          │ │ ██▊           │    │
│  └───────────────┘ └───────────────┘ └───────────────┘ └───────────────┘    │
│  ┌───────────────┐ ┌───────────────┐ ┌───────────────┐ ┌───────────────┐    │
│  │ ...           │ │ ...           │ │ ...           │ │ ...           │    │
│  └───────────────┘ └───────────────┘ └───────────────┘ └───────────────┘    │
│                                         [ Save as PDF ]  [ Share the year ]  │
└──────────────────────────────────────────────────────────────────────────────┘
       4 × 2 tiles at 1280: 270 × 230, gap 24, brand-deep fill, radius 12
```

- Tiles show only moments that exist; 5 to 8 tiles reflow to 4 columns, fewer center.
- Hide amounts applies to the tiles too.

### Reports › Wrapped (the archive page)

December's year is a full-width band at the top of the page: `color-brand` fill, `radius-section`, 240 tall, the year in `text-hero` on the left, "Through December 20." under it, Watch (`primary`, extraLarge) and Save as PDF on the right. Past years follow as a row of tiles, 220 × 160, year in `text-display`. No year label is ever formatted with a grouping separator ("2026", not "2,026").

## 4. Magic Money

One sidebar section for everything AI: Connect and Suggestions. Sidebar row "Magic Money", symbol `wand.and.stars`, with a `.badge(n)` when suggestions wait. Toolbar center: `ToolbarSegments`, Connect | Suggestions (183 wide). It opens on Suggestions when some wait, and on Connect otherwise.

There is no toolbar button for it on other screens. The sidebar's count already says when something waits, and the button took room from each page's own actions.

Wireframe words are placeholders for the content-writer.

### Connect

```
│   ┌──────────────────────────── 680 ─────────────────────────────┐   │
│   │ [Connect an AI app]                                   ( ●)   │   │ title 20, switch
│   │ [what it can do, one sentence]                               │   │
│   │ ──────────────────────────────────────────────────────────── │   │ once on:
│   │ 1  [Copy the setup]            [ Copy ]                      │   │ steps, numbered
│   │ 2  [Paste it into the app]                                   │   │ because they are
│   │ 3  [Ask it about your budget]                                │   │ a sequence
│   │ [When an app last read this budget]                          │   │
│   │ ▸ [What it can see]                                          │   │ MoreOptions
│   └──────────────────────────────────────────────────────────────┘   │
│                                                                 32   │
│   ┌──────────────────────────────────────────────────────────────┐   │
│   │ [Or copy a snapshot into any AI chat]                        │   │
│   │ [what the snapshot is]                                       │   │
│   │ Include   [ Last 12 months ▾ ]                               │   │
│   │ ▸ [What it includes]                                         │   │
│   │ [ Copy Snapshot and Instructions ]  [ Paste a Reply ]  ⋯     │   │
│   └──────────────────────────────────────────────────────────────┘   │
```

- Column 680, centered, two cards, `space-6` apart.
- Turning the switch on opens the consent takeover first (§12).
- One primary on the page: Copy Snapshot and Instructions while access is off, and the setup's Copy once it is on, when the snapshot's button becomes `secondary`.
- The choices about payees, notes and accounts sit in one `MoreOptions` per card. Its closed row says how many things are left out, so a hidden choice is never forgotten.
- Unavailable (read-only budget, no permission): the switch is disabled with the reason under it.
- Status is words, not dots.

### Suggestions

One reading column. The 280 list and detail column go: a list of headlines beside a detail pane meant two clicks for one decision.

```
│   [From Claude, 10 minutes ago]                  [ Dismiss All ]     │ section title 15
│   ┌──────────────────────────── 680 ─────────────────────────────┐   │
│   │ [Headline: what would change, one sentence]                  │   │ 15 semibold
│   │ [Claude's reason]: "[the AI's words]"                        │   │ body, secondary
│   │                                                              │   │
│   │ Dining out    Budgeted           350.00  →  412.80           │   │ body, 24 rows
│   │ Fun money     Budgeted           200.00  →  137.20           │   │
│   │ ⚠ [Fun money would be overspent by 12.00]                    │   │ warning.ink
│   │ ──────────────────────────────────────────────────────────── │   │
│   │ ▸ Details                          [ Dismiss ]  [ Approve ]  │   │ ghost, secondary
│   └──────────────────────────────────────────────────────────────┘   │
│                                                                 16   │
│   ┌ next suggestion ┐                                                │
│                                                                 32   │
│   ▸ Earlier  14                                                      │ collapsed lane
```

**The card's face** answers one question, "Is this a good change?", and holds only:

1. The headline: one sentence the core writes, naming the envelope or account, the figure and the month. `text-heading` semibold, up to two lines.
2. The AI's reason, introduced as the app's words and in quotation marks, two lines, with the rest under Details. Absent when the app gave none.
3. Up to two before → after rows, only for figures the change sets. Name leading, what it is, then the two figures in `Font.figures`, the after figure semibold and in its money state. Three or more changes show the first two in the core's order, then "and 3 more" as a `ghost` that opens Details.
4. A warning line when approving would overspend an envelope or budget more than there is: symbol, `warning.ink`, and the figure.
5. The footer: Details leading, Dismiss (`ghost`) and Approve (`secondary`) trailing. Approve isn't `primary` because a page of suggestions would have a page of primaries.

**Details** holds everything else, in this order: every figure the change touches (name, field, before, after), To Budget before and after, the rule or bill in full when the change makes one, the category's kind when it changes, the past-month note, what the core couldn't check, and the full reason. Which facts must show, and the wording around them, is Fred's (`docs/finance/proposals.md`); where his spec puts one on the face, the face wins.

| State | What changes |
|---|---|
| Ready | As drawn |
| Warning | The warning line. The card stays plain |
| Needs a choice | An amount or envelope the app left open: a field in the row, focused by Approve if it's empty. Approve is disabled only while a choice is missing |
| Stale | The figures moved since it was made. `warning` toned card, a line that says so, and each row shows three columns: what the app saw, now, after. The button reads "Apply Anyway"; the first click asks for a second in place ("Apply to today's figures?"), and there is no Return key for it |
| Can't apply | The envelope is gone, or the budget is read-only. The reason in the warning line's place, Dismiss only |
| Working | Buttons disabled, a small spinner in Approve's place after 250 ms |
| Approved or dismissed | The card folds away (`exit`), the next one moves up (`settle`), and the undo toast shows. It joins Earlier |
| Large (more than 20 changes) | The face as above with the count in the headline; Details lists them in a scrolling block 320 tall |

- A batch is one section, newest first. Dismiss All needs a confirm; there is no Approve All, since each one is a decision.
- Approve applies one card's changes as one undoable step.
- Earlier shows each past suggestion as a row: headline, outcome in words, date. A row opens its Details in place.
- Empty: an `EmptyState` whose one button goes to Connect.
- Details starts open for experienced people and keeps each person's choice (`system.md` §15).
- Light and dark: `surface-grouped` cards; the stale card uses `warning.wash`, where `text-secondary` and `warning.ink` hold 4.5:1.
- Keyboard: ↑ / ↓ move between cards, Space opens Details, ⌘Return approves the focused card, ⌘⌫ dismisses it. Focus moves to the next card after either.
- VoiceOver: a card is a group named by its headline. Order: headline, reason (starting with the app's name), changes ("Dining out, budgeted, from 350 to 412.80"), warning, buttons. Custom actions Approve, Dismiss and Show Details.
- At 674 wide the column is 626; amounts of `1,234,567.89` still fit both columns, since each needs 100 at body size.

## 5. Multi-month budget

As many months as fit, side by side, like Actual. Toolbar: the month stepper, then a month-count menu button: "3 Months ▾" with Auto, 1, 2, 3, 4, 5, 6.

```
┌─ sidebar ─┬───────────────────────────── page 1028 ─────────────────────────────┐
│           │ ‹ Oct to Dec 2026 ›                             [ + Add Transaction ]│
│           ├───────────────┬──────────────────┬──────────────────┬───────────────┤
│           │ 3 Months ▾    │ October          │ November         │ December      │ sticky,
│           │               │ To Budget  0.00 ✓│ To Budget 12.00  │ To Budget 412 │ hard edge
│           │               │ Budg Spent Avail │ Budg Spent Avail │ Budg Spent Av │ 64
│           ├───────────────┼──────────────────┼──────────────────┼───────────────┤
│           │ ▾ Bills       │  1,980 1,980   0 │  1,980 1,900  80 │  1,980   0 1,9│
│           │   Rent        │  1,650 1,650   0 │  1,650 1,650   0 │  1,650   0 1,6│ rows 32
│           │   Phone       │     80    80   0 │     80    80   0 │     80   0    │
│           │ ▾ Everyday    │                  │                  │               │
│           │   Groceries   │    600   612 −12 │    600   540  60 │    600  88 512│
│           │               │ ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔ │ ▔▔▔▔▔▔▔▔▔▔▔▔▔    │ ▔▔▔▔▔▔▔▔▔▔▔▔▔▔│ bar 3
│           │◀──── 220 ────▶│◀────── 252 ─────▶│◀────── 252 ─────▶│◀───── 252 ───▶│
└───────────┴───────────────┴──────────────────┴──────────────────┴───────────────┘
```

- Envelope column 220, pinned. Month columns 252 minimum, sharing the rest evenly. Page gutters 24.
- The month count menu sits in the corner over the envelope names, and in View › Months. One month chosen in a window wide enough for more shows it above the table. Auto shows as many months as fit, up to 6. A chosen number stays fixed. A count that doesn't fit at the current width is disabled in the menu, with help "Make the window wider to show 5 months".
- At 1280: 3 months. At 1680: 4. Six months need a 2032-wide window.
- One month (below 772 of page width, where two don't fit) keeps today's single-month layout with the To Budget hero card and drain bars.
- Month header, 64, sticky, with a hairline under it: month name in `text-heading` semibold (the current month in `accent.ink`), To Budget for that month in its money color with its state icon, and the three column heads in caption. The focused month, where the keyboard and the toolbar act, has an `accent.soft` header.
- Each month cell: Budgeted (editable), Spent, Available in `Font.figures` body, Available in its money color with the state icon. The three split the cell 30/30/40, `space-4` apart as in the one-month budget, and never shrink. The drain bar runs under the row, inset like the figures, 3 tall.
- Keys: ←/→ move the selected cell between months, ↑/↓ between envelopes, Return or a digit edits Budgeted. ⌘←/⌘→ shift the whole range one month. Figures cross-fade; columns never slide.
- Dense applies to every month: rows 24.

## 6. Combined registers: On budget and Off budget

Same header as a single account's register: balance summary, then the balance graph over the date filter, then the table.

```
│  On budget                                      [ Last 12 months ▾ ]         │
│  $18,402.16  across 4 accounts       cleared 18,110.40   uncleared 291.76   │
│  ┌────────────────────────────────────────────────────────────────────────┐  │
│  │      ╱╲    ╱╲___╱‾‾╲                                                    │  │ 120
│  │ ___╱  ╲__╱          ‾‾╲___╱‾‾‾                                         │  │
│  └────────────────────────────────────────────────────────────────────────┘  │
│  Date      Account     Payee            Envelope          Amount   Balance   │
```

- The line is the sum of the included accounts' end-of-day balances, split at zero with the account page's colors (green above; below zero red for on budget, neutral ink for off budget, which mixes liabilities in).
- Space for the header is reserved on the first frame (one line plus 120), so the table never jumps.

## 7. Menu bar

From 20 flat File items to grouped menus. Every action keeps a menu item; shortcuts are unchanged unless listed.

**Veritas**
- About Veritas
- ---
- Settings… ⌘,
- ---
- Services ▸, Hide Veritas ⌘H, Hide Others ⌥⌘H, Show All, Quit Veritas ⌘Q (system)

**File**
- New Budget… ⇧⌘N
- New Window ⌥⌘N
- Open Budget… ⌘O
- Open Recent ▸ (budgets, ---, Clear Menu)
- ---
- Import ▸
  - From Actual…
  - From YNAB…
  - ---
  - Bank File (OFX, QFX, QIF)…
  - CSV from Another App…
  - ---
  - Saved CSV Mappings…
- Export ▸
  - To Actual…
  - ---
  - JSON…
  - CSV…
  - YNAB CSV…
  - OFX…
- Watch Folder for Copies…
- ---
- Back Up Now
- Restore from Snapshot…
- ---
- Rename Budget…
- Show Budget in Finder
- ---
- Close Window ⌘W (system)
- Close Budget
- Delete Budget…

**Edit**
- Undo ⌘Z, Redo ⇧⌘Z (names the change: "Undo Budget Groceries")
- ---
- Cut, Copy, Paste, Select All (system)
- ---
- Find ⌘F
- ---
- AutoFill, Emoji & Symbols (system)

**View**
- Dense ⇧⌘D (moved off ⌘D, which is Duplicate on the Mac, and then off ⌥⌘D, which macOS uses to hide the Dock; Ryan, 2026-12-21)
- Show Hidden Envelopes ⇧⌘H
- Months ▸ Auto, 1 Month, 2 Months, 3 Months, 4 Months, 5 Months, 6 Months
- ---
- Sidebar ▸ one checkmarked item per section (Budget, Accounts, Bills, Goals, Reports, Forecast, Magic Money); ---; Reset Sidebar Order
- ---
- Show Sidebar ⌃⌘S, Enter Full Screen ⌃⌘F (system)

**Go**
- One item per sidebar section, in sidebar order, ⌘1 to ⌘7
- ---
- Automations, What-ifs, Statements, Tax, Wrapped (the pages that share a section with another)
- ---
- Back ⌘[ (today it exists only as a toolbar button on report pages)
- Forward ⌘]
- ---
- Previous Month ⌘←
- Next Month ⌘→
- ---
- Go to Anything… ⌘K

**Budget**
- Move Budget…
- Add Envelope…
- Add Group…
- ---
- Goal ▸ Close Goal…, Change Target…, Change Icon…, Reopen Goal, Turn Into Envelope… (enabled with a goal selected; this replaces the top-level Goal menu)
- ---
- Collapse All Groups, Expand All Groups
- ---
- Check Budget for Problems… (the integrity report, today reachable only from the read-only banner)
- Upgrade to Veritas Features…

**Transactions**
- Add Transaction… ⌘N
- Move Money… (renamed from "Make Transfer", the glossary word)
- Duplicate Transaction (⌘D, see the note under View)
- Mark Cleared / Mark Uncleared
- ---
- Import Bank File… (same as File › Import › Bank File)
- Reconcile…

**Magic Money**
- Connect an AI App
- Copy a Snapshot for an AI App… (was "Share with an AI…")
- Paste an AI Reply…
- ---
- Review Suggestions (shows the count: "Review 2 Suggestions")

**Window** (system), **Help**
- Veritas Help
- Keyboard Shortcuts
- ---
- Replay the Budgeting Lesson
- Show the Tour Again
- Read About Zero-Sum Budgeting

The File menu drops from 20 flat items to 14 items in five groups, with Import and Export folded into submenus. Items whose current names differ ("Import Transactions…", "CSV Mappings…", "Share with an AI…", "Make Transfer") are renamed as shown, and Help items take title case like every other menu item.

## 8. Sidebar: drag to reorder, budget switcher

```
┌──────────────────────────── 252 ──┐
│ ◎ Veritas                         │ lockup; seasonal layer lives behind it
│ ┌───────────────────────────────┐ │
│ │ The Mullins budget          ⌄ │ │ budget switcher, 36
│ │ iCloud Drive                  │ │ right-click: context menu below
│ └───────────────────────────────┘ │
│                                   │
│  ✉  Budget                        │ rows: system height
│  🏛  Accounts                      │
│  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━   │ ← drop line while dragging: 2, accent.ink
│  📅  Bills                         │
│  ⚖  On budget        18,402.16    │
│  ⚖  Off budget       -2,310.00    │
│     Checking          4,210.12    │
│     Savings          14,192.04    │
│  🪄  Magic Money              2    │ system badge
│                                   │
│  Pinned                           │
│  📊  Net Profit                   │
│───────────────────────────────────│
│  ⚙  Settings                      │ fixed, not draggable
└───────────────────────────────────┘
```

Reorder:
- Drag a section row up or down in the sidebar itself (`.onMove` on the sections' `ForEach`). The rest of the list makes room with `settle`; a 2 pt `accent.ink` line shows where it lands.
- Accounts drag within their group. Pinned items drag within Pinned. Settings and the switcher never move.
- The order saves at once to the same preference Settings › Screens & layout writes, so both stay in step.
- Keyboard: ⌥⌘↑ / ⌥⌘↓ move the selected section. VoiceOver: "Move Up" and "Move Down" actions on each row.
- Right-click a section row: Move Up, Move Down, ---, Hide from Sidebar. Hidden sections come back from View › Sidebar.
- ⌘1 to ⌘7 follow the new order, and the Go menu updates with it.

Budget switcher, right-click (left-click keeps opening the budget list):

```
┌──────────────────────────────┐
│ Rename…                      │  the name becomes a field in place
│ Show in Finder               │
│──────────────────────────────│
│ Open Budget…                 │
│ New Budget…                  │
│ Import                     ▸ │
│──────────────────────────────│
│ Close Budget                 │
│ Delete Budget…               │  danger confirm takeover
└──────────────────────────────┘
```

- Rename… turns the name into a field in place, text selected. Return saves, Esc cancels, clicking away saves. A double-click on the name does the same.
- The new name shows in the sidebar, the window title and Open Recent at once.

## 9. Notices

Under the toolbar, inset from the page edges, colored by meaning.

```
┌─ page 1028 ──────────────────────────────────────────────────────────────────┐
│ ┌──────────────────────────────────────────────────────────────────────────┐ │ 12 below toolbar
│ │ ⛔  The last backup failed. The disk is full.  [ Open Backups ]        ✕ │ │ danger.wash
│ └──────────────────────────────────────────────────────────────────────────┘ │
│ ┌──────────────────────────────────────────────────────────────────────────┐ │ 8 gap
│ │ ➜  Your first paycheck is waiting to be assigned.    [ Assign Now ]   ✕ │ │ accent.wash
│ └──────────────────────────────────────────────────────────────────────────┘ │
│                                                                              │ 16 to content
│   page content                                                               │
│◀24▶                                                                    ◀24▶ │
```

- Height 36 minimum (one line), padding 12 horizontal and 8 vertical, `radius-section`, gap 8 between two notices, 16 to the page content.
- Symbol 15 in the tone's `ink`; message in body `text-primary`, wrapping to at most two lines; one `small` `secondary` button; × as a `small` `icon` button.
- Tones and examples:

| Kind | Light wash | Dark wash | Example |
|---|---|---|---|
| Error | #f0d8de | #423033 | "The last backup failed. The disk is full." [Open Backups] |
| Warning | #f3ecd8 | #40361d | "Read-only. A newer Veritas made this budget." [Open a Copy] |
| Success | #e0f1ec | #273e36 | "Imported 214 transactions into Checking." [Show Them] |
| Info | #d6e5ed | #273741 | "Rent is due tomorrow. Veritas posts it in the morning." [Show Bills] |
| Action | #dad8eb (Amethyst) | #323545 (Amethyst) | "Your first paycheck is waiting to be assigned." [Assign Now] |

- The action wash follows the person's accent.
- Every notice has the ×. What dismissing it means depends on the notice:

| Notice | Kind | × hides it until |
|---|---|---|
| Read-only budget | Warning | The budget closes. "Read-only" then stays as text in the budget switcher's second line, which opens the same explanation |
| Document renamed or moved | Info | It moves again |
| Last backup failed | Error | The next backup fails, or a different problem appears |
| Backup note | Warning | The note changes |
| No backup folder chosen | Warning | The budget next opens, up to three times; then it stays in Settings only |
| Backup folder unavailable | Error | The budget next opens, if it is still unavailable |
| Bills didn't post | Warning | The next time posting fails |
| Snapshot problem | Warning | The next snapshot fails |
| Finish setting up | Action | For good, for this budget. Help keeps the way back |
| Bill reminder | Info | The next day with something due |
| Imported, withholding, other results | Success | For good. It also leaves on its own when the page changes |
| Check budget found a problem | Error | The next check finds something new |

- The rule behind the table: a dismissal belongs to one message. It is stored per budget as the notice's id and a fingerprint of its text, never as "hide notices". A new or changed problem shows again.
- Dismissing the top notice lets the waiting third one in, after the fold has finished.
- Hiding a warning never hides the only sign of a lasting state: a read-only budget keeps its switcher text and its disabled controls; a missing backup keeps its line in Settings.
- Keyboard: the × is a stop after the notice's button. Esc dismisses the focused notice. VoiceOver reads the kind, the message and both buttons, and the × says what it dismisses.
- A problem that can lose data is not a notice. It is a critical takeover (§12).
- A notice folds in with `settle` (content fades in over the second half) and folds out with `exit`, content first. Reduce Motion: a `fast` fade, height at once.
- VoiceOver announces a notice once when it appears.

## 10. The page skeleton, and what each page changes

`system.md` §14 has the rules. Measurements at the reference window and at the minimum:

| | 1280 × 800 | 1000 wide | 927 × 560 |
|---|---|---|---|
| Page | 1028 | 748 | 674 |
| Content (page − 48) | 980 | 700 | 626 |
| Card grid, 240 minimum, 16 gap | 3 columns of 316 | 2 of 342 | 2 of 305 |

```
┌─ page 1028 ──────────────────────────────────────────────────────────────┐
│◀24▶ [ notice, 12 under the toolbar ]                              ◀24▶  │
│                                                                    16    │
│     ┌ PageSummary ───────────────────────────────────────────────┐       │
│     └────────────────────────────────────────────────────────────┘       │
│      💡 Explainer (newcomers)                                       12   │
│                                                                    32    │
│     Section title                                    ghost action        │
│                                                                     8    │
│     ┌ card ───────────┐ 16 ┌ card ───────────┐ 16 ┌ card ───────┐        │
│                                                                    32    │
│     Section title                                                        │
└──────────────────────────────────────────────────────────────────────────┘
```

`PageScaffold(summary:explainer:sections:)` in `VeritasMacUI/Components` holds the scroll view, the paddings and the order, so a page can't drift.

Words in these wireframes are placeholders that show each string's job. The content-writer writes the real ones.

### What each page changes

| Page | Summary | Changes |
|---|---|---|
| **Budget** | `hero`, unchanged | Sticky header (§16). Nothing else |
| **Goals** | None: the cards are the figures | Archive becomes a collapsed lane with a count |
| **Dashboard** | None: each card leads with its own figure | Tabs (§17). Add Card opens the gallery and is `primary`. "More reports" becomes the All reports rows. The spending card loses its duplicate caption |
| **Statements** | None: the paper is the content | The statement's kind moves from the toolbar to a segmented control at the top of the page, 455 wide, with the period stepper trailing (dropping to its own row under 700). Paper centered at 612. Export PDF ▾ is `primary` |
| **Tax** | `even`: the core's totals for the year | In-page title goes. Full width. The floating button goes: Choose Envelopes… moves to the section header as `ghost`. "Needs a decision" is the first section, as a `warning` toned card only while something waits. Buckets become `GroupedRows` with a WhatsThis. The year stepper is in the toolbar |
| **Forecast** | `lead`: the forecast balance, with the range beside it | See §18 |
| **What-ifs** | None | Full-width card grid like Goals, `space-4` gaps. New What-If is the toolbar's `primary`. A card holds name, one-line change summary, the difference as the core gives it, and Compare as a `ghost` toggle; ⋯ holds the rest |
| **Net profit** | `lead`: net profit, with money in and money out beside it | Back and the month stepper lead the toolbar, the span menu and ⋯ trail; Pin moves into ⋯. Chart in a card, then the table as `GroupedRows`, `space-6` apart |
| **Sankey** | `even`: money in, money out, what stayed | The canvas sits in a card, as tall as the window leaves (minimum 420). The figures are the statement's own, by Fred's spec |
| **Standard reports** | `lead` with up to two supporting figures | `Hero` goes. Notes on what a figure leaves out move into Details, with one line on the card when anything couldn't be counted |
| **Your reports** (was Custom reports) | `lead`: the report's total | The 230 sidebar and 340 panel go. A report opens as a page like the standard ones; Edit… opens the card editor (§17). The list is a section under the dashboard |
| **Accounts** | `even`: on budget, off budget, and net worth as ST-2 defines it | Each group is a titled section of `GroupedRows`: tile, name, balance. Cleared and uncleared move to Details per group. Closed becomes a collapsed lane. Add Account is `primary` |
| **Register** | `lead`: the balance, with cleared and uncleared beside it | The balance graph sits in a card under the summary, date filter in that card's header. Search field and filter lead the table. Add Transaction is `primary` |
| **Payees** | None | The takeover keeps its size. `SearchField`, `GroupedRows` with name, count and ⋯. Merge and Delete act on a multi-selection in the footer |
| **Rules** | None | Becomes Automations' second view (§13). Its rows already match |
| **Tags** (Settings) | None | `SearchField` once there are more than 10. Rows keep their color well and count |
| **Connect** and **Suggestions** | None | Reading column (§4) |

A drill-in page (Net Profit, Sankey, a standard report, one of your reports) shows Back and its own controls, and Reports' tabs give way to them. ⌘[ goes back to the scroll position it left.

## 11. Information levels, page by page

What the median person came for leads. What is one click away is the same click for everyone. The last column is all a newcomer sees that others don't; the words are the content-writer's.

| Page | The median person wants | Leads | One click away | A newcomer also sees |
|---|---|---|---|---|
| Budget | What is left, and where | To Budget, then each envelope's available | Notes, automations and history in the envelope's popover; the split bar's figures on hover | Explainer on giving every dollar a job; ⓘ on To Budget and Available |
| Accounts | Whether the balances are right | Three figures, balances by account | Cleared and uncleared, closed accounts, bank details | ⓘ on Off budget |
| Register | What happened, and how to add one | Balance, then the table | Running balance, extra columns, import history in ⋯ | ⓘ on Cleared |
| Bills | What is due and whether it's covered | Three figures, Needs you, Coming up | Paid, Paused and Ended lanes; how a bill repeats and posts in its editor | Explainer on what a bill does to the budget |
| Automations | What will happen without me | Next scheduled transactions | Rule stages, extra conditions, Done | Explainer on scheduled transactions, or on rules |
| Goals | How close am I | Ring and figure per goal | Pace detail, archive | ⓘ on On track |
| Dashboard | How this month is going | Cards for spending, bills and net profit | A card's report; every other report below | One Explainer about adding cards |
| Statements | A record to read or send | The paper | Accounts and dates it covers, in Details under the paper | ⓘ on the statement's kind |
| Tax | What to hand to the preparer | Totals and anything undecided | The transactions in a bucket | Explainer on what the buckets are for |
| Forecast | Will I run short | One figure and a range, then the chart | How it was worked out, accounts one by one | Explainer on the range |
| What-ifs | What if I change this | One card per idea | The transactions behind a change | Explainer on nothing here changing the budget |
| Net profit | Did more come in than went out | The figure, then months | Which envelopes made it up | ⓘ on Debt paydown |
| Sankey | Where it went | The flow | Any band's transactions | Explainer on reading it left to right |
| Connect | Hook up my AI app | The app rows | Copy a snapshot, setup for other apps | Explainer on what an AI app can do |
| Suggestions | Is this a good change | Headline, reason, before and after | Every figure and note, in Details | ⓘ on the reason being the AI's words |
| Settings | One setting | Common groups first | More Options in a group | Nothing extra |

## 12. Consent, and the critical takeover

### Before an AI app connects

A `small` warning takeover. It shows each time access goes from off to on, whether from Connect or from Settings, because both use `AIAppAccessToggle` and its one call to `turnOn()`. The switch stays off, and nothing is written, until the person confirms.

```
┌──────────────────────── 440 ────────────────────────┐
│ ▓ ⚠  Let an AI app read this budget?              ▓ │
├──────────────────────────────────────────────────────┤
│ [what connecting does, one sentence]                 │
│                                                      │
│ 👁  [what the app can read: accounts, amounts,        │
│     payees, notes, and that hidden details stay out] │
│ 🏢  [the app's company may receive and keep it,       │
│     under its own terms, not ours]                   │
│ ✓   [changes come back as Suggestions and do         │
│     nothing until you approve them]                  │
│                                                      │
│                        [ Cancel ]  [ Allow Access ]  │
└──────────────────────────────────────────────────────┘
```

- Cancel takes Return and has focus: what an app has read can't be taken back. Allow Access is `primary`, not destructive.
- The words must be true of the setting as it stands. If the person has hidden payee names or notes, the first fact says so.
- After Allow Access, the switch turns on and the setup steps open under it with `settle`. Cancel leaves it off.
- Turning access off keeps its confirm, with no tone.
- Copying a snapshot doesn't ask: the person pastes it themselves, and the card says what is in it. Its line carries the same fact about the app's company.
- No "don't show again".

### Critical takeover

For a problem where going on could lose work. It fills that budget's window, sidebar and toolbar included, and other windows carry on.

```
┌────────────────────────── window ──────────────────────────────┐
│ ● ● ●                                                          │
│                                                                │
│              ┌──────────── 560 ────────────┐                   │
│              │  ⛔ 28 on danger.wash, 56    │                   │
│              │  [What happened]            │ 28 semibold       │
│              │  [One or two sentences]     │ 15, secondary     │
│              │                             │ 24                │
│              │ ┌─────────────────────────┐ │                   │
│              │ │ ✓ [What is safe]        │ │ success.ink       │
│              │ │ ⚠ [What is at risk]     │ │ warning.ink       │
│              │ └─────────────────────────┘ │ 24                │
│              │ [ Safest way out          ] │ primary, XL       │
│              │ [ Another way             ] │ secondary, large  │
│              │   Close Budget              │ ghost             │
│              │ ▸ Details                   │                   │
│              └─────────────────────────────┘                   │
└────────────────────────────────────────────────────────────────┘
```

| Problem (`DocumentNotice`, `stopsSaving` or saving failed) | Safest way out (primary) | Another way |
|---|---|---|
| The file changed on disk under us | Keep both: save ours as a copy, then open theirs | Use the version on disk |
| Two copies went separate ways | Keep both | Choose one, with each one's date and last change |
| iCloud holds a conflicting version | Keep both | Choose one |
| The file is in the Trash | Put it back | Save a copy elsewhere |
| The file is missing | Save a copy elsewhere | Find it… |
| Saving failed | Try again | Save a copy elsewhere |

- Solid `surface-window`, content centered, top-weighted (40% above, 60% below). No scrim, blur or glass, and the page behind isn't drawn.
- The safe and at-risk lines are facts from the core: the time of the last good save and how many changes came after it. If the core can't say, the line says so.
- The primary never throws anything away. A choice that discards one side opens a danger confirm on top.
- No × and no Esc, since either would leave the problem. Close Budget is the way out that decides nothing; when unsaved work would go with it, it confirms first.
- If the problem clears by itself (the disk comes back), it doesn't vanish: the title and symbol change to success and the primary becomes Continue.
- Backup failures, read-only budgets and a damaged budget opened read-only stay notices: nothing the person does next can lose data.
- Arrives with `overlay` as a cross-fade, no rise. Reduce Motion: the same over `fast`. VoiceOver announces the title at once and treats it as modal; focus starts on the primary. Return is the primary.
- At 927 × 560 the column scrolls and its buttons stay pinned at the bottom.

## 13. Bills and Automations

Two pages in the sidebar's Bills section, switched with `ToolbarSegments` in the center: Bills | Automations. Money someone expects lives on Bills. Things Veritas does by itself live on Automations.

### Bills

```
│  toolbar:        [ Bills | Automations ]     [ List | Calendar ] [⋯] [ New Bill ] │
│                                                                                   │
│  ┌ even summary: three figures as BL-6 defines them ───────────────────────────┐  │
│  💡 Explainer                                                                     │
│                                                                                   │
│  Needs you                                                                        │
│  ┌ danger card ────┐ ┌ warning card ───┐                                          │
│                                                                                   │
│  Coming up                                                                        │
│  ┌─────────────────────────┐ ┌──────────┐ ┌──────────┐                            │
│  │ ┌──┐ Rent            ⋯  │ │          │ │          │  240 min, 156 tall         │
│  │ └──┘                    │ │          │ │          │  tile 24, name 15          │
│  │ 1,450.00                │ │          │ │          │  20 semibold               │
│  │ Jan 1, in 6 days        │ │          │ │          │  body, secondary           │
│  │ [ Mark Paid ]           │ │          │ │          │  ghost                     │
│  └─────────────────────────┘ └──────────┘ └──────────┘                            │
│                                                                                   │
│  Paychecks                                              New Paycheck (ghost)      │
│  ┌ same card, "received" in place of "paid" ┐                                     │
│                                                                                   │
│  ▸ Paid in December  6      ▸ Paused  1      ▸ Ended  3    (each its own row)     │
```

- Today's cards, lanes and summary stay. Three things change: the icon is an `IconTile`, Paychecks get their own lane, and finished business becomes collapsed lanes.
- **Needs you** holds missed and due-today bills, and a paycheck that didn't arrive. A missed paycheck uses the same `danger` card with its own words; it is left out of the summary's sums (BL-6), and its card is notice enough.
- **Paychecks** shows once there is one. Until then the front doors are the editor's Type row, the page's ⋯ and the empty page's second button.
- A paycheck card is a bill card. Its figure is `text-primary`, not green: it hasn't come yet. Once received, it moves to a quiet row in the Paid lane, which names both.
- ⋯ on the page: New Paycheck, Show Ended, Re-file Imported Bills…. The primary is New Bill.
- **Re-file.** A bill's editor starts with a Type row (Bill, Paycheck, Scheduled transaction) as a segmented control, and a card's ⋯ has "File As" with the same three. Changing it moves the card to its lane with `settle`; if it leaves the page, the undo toast says where it went.
- Empty page: an `EmptyState` with New Bill and New Paycheck.
- List's segments and the calendar share one selection and one scroll position per view.
- Keyboard: arrows move between cards, Return opens the card, P marks it paid with the amount field open. VoiceOver reads a card as "Rent, 1,450 dollars, due January 1, in 6 days".

### The month calendar

Replaces the Timeline. It sits under the summary, whose figures name their own dates and don't follow the calendar's month.

```
│  ┌ card ───────────────────────────────────────────────────────────────────────┐ │
│  │ December 2026                              Today (ghost)      [ ‹ ] [ › ]   │ │ 40
│  ├─────────┬─────────┬─────────┬─────────┬─────────┬─────────┬─────────────────┤ │
│  │ Sun     │ Mon     │ Tue     │ Wed     │ Thu     │ Fri     │ Sat             │ │ 28, caption
│  ├─────────┼─────────┼─────────┼─────────┼─────────┼─────────┼─────────────────┤ │
│  │ 29      │ 30      │ 1       │ 2       │ 3       │ 4       │ 5               │ │
│  │         │         │ 🏠 Rent✓│         │ 📱 Phone│         │                 │ │ min 104
│  │         │         │ 💧 Water│         │         │         │                 │ │
│  │         │         │ 3 more  │         │         │         │                 │ │
│  └─────────┴─────────┴─────────┴─────────┴─────────┴─────────┴─────────────────┘ │
│                                                                              32  │
│  Tuesday, December 1                                                             │
│  ┌ bill card ┐ ┌ bill card ┐ ┌ bill card ┐                                       │
```

Grid:

| Page | Content | Cell | Form |
|---|---|---|---|
| 1028 | 980 | 140 | Rows |
| 944 and up | 896 and up | 128 and up | Rows |
| 748 | 700 | 100 | Icons |
| 674 | 626 | 89 | Icons |

- One `cardSurface`, seven equal columns, `edge-grouped` hairlines, no gaps. A month shows its own weeks, five or six rows, each `size-calendar-row` (104) at least and growing to fill the window's height.
- Cell padding 8. The day number is `caption`, medium, top leading. Days outside the month are `text-tertiary` with their bills at 45%. The first weekday follows the budget's setting.
- **Today:** the number in `accent.on-fill` on an `accent.fill` circle of 20, and "Today" in its VoiceOver label.
- **Rows** (cells of 128 and up): up to three rows of 20, 2 apart: small tile, 6, name in `caption`, one line, tail truncation, then the state's glyph trailing at 11. With four or more, two rows and a "3 more" row.
- **Icons** (narrower): 24 pt tiles, two by two, 4 apart, the state's glyph on the tile's bottom trailing corner on a 12 pt `surface-grouped` disc. With five or more, three tiles and a "+3" in the fourth place at `caption`.
- Order within a day: missed, due, paused, paid, then by name, so what overflows is what matters least. Paychecks are in the same list and carry a down arrow glyph, so money in is told apart without color.

| State | Glyph | Tile and name |
|---|---|---|
| Due later | None | `text-primary` |
| Due today | `exclamationmark.circle.fill`, `warning.ink` | `text-primary`, semibold |
| Missed | `xmark.circle.fill`, `danger.ink` | `text-primary`, semibold |
| Paid | `checkmark.circle.fill`, `money-available` | `text-secondary` |
| Paused | `pause.circle.fill`, `text-tertiary` | 45% |
| Paycheck, expected | `arrow.down.circle`, `text-secondary` | `text-primary` |

- Glyphs, not dots, and no colored cells: a month of washed squares would shout about ordinary days.
- **Selecting a day** gives its cell `accent.soft` and a 2 pt inner `accent.ring`, and shows that day's full cards in a section below, titled with the date. The calendar opens with today selected. A day with nothing shows one line and a `ghost` that starts a bill due that day.
- Clicking a row or tile selects its day and scrolls its card into view. There is no popover: a busy day has to show whole cards with their buttons, and those already exist.
- Double-clicking an empty part of a day starts a new bill due then. Dragging a bill to another day isn't offered, since it can't say whether it moves one date or all of them.
- A range of future months shows expected bills as far as the core lists them. Past that, the days are plain and the title says how far bills are known.
- `ViewThatFits` isn't used for the cell's form: the page's width picks one form for the whole grid.
- Month change: the grid cross-fades in place over `fast` as one change; days never slide. The height changes at once when the number of weeks differs. Reduce Motion: at once.
- Keyboard: the grid is one stop. Arrows move by day and week, across month edges; ⌘← and ⌘→ step the month; T goes to today; Return moves focus into the day's cards, Esc comes back.
- VoiceOver: a table with weekday headers. A cell reads "Tuesday, December 1, 5 bills: Rent, paid; Water, due…" with every bill named, whatever the overflow shows.
- `.help` on a row or tile gives the full name, amount and state.
- Increase Contrast: hairlines become `text-tertiary`, glyphs `ink-strong`. Reduce Transparency: nothing changes.
- An empty month keeps the grid, with the section below saying so.

### Automations

```
│  toolbar:   [ Bills | Automations ]    [ Scheduled | Rules ] [⋯] [ New Scheduled ]             │
│                                                                                                │
│  💡 Explainer                                                                                  │
│  Waiting for you                                                                               │
│  ┌ grouped rows, 56 ───────────────────────────────────────────────────────────┐              │
│  │ ┌──┐ Move to savings                          200.00     [ Post Now ]   ⋯   │              │
│  │ └──┘ Checking to Savings, was set for Dec 24                                │              │
│  └─────────────────────────────────────────────────────────────────────────────┘              │
│  Coming up                                                                                     │
│  ┌ grouped rows ─────────────────────────────────────────────────────────────┐                │
│  ▸ Done  4                                                                                     │
```

- **Scheduled** and **Rules** sit where Bills has List and Calendar, so the second switch always changes the view. The primary follows the view: one makes a scheduled transaction, the other a rule.
- Rows rather than cards: a scheduled transaction needs no attention once made, and a dozen should be scannable. Tile 24, name and amount on the first line, where it goes and when on the second in `text-secondary`. Row height 56, `GroupedRows`.
- **Waiting for you** holds the ones set to ask first, and any that failed, with the reason in `danger.ink` under the name.
- ⋯ on a row: Edit…, Post Now, Skip Once, Pause, File As, Delete….
- **Rules** is today's page: stages as sections, sentences as rows. The explanation of stages moves to one WhatsThis on the first stage's title. Its search is a `SearchField` once there are more than ten.
- **The rule editor** opens with one condition and one action as sentences with blanks. "Add a condition", "Add an action", matching any or all, the stage, and the count of transactions it would change are there from the start as text; the stage and advanced operators are under More Options.
- The two switchers take 310 of the 675 the toolbar has at the 927 minimum, and the title about 90. The primary's label has to fit 130 there, so "New Scheduled Transaction" (226) is too long for the button; the content-writer picks a shorter one and the menu keeps the full words. `ToolbarFitTests` covers this page.
- A single empty state per view.

## 14. Closing an envelope or a goal

A `medium` takeover for both, replacing `CloseGoalSheet`. It shares out what is left, or gathers what is missing, and shows the result before anything happens.

```
┌──────────────────────────── 560 ─────────────────────────────┐
│ Close Concert tickets?                                    ✕  │ 56
├───────────────────────────────────────────────────────────────┤
│ [What closing does, one sentence]                             │
│                                                               │
│ [Left over]                                       160.00      │ heading, figure 20
│                                                               │
│ [Where it goes]                                               │ section title
│ ┌───────────────────────────────────────────────────────────┐ │
│ │ [ To Budget              ▾ ]      [the rest]   100.00     │ │ 56
│ │   Available 40.00 → 140.00                                │ │ caption label, body figures
│ │ ───────────────────────────────────────────────────────── │ │
│ │ [ Groceries              ▾ ]      [       60.00 ]      ✕  │ │ 56
│ │   Available 212.40 → 272.40                               │ │
│ └───────────────────────────────────────────────────────────┘ │
│ + Add an Envelope                                    ghost    │
│                                                               │
│ ▸ More Options                                                │
├───────────────────────────────────────────────────────────────┤
│                              [ Cancel ]  [ Close Envelope ]   │ 64
└───────────────────────────────────────────────────────────────┘
```

**It always adds up.** The first row takes whatever the others don't. It can't be removed, its amount is text and not a field, and it starts as the whole leftover going to To Budget. Every row added after it takes a fixed amount out of it. Most people press Close and are done; splitting is one click more.

- A row is an envelope pop-up (to 280 wide, names truncate), an amount field of 140 with arithmetic, and × (24). An envelope already used, the one being closed, and archived envelopes aren't offered. More than 20 choices puts a `SearchField` at the top of the list.
- New rows start empty with the field focused. Return in an amount moves to Add an Envelope.
- An amount beyond what is left: the field's invalid state says how much there is, the first row stops at zero, and Close is disabled.
- Every figure after the arrow comes from the core's preview, refreshed as amounts change. The dialog does no sums.
- **A shortfall** is the same dialog with the sign turned: the title figure in `money-overspent`, the section asks where to take it from, and the first row covers the rest from To Budget. A source that would go below zero shows its after figure in `money-overspent` with a warning line under the row. It is allowed, as covering from an envelope is everywhere else.
- **Exactly zero:** no rows, one sentence, and the button.
- **Later months** that already have money budgeted here: one line says how much and through when, and that it returns to those months' To Budget. More Options has the alternative of leaving it. Which is right is Fred's call (GOAL-10 covers goals today); the design holds either way.
- **A goal** is the same dialog with its ring at 52 beside the leftover, and closes with the goal's own motion.
- Closing is one undoable step for the whole split, with the undo toast. The envelope is archived with its history.
- Where it starts: the envelope's popover and ⋯ ("Close Envelope…", above Delete), Budget in the menu bar, a goal's ⋯. Deleting an envelope that has history offers Close first, as the primary.
- A row arrives with `settle` and leaves with `exit`; figures cross-fade over `fast`. Reduce Motion: at once.
- Keyboard: focus starts on Close, since the default is ready. Tab goes through pop-up, amount, ×. ⌘⌫ removes a row, Esc cancels.
- VoiceOver: a row reads "To Groceries, 60 dollars, available goes from 212 dollars 40 to 272 dollars 40". Changing an amount announces the new rest once typing stops.
- At 560 tall the rows scroll; title and footer stay.

## 15. Covering overspending from several envelopes

The cover popover stays for the common case, one envelope covering one shortfall. It gains "Split…" as a `ghost`, which opens §14's dialog with the shortfall and the envelope already chosen, titled for covering and with its own verb on the button. One component (`BudgetSplit`), three jobs: close with a leftover, close with a shortfall, cover.

## 16. The budget's sticky column header

Scrolling a long budget keeps the column names and To Budget in view.

At rest:

```
│  ┌ To Budget card ─────────────────────────────┐                              │
│                                                                               │
│  Envelope                          Budgeted      Spent      Available         │ 32, caption, tertiary
│  ┌ Everyday ───────────────────────────────────────────────────────────────┐  │
```

Stuck, once the header reaches the toolbar:

```
│ ══ toolbar ══════════════════════════════════════════════════════════════════ │
│  To Budget  160.00                 Budgeted      Spent      Available         │ 32, opaque
│ ───────────────────────────────────────────────────────────────────────────── │ hairline
│  │ Dining out          ▓▓▓░░         350.00     292.10          57.90        │ rows pass under
```

- One bar, `size-pinned-header` (32) tall in both states, so nothing below moves when it sticks. Columns line up with the rows to the point: it uses `EnvelopeColumns`' widths.
- It leaves the dense card's `GroupedRows` and becomes the same bar at 32 in Dense too.
- **Stuck look:** opaque `surface-window` across the whole page, edge to edge, so rows never show through or beside it. An `edge-grouped` hairline along the bottom. Labels go from `text-tertiary` to `text-secondary`. No shadow, no glass: it sits over figures.
- **To Budget** takes the "Envelope" label's place while stuck, because the names under it say what they are and the space is there: the name and bar columns together are 220 at the minimum page, and `To Budget 1,234,567.89` needs 166. Label `caption`, figure `body` semibold in the card's state color (`text-primary`, `money-overspent` when over). Clicking it opens the same actions as the card.
- **When:** To Budget shows only once the card has gone entirely under the toolbar. The bar itself is stuck from the moment it touches.
- **The transition is quick.** The hairline and label color change over `fast`. The figure drops in from 4 pt above with `press` as the label fades out over `instant`; leaving, the figure fades over `leave` and the label is back at once. It never tracks the scroll position, and crossing the edge back and forth retargets the same spring.
- **Reduce Motion:** everything changes at once. **Increase Contrast:** the hairline is `text-tertiary`, labels `text-primary`. **Reduce Transparency:** no change.
- Changing the month while stuck cross-fades the figure like any other. Editing a budgeted amount updates it, which is the point: the result of an edit is visible at the bottom of a long budget.
- Several months keep their pinned `MonthsHeader` (64), which already shows each month's To Budget. It takes the same stuck hairline and label color, and drops its permanent divider.
- Group headers don't stick. Two pinned layers would leave too little room at 560 tall.
- A row brought into view by the keyboard clears the bar: the scroll inset at the top is 32.
- VoiceOver: one header row, always "Envelope, Budgeted, Spent, Available". To Budget in the bar is a button with the card's own label. It isn't announced when it appears.
- Build: a pinned section header in the existing scroll view (`LazyVStack(pinnedViews:)`) or a top safe-area bar; the stuck state comes from `onScrollGeometryChange` as one Boolean, so scrolling doesn't redraw rows. A UI performance check scrolls 150 envelopes.
