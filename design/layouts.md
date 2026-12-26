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

One sidebar section for everything AI. It replaces Proposals and the Share with AI sheet.

Sidebar row: "Magic Money", symbol `wand.and.stars`, with a `.badge(n)` when suggestions wait. Toolbar principal: a segmented control, Ask | Connect | Suggestions. Shortcut: ⌘ + its sidebar position, like every section.

### Toolbar entry on every screen

```
 toolbar, trailing:   … [ ⟲ ] [ + Add Transaction ]  ┆  [ 🪄 2 ]
                                                          glass icon, badge = suggestions
```

- Click opens Ask in the inspector (340 wide) over the current page, so a question can be about what is on screen. ⇧⌘A does the same.
- The inspector's header has "Open Magic Money" (`plain`), which goes to the section.
- When suggestions wait, the inspector shows one line above the composer: "2 suggestions to review" with Review (`plain`).

### Ask

```
┌─ sidebar ─┬──────────────────── page 1028 ────────────────────────────────┐
│           │              [ Ask | Connect | Suggestions ]                  │
│ ...       │                                                               │
│ Magic     │        ┌──────────────── 680 ────────────────┐                │
│ Money  2  │        │ How much did we spend on dining     │ question,      │
│ ...       │        │ in November?                        │ accent.soft    │
│           │        └─────────────────────────────────────┘ trailing       │
│           │   $412.80 across 14 transactions. That's $62 more than        │
│           │   October. Dining out is budgeted $350 a month.               │
│           │   [ Show the transactions ]                                   │
│           │                                                               │
│           │      ┌──────────────────────────────────────────┐             │
│           │      │ Ask about your budget…            [ ↑ ]  │ glass       │
│           │      └──────────────────────────────────────────┘ composer    │
└───────────┴───────────────────────────────────────────────────────────────┘
```

- Conversation column 680 wide, centered. Questions trail in `accent.soft` bubbles; answers lead as plain text, no bubble. Figures in answers use `Font.figures` and money colors.
- Composer: floats over the conversation, glass (`.glassEffect(.regular, in: .rect(cornerRadius: Radius.section))`), 44 tall, 24 from the bottom.
- Empty: the example questions as a vertical list of `plain` buttons, never chips.
- Mo Nee unavailable: an empty state with the reason in plain words and "Connect an AI app instead", which switches to Connect.

### Connect

```
│        Connect an AI app                                     text-title      │
│        It can read this budget and send back changes for you to approve.     │
│        ┌──────────────────────────────────────────────────────────────┐      │
│        │ [icon] Claude          Connected            [ Disconnect ]   │ 44   │
│        │ [icon] ChatGPT         Not set up           [ Set Up… ]      │ rows │
│        │ [icon] Cursor          Not set up           [ Set Up… ]      │      │
│        │ Another app                                 [ Show Setup… ]  │      │
│        └──────────────────────────────────────────────────────────────┘      │
│                                                                              │
│        Or copy a snapshot into any AI chat                 text-title        │
│        Paste the snapshot into the chat, then paste its reply back here.     │
│        Include  [ Last 12 months ▾ ]   [✓] Payee names  [✓] Notes           │
│        [ Copy Snapshot and Instructions ]  [ Paste a Reply ]                 │
│          primary                            secondary                        │
```

- Column 680, centered. Two blocks, `space-6` apart, each a card.
- Set Up… opens a medium takeover with the real steps for that app (numbered, because they are a sequence) and Copy.
- Paste a Reply reads the clipboard; changes it finds become a suggestion.
- Status words are text, not dots.

### Suggestions

```
│        ┌──────────────────────────────────────────────────────────────┐      │
│        │ From Claude · 10 minutes ago                                 │      │
│        │ Cover December's dining overspend from Fun money.            │      │
│        │ ─────────────────────────────────────────────────────────── │      │
│        │ Dining out       budgeted   350.00 → 412.80                  │      │
│        │ Fun money        budgeted   200.00 → 137.20                  │      │
│        │ ─────────────────────────────────────────────────────────── │      │
│        │                       [ Dismiss ]  [ Review… ]  [ Approve ]  │      │
│        └──────────────────────────────────────────────────────────────┘      │
│        Earlier                                                    ⌄          │
```

- One card per suggestion, newest first, column 680.
- Changes read as rows with before → after in `Font.figures`, the changed figure in its money color.
- Approve applies all changes as one undoable step. Review… opens a medium takeover that lets each change be unticked.
- Approved and dismissed suggestions move under "Earlier", collapsed.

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
- Sidebar ▸ one checkmarked item per section (Budget, Accounts, Bills, Rules, Goals, Reports, Forecast, Magic Money); ---; Reset Sidebar Order
- Show Ask ⇧⌘A
- ---
- Show Sidebar ⌃⌘S, Enter Full Screen ⌃⌘F (system)

**Go**
- One item per sidebar section, in sidebar order, ⌘1 to ⌘8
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
- Ask Mo Nee ⇧⌘A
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
- ⌘1 to ⌘8 follow the new order, and the Go menu updates with it.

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
| **Accounts** | `even`: on budget, off budget, and the total of both | Each group is a titled section of `GroupedRows`: tile, name, balance. Cleared and uncleared move to Details per group. Closed becomes a collapsed lane. Add Account is `primary` |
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
| Accounts | Whether the balances are right | Three totals, balances by account | Cleared and uncleared, closed accounts, bank details | ⓘ on Off budget |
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
