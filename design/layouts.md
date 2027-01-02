# Layouts

Wireframes and measurements for the screens `system.md` changes. Reference window: 1280×800, the default size, with the toolbar at 52 and the sidebar at 252, so a page gets 1028×748. The minimum window is 927×560, the narrowest a window holds with the sidebar at 252 beside the one-month Budget page: a window asked for 910 grows to 927 and one at 927 stays, measured on macOS 27.3 (2026-12-21). Every page fits the 674 left beside the sidebar (PageMinimumWidthTests); each layout says what happens there.

Measurements are in points. Every number is a token from `tokens.css` unless marked "fixed".

## 1. Takeover dialogs

All four sizes share the scrim, blur, card and anatomy in `system.md` §5. The card is centered in the window and keeps `space-5` (24) from every edge, so a dialog never touches the window frame.

### Large (800 × 540): Settings, CSV and YNAB import, rules editor, statement packet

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

### Medium (560 wide): add or edit a transaction, bill editor, import review, Set Up an AI app, CSV mappings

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

### Small (440 wide): move money, add account, retarget a goal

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

**The path.** A new budget: hello, source, experience, lesson, name, paycheck, 401(k) and HSA, accounts, save, starter envelopes, bank file, backups, first assignment. An import from Actual or YNAB: hello, source, import file, save, backups, upgrade. Backups shows only when this Mac has no backup folder, and upgrade only when there is something to set up. An import that starts from the File menu, a drop or the first screen begins at save. Another app's CSV with no budget open goes through its import dialog first, then save and backups. The last step's button opens the budget, and the tour comes after it.

**Nothing is made before Save.** Until then Back works on every step and ✕ leaves nothing behind. After it there is no Back past it.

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
| Coming from another app | A preview of what each source gives (§19) |
| Have you budgeted before | Same |
| The lesson | The lesson's board, a sample month that shows what each choice does (§20). The left pane tells the story and holds the choices |
| Name | The sidebar lockup shows the name as it is typed |
| Paycheck | To Budget fills with the paycheck figure |
| 401(k) and HSA | Income lines appear under To Budget |
| Accounts | Each account joins the preview sidebar with its balance |
| Starter envelopes | Rows appear and leave as tiles are picked |
| First assignment | The full budget. Assigning on the left drains bars on the right; reaching $0 plays All assigned in the preview |
| Import file | An empty budget, still while the file is read |
| Save | The budget as it will open: accounts with balances, To Budget, the latest month's envelopes. For an import it fills in once (`motion.md`). For a new budget it is what has been answered so far |
| Backups | The same |
| Upgrade | The same. It doesn't change as rows are checked |

### Save

One card on the left pane: a document symbol at 40 in `accent.ink`, the budget's name in `text-heading` semibold, and under it what an import found in `text-secondary`. The step's line may take three lines. One primary button opens the Mac's save panel with the name and Documents filled in, and Return accepts both. Cancel in the panel stays on the step.

### Upgrade

One list, already chosen, under one primary button. Groups in order: Goals, Debt and savings, Bills, Reports. A row has a check box, a name and what changes. It opens in place for where it came from, why, and what can be edited. What we aren't sure of waits behind one line per group, off. A change to past reports is always in the closed row, never behind a click.

- "What each account is" is the last row of Debt and savings.
- Bills is one row, and only counts bills, paychecks and scheduled transactions that will look different. Its heading names the kinds in it.
- Skip (`secondary`, large) sits beside the primary. ✕ does the same.
- The button is never gray for a missing target. Pressing it writes nothing, opens the first goal that needs one and puts the cursor there.
- Budget › Upgrade to Veritas Features… shows the same list in a medium takeover, with what is already set up at the end, each with Revert.
- The list scrolls and the footer never does.

Narrow windows: below 1100 wide the right pane hides and the left pane centers at 560 wide. The lesson then stacks its board above its words (§20).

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
- A tile keeps that shape and grows with the window, up to 1.5 times. In a window too short for it, the height gives way, never the wall's margins. Under 200 tall, the figure drops from `text-headline` to `text-title` and the tile's inset from 16 to 12.
- Every tile's words take the same room, so the figures, lines and charts of a row start and end level. The chart gets the rest and scales to it. Its tallest column, its highest point and that point's mark are always inside the tile. Month initials leave when the chart is under 60 tall.
- A ranking on a tile puts each name and figure over its bar and shows as many rows as fit, never fewer than two when the moment has two.
- A moment that has no chart shows its own detail line at the foot of the tile, whole or not at all.
- Hide amounts applies to the tiles too.

### Reports › Wrapped (the archive page)

December's year is a full-width band at the top of the page: `color-brand` fill, `radius-section`, 240 tall, the year in `text-hero` on the left, "Through December 20." under it, Watch (`primary`, extraLarge) and Save as PDF on the right. Past years follow as a row of tiles, 220 × 160, year in `text-display`. No year label is ever formatted with a grouping separator ("2026", not "2,026").

## 4. Magic Money

One sidebar section and one page for everything AI: connecting an app, the snapshot for an app that can't connect, and the Suggestions that come back. Sidebar row "Magic Money", symbol `wand.and.stars`, with a `.badge(n)` when suggestions wait.

It is one page and not two tabs, because it is one flow: connect, ask, decide. One column of 680, centered, `space-6` between parts, with nothing in the toolbar. The order follows how far the person has got:

| State | Order |
|---|---|
| First run: access off, nothing has arrived | Connect, Snapshot |
| Connected, nothing has arrived | Connect with its steps, the Suggestions `EmptyState`, Snapshot |
| A suggestion has arrived, ever | Suggestions (what waits, or the `EmptyState`), Connect, Snapshot, Earlier |

The menu bar, ⌘K and the sidebar all open this page, and a command that names a part scrolls to it. Paste a Reply is on the snapshot card, in the menu bar and in ⌘K. A reply we can't read says why at the top of the page.

There is no toolbar button for it on other screens. The sidebar's count already says when something waits, and the button took room from each page's own actions.

Wireframe words are placeholders for the content-writer.

### Connect

```
│   ┌──────────────────────────── 680 ─────────────────────────────┐   │
│   │ [Connect an AI app]                                   ( ●)   │   │ title 20, switch
│   │ [what it can do, one sentence]                               │   │
│   │ ──────────────────────────────────────────────────────────── │   │ once on:
│   │ 1  [Copy the setup prompt]     [ Copy ]                      │   │ steps, numbered
│   │ 2  [Paste it into the app]                                   │   │ because they are
│   │ 3  [Ask it about your budget]                                │   │ a sequence
│   │ ▸ [Set it up by hand]                                        │   │ MoreOptions
│   │ [When an app last read this budget]                          │   │
│   │ ▸ [What it can see]                                          │   │ MoreOptions
│   └──────────────────────────────────────────────────────────────┘   │
│                                                                 32   │
│   ┌──────────────────────────────────────────────────────────────┐   │
│   │ [Or copy a snapshot into any AI chat]                        │   │
│   │ [what the snapshot is]                                       │   │
│   │ ▸ [What it includes]                                         │   │
│   │ [ Copy Snapshot and Instructions ]  [ Paste a Reply ]  ⋯     │   │
│   └──────────────────────────────────────────────────────────────┘   │
```

- Turning the switch on opens the consent takeover first (§12).
- One primary on the page: Copy Snapshot and Instructions while access is off, and the setup's Copy once it is on, when the snapshot's button becomes `secondary`.
- The setup prompt is the way in, since the AI app can follow it by itself. The MCP entry for someone who edits settings by hand is a click away.
- The choices about transactions, payees, notes, amounts and accounts sit in one `MoreOptions` per card. Its closed row says how many things are hidden, so a hidden choice is never forgotten. Accounts and envelopes are checkboxes, on while shared, here and in the consent takeover, with envelopes under their group's name.
- Unavailable (read-only budget, no permission): the switch is disabled with the reason under it.
- Status is words, not dots.

### Suggestions

One reading column. The 280 list and detail column go: a list of headlines beside a detail pane meant two clicks for one decision.

```
│   [December check-in]                            [ Dismiss All ]     │ heading 15
│   [From your AI app, today at 9:14 AM]                               │ caption
│   ┌──────────────────────────── 680 ─────────────────────────────┐   │
│   │ [3 budget changes for December]                              │   │ heading 15 semibold
│   │    [Whose the quoted line is] ⓘ         Budgeted   Available │   │ caption
│   │ ──────────────────────────────────────────────────────────── │   │
│   │ ☑  Groceries              400.00 → 450.00    23.10 →   73.10 │   │ body
│   │    "[the reason, whole]"                                     │   │ body, secondary
│   │ ──────────────────────────────────────────────────────────── │   │
│   │ ☑  Dining out             120.00 →  80.00    61.30 →   21.30 │   │ a move: two lines,
│   │    Fun money               75.00 → 115.00    18.00 →   58.00 │   │ one box, one reason
│   │    "[the reason, whole]"                                     │   │
│   │ ──────────────────────────────────────────────────────────── │   │
│   │    To Budget in December                    312.00 →  262.00 │   │
│   │ ⚠ [only when the checked set takes To Budget below zero]     │   │ warning.ink
│   │ ──────────────────────────────────────────────────────────── │   │
│   │ ▸ Details                       [ Dismiss 2 ]  [ Approve 2 ] │   │ ghost, secondary
│   └──────────────────────────────────────────────────────────────┘   │
│                                                                 16   │
│   ┌ next suggestion ┐                                                │
│                                                                 32   │
│   ▸ Earlier  14                                                      │ collapsed lane
```

A suggestion is a card. Two or more clean budget changes for one month in one reply share a card, one row each (PROP-11). Everything else has a card to itself: a warning, a moved figure, a name to choose, a refusal, a large change, a second change to the same envelope, and anything that isn't a budget change.

**The face, always visible:**

1. The sentence (PROP-9.1), or the group's title, `text-heading` semibold, wrapping as far as it needs. Names and amounts are never cut.
2. A refusal, moved figures, then warnings, one line each, above the figures, so nobody approves before reading one.
3. The changes, one row each: the name, then Budgeted and Available, before and after, in columns that line up from row to row. A transaction has Spent in place of Budgeted. A goal is the row, with its fields as pairs. A rule has no figures.
4. The AI's reason, whole and word for word, in quotes and `text-secondary`, under its change's name. The header says once that the quoted line under each name is the AI's. A rule or a refused change has no name row, so its reason has a label of its own. When the name column is narrower than 240, the reason runs across the card under the figures. It never has a line limit.
5. To Budget for each month where it changes, last, in the Available column.
6. In a group, the warning that the checked changes together take To Budget below zero, right above the buttons. It doesn't block.

**Check boxes** are in groups only, and start on. An unchecked row goes `text-secondary` and keeps its figures. Only To Budget and the buttons' counts follow. Approve and Dismiss cover the checked rows, and the rest keep waiting.

The footer holds Details leading, then Dismiss (`ghost`) and Approve (`secondary`) trailing. Approve isn't `primary`, because a page of suggestions would be a page of primaries.

**Details, in PROP-9.5's order:** for a group, each change's sentence, "To Budget stays the same." when it does, then what couldn't be checked. It starts closed for everyone. For one change, the transaction itself for a categorize and how it counted before, the lines about To Budget and past or later months, what couldn't be checked, the large change line, then the whole rule and how many transactions it matches. Nothing here changes what approving does.

| State | What changes |
|---|---|
| Ready | As drawn |
| Warning | The change has a card of its own, with the warning lines above its figures. The card stays plain |
| Name not settled | The app named an envelope, goal, account or payee that matches several or none (CLS-13.1). A picker sits under the sentence, and Approve is disabled until the person picks. The picker stays after a pick, so it can be changed. Tab reaches the picker before the buttons |
| Stale | `warning` toned card. A line for each mismatch gives what the app saw and what it is now, and the row below has the figure after. It leaves its group for a card of its own. The first click on Approve asks for a second in place, where the button reads "Approve Anyway" (PROP-4.3), and there is no Return key for it |
| Refused, or a rule | The AI's reason runs across the card under its own label, after the refusal when there is one. A refused change has Dismiss only |
| Changed before the press landed | Nothing in the group is approved. It refreshes with a line above its table that says so, and its button waits 500 ms. A group has no Approve Anyway |
| Reading the checked changes | To Budget keeps its old figure and Approve is disabled, with the spinner in its place after 250 ms |
| Working | Buttons disabled, a small spinner in Approve's place after 250 ms |
| Approved or dismissed | The card folds away (`exit`), the next one moves up (`settle`), and the undo toast shows. It joins Earlier |

- The part opens with its own title, Suggestions, in `text-title` like the two cards beside it. A batch is one section, newest first. Dismiss All needs a confirm. There is still no button that approves a whole reply. A group's button covers only the rows in front of the person and says how many (PROP-11).
- Approve is one undoable step, for one card or for a group.
- Earlier has a card per reply, with when it arrived, then a row for each past suggestion: its sentence and the outcome in words. A reply with nothing left to decide has Remove, which asks first.
- Details starts open for experienced people and keeps each person's choice (`system.md` §15). Each card opens on its own, and cards that arrive later start the way the last one was left.
- Light and dark: `surface-grouped` cards; the stale card uses `warning.wash`, where `text-secondary` and `warning.ink` hold 4.5:1.
- Keyboard: ↑ / ↓ move between cards and through a group's rows. Space opens Details on a card, and checks or unchecks a group's row. ⌘Return approves what is selected, or the group's checked rows. ⌘⌫ dismisses the same. Focus moves to the next card as the decided one leaves. Only the keys and a decision scroll the page. A click leaves the card where it is.
- VoiceOver: a card is a group named by its sentence or title. A row in a group is a check box that reads its change's sentence, its figures, then "The AI says" and the reason. A change to the check boxes announces the new To Budget. A single card has the custom actions Approve, Dismiss and Show Details.
- At 674 wide the column is 626. Amounts of `1,234,567.89` fit both columns, names wrap, and the reason runs across the card.

## 5. Multi-month budget

**A budget opens on one month.** That is the default for every budget, new, opened or imported, at every window width. Several months side by side, like Actual, is one choice away: a month-count menu ("1 Month ▾") with 1, 2, 3, 4, 5, 6 and Auto. The choice covers every budget on this Mac, as today. With no choice made, it is one month, not Auto.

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
- The month count menu sits in the corner over the envelope names, and in View › Months. With one month, it sits above the table at the trailing edge of the category header row, as a small `ghost` menu, so the default doesn't cost the page a row. Auto shows as many months as fit, up to 6. A chosen number stays fixed. A count that doesn't fit at the current width is disabled in the menu, with help "Make the window wider to show 5 months".
- Auto shows 3 months at 1280 and 4 at 1680. Six months need a 2032-wide window.
- One month, chosen or because two don't fit (below 772 of page width), keeps today's single-month layout with the To Budget hero card and drain bars.
- Month header, 64, sticky, with a hairline under it: month name in `text-heading` semibold (the current month in `accent.ink`), To Budget for that month in its money color with its state icon, and the three column heads in caption. The focused month, where the keyboard and the toolbar act, has an `accent.soft` header.
- Each month cell: Budgeted (editable), Spent, Available in `Font.figures` body, Available in its money color with the state icon. The three split the cell 30/30/40, `space-4` apart as in the one-month budget, and never shrink. The drain bar runs under the row, inset like the figures, 3 tall.
- Keys: ←/→ move the selected cell between months, ↑/↓ between envelopes, Return or a digit edits Budgeted. ⌘←/⌘→ shift the whole range one month. Figures cross-fade; columns never slide.
- Dense applies to every month: rows 24.

## 6. Combined registers: On budget and Off budget

Same header as a single account's register: balance summary, then the balance graph over the date filter up to today (ST-9.9), then the table.

**The balance graph is a smooth line,** here and in a single account's register, in place of `.stepEnd`. Each day's value is the balance at the end of it. The line stays flat while the balance holds and eases into a change over 1/30 of the shown range, or one day if that is longer, ending on the day of the change (VAL-6.1). A slope only one day wide would still look like a step over a year. It is drawn with `.interpolationMethod(.monotone)`, the curve Actual uses (`BalanceHistoryGraph.tsx:280`), so it never rises above or falls below the two balances it joins and can't invent a peak or a dip below zero. Area, line and the muted stretch all use it. The hover readout snaps to a day and gives that day's balance. Forecast keeps its own rule (§18).

**A loan's graph falls as its debt is paid** (ST-9.10). Its register draws more owed higher, in neutral ink, and anything overpaid below zero in green. On a loan's page the lead and the graph's readouts say what is owed, and an overpaid figure says it is overpaid (ST-9.10). The sidebar, the register's rows and the Details figures keep their sign. The change reads as a size over "less owed since" or "more owed since" the first date. Cards and combined registers are drawn the usual way up.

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
- The balance is a `lead` summary and the graph a card under it, `space-4` apart. The date menu, search field and filters are one row over the table. Chosen filters stand beside the search field, or on a second row with the count when they don't fit there, so neither the prompt nor a tag is cut.
- The graph gives way so the rows don't: a page 720 or taller draws it 120 high, 600 to 719 draws it 72, and under 600 the card goes. What Needs you takes (§23) comes off the page first. The menu and the figures stay at every height.
- **An account's page never loses its title or its table.** The title and the search row keep their place, and what stands between them (the summary, Needs you, the value strip and the graph) takes what it needs. When that is too much, the graph goes first, by the page's height as above, then the table comes down to its least height, 104 on a page under 600 tall and 164 from 600 up, and only then does the part between them scroll. The summary keeps every figure and Details whatever the height.
- While it scrolls, a 1 pt separator marks the edge with more past it, top or bottom, and the scroll bar shows itself when the page opens or the content grows. The scroll bar stands in the page's margin, so the cards keep their width. The keys that land on a row bring it into view. From any control there, Page Up and Page Down scroll by a screen and Home and End go to the ends. ↑ and ↓ stay with the control, because they open its menu.
- With All dates chosen the list shows everything. The graph runs from the first row dated today or earlier to today, and prints those dates, with their years when the two differ (ST-9.8). Later rows count only in the header's balance. When the first row is dated today, or every row is later, there is no graph card.
- Space for the header is reserved on the first frame, so the table never jumps.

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
  - Bank File (OFX, QFX, QIF, CSV)…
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
- Watch Budget Folder…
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
- Sidebar ▸ one checkmarked item per section (Budget, Wallet, Accounts, Bills, Automations, Goals, Reports, Forecast, Magic Money); ---; Reset Sidebar Order
- ---
- Show Sidebar ⌃⌘S, Enter Full Screen ⌃⌘F (system)

**Go**
- One item per sidebar section, in sidebar order, ⌘1 to ⌘8
- ---
- What-ifs, Statements, Tax, Wrapped (the pages that share a section with another)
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
│  🪄  Magic Money              2    │ a count at the row's trailing edge, inside the current row's fill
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
- Every notice has the ×. What dismissing it means depends on the notice:

| Notice | Kind | × hides it until |
|---|---|---|
| Read-only budget | Warning | The budget closes. "Read-only" then stays as text in the budget switcher's second line, which opens the same explanation |
| Document renamed or moved | Info | It moves again |
| Last backup failed | Error | The next backup fails, or a different problem appears |
| Backup note | Warning | The note changes, or it comes back after a backup without one |
| No backup folder chosen | Warning | The budget next opens, up to three times; then it stays in Settings only |
| Backup folder unavailable | Error | The budget next opens, if it is still unavailable, or it goes again after coming back |
| Bills or interest weren't added | Warning | Something else fails, the next day it still fails, or it fails again after working |
| Snapshot problem | Warning | A snapshot fails for another reason, the next day it still fails, or it fails again after working |
| Finish setting up | Action | For good, for this budget. Help keeps the way back |
| Bill reminder | Info | The next day with something due |
| Imported, withholding, other results | Success | For good. It also leaves on its own when the page changes |
| Check budget found a problem | Error | The next check finds something new |

- The rule behind the table: a dismissal belongs to one message. It is stored per budget as the notice's id and a fingerprint of its text, never as "hide notices". A new or changed problem shows again. When the problem is solved, the dismissal is forgotten, so the same words later are news.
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

- **Room for the undo toast.** The first toast on a page adds 84 pt under its last row (`size-control-large` and `space-5` twice), so the end of the page can scroll clear of it. The room stays until the person leaves the page, because taking it back would move the rows under the pointer. A page that hasn't shown a toast doesn't have it. The working strip adds its own height the same way, and both together when both show.

Words in these wireframes are placeholders that show each string's job. The content-writer writes the real ones.

### What each page changes

| Page | Summary | Changes |
|---|---|---|
| **Budget** | `hero`, unchanged | Sticky header (§16). Nothing else |
| **Goals** | None: the cards are the figures | Archive becomes a collapsed lane with a count |
| **Dashboard** | None: each card leads with its own figure | Tabs (§17). Add Card opens the gallery and is `primary`. "More reports" becomes the All reports rows. Monthly spending loses its duplicate caption (§17) |
| **Statements** | None: the paper is the content | The statement's kind moves from the toolbar to a segmented control at the top of the page, 455 wide, with the period stepper trailing (dropping to its own row under 700). Paper centered at 612. Export PDF ▾ is `primary` |
| **Tax** | None: the buckets are the figures, and a sum of them would mean nothing on a tax form | In-page title goes. Full width. The floating button goes: Choose Envelopes… moves to the section header as `ghost`. "Needs a decision" is the first section, as a `warning` toned card only while something waits. Buckets become `GroupedRows` with a WhatsThis. The year stepper is in the toolbar |
| **Forecast** | `lead`: the forecast balance, with the range beside it | See §18 |
| **What-ifs** | None | Full-width card grid like Goals, `space-4` gaps. New What-If is the toolbar's `primary`. A card holds name, one-line change summary, the difference as the core gives it, and Compare as a `ghost` toggle; ⋯ holds the rest |
| **Net profit** | `lead`: net profit, with Income and Expenses beside it (RC-7.1) | Back and the month stepper lead the toolbar, the span menu and ⋯ trail; Pin moves into ⋯. Chart in a card, then the table as `GroupedRows`, `space-6` apart |
| **Money flow** | `even`: Income, Expenses, Debt paydown and Savings | The canvas sits in a card, as tall as the window leaves (minimum 420). The figures are the statement's own, by Fred's spec |
| **Standard reports** | `lead` with up to two supporting figures | `Hero` goes. Notes on what a figure leaves out move into Details, with one line on the card when anything couldn't be counted |
| **Your reports** (was Custom reports) | `lead`: the report's total | The 230 sidebar and 340 panel go. A report opens as a page like the standard ones; Edit… opens the card editor (§17). The list is a section under the dashboard |
| **Accounts** | `even`: on budget, off budget, and net worth as ST-2 defines it | Needs you comes first while interest waits (§23). Each group is a titled section of `GroupedRows`: tile, name, balance. Cleared and uncleared move to Details per group. Closed becomes a collapsed lane. Add Account is `primary` |
| **Register** | `lead`: the balance, with cleared, uncleared and the interest rate beside it. A loan leads with what's owed (§23) | The balance graph sits in a card under the summary, date filter in that card's header. Search field and filter lead the table. Add Transaction is `primary` |
| **Wallet** | `even`: only the figures with a card behind them | New (§22) |
| **Payees** | None | The takeover keeps its size. `SearchField`, `GroupedRows` with name, count and ⋯. Merge and Delete act on a multi-selection in the footer |
| **Rules** | None | Becomes Automations' second view (§13), and its sidebar row becomes Automations. Its rows already match |
| **Tags** (Settings) | None | `SearchField` once there are more than 10, with New Tag and ⋯ beside it. `GroupedRows` with a checkbox, the chip, which opens its colors, the description, which edits in place, the count and ⋯. Hide and Delete act on every checked tag, from a bar that takes the header row's place. The undo toast sits over the dialog, and ⌘Z works while this page shows |
| **Connect** and **Suggestions** | None | Reading column (§4) |

A drill-in page (Net profit, Money flow, a standard report, one of your reports) shows Back and its own controls, and Reports' tabs give way to them. ⌘[ goes back to the scroll position it left.

## 11. Information levels, page by page

What the median person came for leads. What is one click away is the same click for everyone. The last column is the help a newcomer sees. Explainers show for them alone; the ⓘ rows also show for people with some experience (`system.md` §15). The words are the content-writer's.

| Page | The median person wants | Leads | One click away | A newcomer also sees |
|---|---|---|---|---|
| Budget | What is left, and where | To Budget, then each envelope's available | Notes, automations and history in the envelope's popover; the split bar's figures on hover | Explainer on giving every dollar a job; ⓘ on To Budget and Available |
| Accounts | Whether the balances are right | Three figures, Needs you, balances by account | Cleared and uncleared, closed accounts, bank details | ⓘ on Off budget |
| Register | What happened, and how to add one | Balance, waiting interest, then the table | Running balance, extra columns, import history in ⋯; every rate, one click from the rate | ⓘ on Cleared |
| Bills | What is due and whether it's covered | Three figures, Needs you, Coming up | Paid, Paused and Ended lanes; how a bill repeats and posts in its editor | Explainer on what a bill does to the budget |
| Wallet | What is left on this card | Up to three figures, then every card | Put-away cards; a card's number and PIN, behind a password | Explainer on gift cards; ⓘ on Budget follows purchases |
| Automations | What will happen without me | Next scheduled transactions | Rule stages, extra conditions, Paused and Finished | Explainer on scheduled transactions, or on rules |
| Goals | How close am I | Ring and figure per goal | Pace detail, archive | ⓘ on On track |
| Dashboard | How this month is going | Where your money went, then net profit, debt, bills and goals | A card's report; every other report below | One Explainer about adding cards |
| Statements | A record to read or send | The paper | Nothing | ⓘ on the statement's kind |
| Tax | What to hand to the preparer | Totals and anything undecided | The transactions in a bucket | Explainer on what the buckets are for |
| Forecast | Will I run short | One figure and a range, then the chart | How it was worked out, accounts one by one | Explainer on the range |
| What-ifs | What if I change this | One card per idea | The transactions behind a change | Explainer on nothing here changing the budget |
| Net profit | Did more come in than went out | The figure, income and expenses, then months | Which envelopes made it up | ⓘ on Debt paydown |
| Money flow | Where it went | The flow | Any band's transactions | Explainer on reading it left to right |
| Connect | Hook up my AI app | The switch, then the steps | Setup by hand, what it can see, a snapshot | Explainer on what an AI app is |
| Suggestions | Is this a good change | The sentence, warnings, every before and after, the AI's reason | How it was checked and how it counts, in Details | ⓘ on the first reason, saying it's the AI's words |
| Settings | One setting | Common groups first | More Options in a group | Nothing extra |

## 12. Consent, and the critical takeover

### Before an AI app connects

A `medium` warning takeover, by PROP-10. It shows each time access goes from off to on, whether from Connect or from Settings, because both use `AIAppAccessToggle` and its one call to `turnOn()`. The switch stays off, and nothing can be read, until the person agrees.

```
┌────────────────────────────── 560 ──────────────────────────────┐
│ ▓ ⚠  Let an AI app read this budget?                         ▓ │
├──────────────────────────────────────────────────────────────────┤
│ 👁  [It can read balances, transactions and payees]               │ facts, 15 symbols
│     ▸ [Everything it can read]                                   │ Details, PROP-10.2's list
│ 🏢  [What it reads may go to the company that runs the app, off   │
│     this Mac, under that company's terms. We can't take it back. │
│     Veritas itself sends nothing over the internet]              │
│ ✓   [It can't change the budget. Each suggestion waits for you]  │
│                                                                  │
│ [What to share]                                     section title │
│ ┌──────────────────────────────────────────────────────────────┐ │
│ │ Hide payee names                                       ( ●)  │ │ GroupedRows, 40
│ │ Amounts                                       [ Exact     ▾] │ │
│ │ Accounts and envelopes                  All shared   Choose… │ │
│ └──────────────────────────────────────────────────────────────┘ │
│ [Totals still count what you leave out]                          │ caption, secondary
├──────────────────────────────────────────────────────────────────┤
│                                    [ Cancel ]  [ Allow Access ]  │
└──────────────────────────────────────────────────────────────────┘
```

- **What it can read** (PROP-10.2). The first fact names balances, transactions and payees on the sheet itself. Everything it can read opens in place with the full list: account names and balances, this month's and last month's envelopes and To Budget, goals, missed and upcoming bills, Net Profit by month, three months of transactions, and that amounts are exact. The list says notes are left out unless the person includes them. It starts closed for everyone.
- **Where it goes** (PROP-10.3). Both halves in one fact, never split: the company may receive it, and Veritas sends nothing itself.
- **What the person controls** (PROP-10.5). Payees, rounding, and which accounts and envelopes are left out, before agreeing. These are the same bindings as `SnapshotChoicesForm`, so Connect shows them unchanged afterwards. Choose… swaps the dialog's body for the list with a Back button; it doesn't open a second dialog. The caption says totals still include what is left out.
- The facts follow the choices as they change: with payees hidden, the first fact stops naming payees and the list says so.
- Cancel takes Return and has focus: what an app has read can't be taken back. Allow Access is `primary`, not destructive.
- PROP-10.6's words (private, secure, anonymous, stays on your Mac) never appear.
- After Allow Access, the switch turns on and the setup steps open under it with `settle`. Cancel, × and Esc leave it off.
- At 560 tall the body scrolls between the band and the footer. VoiceOver reads the band, the facts, the disclosure, then the controls.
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
| The file was in the Trash and the Trash was emptied | Save a copy elsewhere | None |
| The file is missing | Save a copy elsewhere | Find it… |
| Saving failed | Try again | Save a copy elsewhere |

- Solid `surface-window`, content centered, top-weighted (40% above, 60% below). No scrim, blur or glass, and the page behind isn't drawn.
- The safe and at-risk lines are facts from the core: the time of the last good save and how many changes came after it. If the core can't say, the line says so.
- The primary never throws anything away. A choice that discards one side opens a danger confirm on top.
- No × and no Esc, since either would leave the problem. Close Budget is the way out that decides nothing; when unsaved work would go with it, or the file is deleted, it confirms first. Quitting asks the same question in the window of each budget whose file is deleted.
- If the problem clears by itself (the disk comes back), it doesn't vanish: the title and symbol change to success and the primary becomes Continue.
- Backup failures, read-only budgets and a damaged budget opened read-only stay notices: nothing the person does next can lose data.
- Arrives with `overlay` as a cross-fade, no rise. Reduce Motion: the same over `fast`. VoiceOver announces the title at once and treats it as modal; focus starts on the primary. Return is the primary.
- At 927 × 560 the column scrolls and its buttons stay pinned at the bottom.

## 13. Bills and Automations

Two sidebar sections, side by side. Money someone expects lives on Bills. Things Veritas does by itself live on Automations, which replaces Rules in the sidebar (symbol `gearshape.arrow.triangle.2.circlepath`). Each has one switch, for its two views.

### Bills

```
│  toolbar:                                    [ List | Calendar ] [⋯] [ New Bill ] │
│                                                                                   │
│  ┌ even summary: Left to pay, Paid, Still coming in (BL-6) ────────────────────┐  │
│  │   each with a note: [530.00 of it is 2 scheduled transactions]              │  │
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
- **The summary says how much of each figure is scheduled** (BL-7 rule 10). The figures follow the cash, so they count scheduled transactions whose cards are on Automations. Under a figure, in the `note` slot, one line gives that part and its count, only when the count isn't zero. It is an `accentLink` to Automations. Left to pay's note also says how many of those are missed (rule 13). Without it the cards here wouldn't add up to the figures above them.
- **Needs you** holds missed, due-today and part-paid bills, and a paycheck that didn't arrive. A missed paycheck uses the same `danger` card with its own words; it is left out of the summary's sums (BL-6), and its card is notice enough.
- **Paychecks** shows once there is one. Until then the front doors are the editor's Type row, the page's ⋯ and the empty page's second button.
- A paycheck card is a bill card. Its figure is `text-primary`, not green: it hasn't come yet. Once received, its card joins the paid lane with "Received", and isn't in the Paid figure. The lane's title follows what it holds (BL-6 rule 7): paid, paid and received, or received only. The figure above it is always Paid in {month}. The Paychecks lane's own Ended row holds paychecks that ran out, and one-time ones that arrived.
- **Posting** (BL-6 rule 10). Post Today asks nothing first, here, on the calendar and on Automations. Post for {date} is in a card's ⋯ whenever the card's date isn't today, before or after it. Post Today, Post for {date} and Mark Paid each show the undo toast.
- **A refusal** is a `ProblemNote` on the item's card or row, stopped ones too. A paid card shows only a refused File As. Resume is hidden when we can't read the item's rule. An active item set to post itself whose account, or the other account of its transfer, stops it shows the reason in the same note without a press, in place of saying it posts itself; the note stands until that's fixed, and a refused action's message takes its place while there is one. Every other item shows a note only after a refused press.
- ⋯ on the page: New Paycheck, and Import and export items as today. The primary is New Bill.
- **Re-file.** The editor starts with a Type row, a two-way segmented control, and a card's ⋯ has File As with the same two. The direction decides which two (BL-7 rule 4): money out offers Bill and Scheduled transaction, money in offers Paycheck and Scheduled transaction, a move offers Bill and Scheduled transaction. The third is never shown, not even disabled. A bill or paycheck can't change direction in the editor. A scheduled transaction can, with What happens, the first row of the card its Name is in. Changing the type moves the card with `settle`; if it leaves the page, the undo toast says where it went. No figure changes.
- A move filed as a bill says on its card that its amount isn't in Left to pay.
- Empty page: an `EmptyState` with New Bill and New Paycheck.
- List's segments and the calendar share one selection and one scroll position per view.
- Keyboard: arrows move between cards, Return opens the card, P marks it paid with the amount field open. VoiceOver reads a card as "Rent, 1,450 dollars, due January 1, in 6 days".

### Paying part of a bill, and one odd amount

Rules: `docs/finance/loans.md` LN-5. Mockup: `design/mockups/interest.html`, views from `bills` on. Every word is in `interest-words.md`.

```
┌─────────────────────────────────┐      ┌─────────────────────────┐
│ Mark Rent paid                  │      │ ┌──┐ Rent            ⋯  │  warning card
│ Paid on   [ Feb 1, 2027      ▾ ]│      │ └──┘                    │
│ Amount    [            900.00 ] │      │ ◷ 600.00 still due      │
│ The other 600.00                │      │ Feb 1                   │
│ [ Still due |    That's all   ] │      │ 900.00 of 1,500.00 paid │
│              [Cancel][Mark Paid]│      │ Mark Paid…              │
└─────────────────────────────────┘      └─────────────────────────┘
```

- **The choice appears only when the amount is short** by LN-5.1's test, under the amount, with the gap's size in its label. At the full amount or more, the popover is the two fields it has always been. Money out starts on Still due, money in on That's all.
- The amount opens on the figure the card shows. When that covers more than one date, one caption names them. It replaces the line saying that one payment clears every missed date, which stops being true (LN-5.4).
- **A part-paid date** is one card in Needs you: what remains at 20, "still due" or "still coming", its date, and how much of the whole is paid in `caption`. It is a `warning` card even after its date, because the person chose to leave it open. A date nobody has touched stays `danger`. The sums still count it as missed (LN-5.6).
- **The part already paid** is its own card in the paid lane, with what's still due as its foot.
- **⋯ on a part-paid date:** Skip Once reads "Skip the Rest". Post Today and Post for {date} are hidden, since it never posts on its own.
- **⋯ on a coming date** gains "Change Amount for Feb 20…", under Skip Once. A one-field popover, anchored to the ⋯ and titled with the bill and the date, takes the new amount. The card then shows the new figure with the usual one in `caption`.
- **Calendar:** one row or tile, on its due date, with the due-today glyph. The day's section shows the card, and To pay and Paid each take their part. The amount of a date can be changed from here too.
- Paychecks do all of this with Mark Received.

### A bill with several lines

Rules: LN-16. A plain bill's editor, card and Mark Paid don't change.

- **"Split…" is the last item in the Envelope pop-up,** under a divider. Choosing it takes the Envelope row away and puts a Split section under the amount's card, with two lines: the envelope it had, and an empty one. "+ Add Split Line" (`ghost`, small) ends the section's header, right above the lines it adds to, like "+ Add a Day" further down.
- Each line is a `SplitLineRow` (`components.md`). One line is always the rest. Removing lines until one is left brings the Envelope row back.
- **The list** shows the total, as for any bill. How it splits is in the editor and in Mark Paid.
- **Mark Paid… opens a medium takeover** on a divided bill, because it holds more than three fields: Paid on and Amount, the choice about the rest when short, then the lines, filled in for the amount typed. It opens once its lines are known, so it never grows as they arrive. Typing an amount moves the lines with it. Mark Paid is dimmed until they add up.

### A bill that pays a loan

Rules: LN-2, LN-3 and LN-16. The payee is the link, so there is no switch and no new row until a loan is chosen.

- **In the editor,** choosing a loan account for Pay turns Envelope into Principal, the only envelope the bill stores. That answers the one-time question where it comes up. In Mark Paid…, the interest and escrow lines each have their own envelope pop-up, filled in from the last payment. When the bill already has a payment that wasn't a transfer into that loan, a caption under the card says earlier payments stay as spending. Changing Pay from the loan to anything else puts a caption there before Save, saying later payments will be spending and won't lower the loan's balance. A payment kept on the loan's side reads the same, with no envelope row. A caption under the card offers Split Off the Interest…, which adds the Principal row to the form and writes nothing until Save. Interest and escrow are asked for in Mark Paid.
- **Mark Paid…** is the takeover above, with Move money's "How much is principal, and how much is interest?" as its lines: Interest, with "about" while it is our figure, Escrow, and Principal, which is the remainder and never typed. A bill for two loans repeats the group under each loan's name, with that loan's share first. Interest that was already added is warned about under its loan's group, and the footer changes to Cancel, Keep and Use as in Move money (§23). With one loan warned about, the buttons name the amounts. With two they are "Keep Both as Typed" and "Use New Interest for Both", and with more, "Keep All as Typed" and "Use New Interest for All".
- **A bill that waits.** A few times a year a bill that posts itself waits instead: on its first payment through the loan, or when the amount it would post isn't what it was last paid with (LN-3). Nothing has gone wrong, so it is the ordinary `warning` due-today card with Mark Paid…, not a `danger` card and not a `ProblemNote`. When the amounts differ, its caption gives what it was last paid, which with the figure above it is the whole story. A first payment has no caption, because Mark Paid… asks for what's missing. Before the date, Mark Paid… stands where the card would say We add it, with the same caption.
- **In its Mark Paid…,** Escrow has the focus and last time's figure, and its caption gives what was paid last time. A first payment has no figure to offer: Escrow is empty, the caption says where to find it and to enter 0 when there isn't any, and Mark Paid is dimmed until it's filled.
- **Paying ahead** is Mark Paid… and then Skip Once. There is no control for it.
- **A paid-off loan's bill** posts nothing more, so its card moves to the front of Coming up with nothing owed, the day it was paid off, and "End Bill" (`ghost`) where Mark Paid… was. It never blocks anything.

### The month calendar

Replaces the Timeline. It sits under the summary, whose figures name their own dates and don't follow the calendar's month.

```
│  ┌ card ───────────────────────────────────────────────────────────────────────┐ │
│  │ December 2026                              Today (ghost)      [ ‹ ] [ › ]   │ │ 40
│  ├─────────┬─────────┬─────────┬─────────┬─────────┬─────────┬─────────────────┤ │
│  │ Sun     │ Mon     │ Tue     │ Wed     │ Thu     │ Fri     │ Sat             │ │ 28, caption
│  ├─────────┼─────────┼─────────┼─────────┼─────────┼─────────┼─────────────────┤ │
│  │         │         │ 1       │ 2       │ 3       │ 4       │ 5               │ │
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

- One `cardSurface`, seven equal columns, `edge-grouped` hairlines, no gaps. A month shows its own weeks, five or six rows, each `size-calendar-row` (104) at least.
- Cell padding 8. The day number is `caption`, medium, top leading. Days outside the month are blank cells inside the same hairlines, with no number (BL-8 rule 11): a gray day with something due on it looked empty. They can't be selected, and VoiceOver skips them. The first weekday follows the budget's setting.
- **Today:** the number in `accent.on-fill` on an `accent.fill` circle of 20, and "Today" in its VoiceOver label.
- **Rows** (cells of 128 and up): up to three rows of 20, 2 apart: small tile, 4, name in `caption`, one line, tail truncation, then the state's glyph trailing at 11. With four or more, two rows and a "3 more" row.
- **Icons** (narrower): 24 pt tiles, two by two, 8 apart, the state's glyph on the tile's bottom trailing corner on a 12 pt `surface-grouped` disc. With five or more, three tiles and a "+3" in the fourth place at `caption`.
- All three filings are on the calendar (BL-8 rule 2), each named for what it is in its label, help and day card. Money in carries an arrow, so it is told apart without color.
- Order within a day: missed, due today, upcoming, paid, received, paused, then by name. What overflows is what needs the person least.
- A paid item is on the day the money moved. The due date it covered shows nothing (rule 3). A payment dated after today shows on its date as paid. Paused dates are drawn from today on only (rule 5).

| State | Glyph | Tile and name |
|---|---|---|
| Upcoming | None | `text-primary` |
| Due today, or part paid | `exclamationmark.circle.fill`, `warning.ink` | `text-primary`, semibold |
| Missed | `xmark.circle.fill`, `danger.ink` | `text-primary`, semibold |
| Paid | `checkmark.circle.fill`, `success.ink` | `text-secondary` |
| Received | `arrow.down.circle.fill`, `info.ink` | `text-secondary` |
| Money in, upcoming or due | `arrow.down.circle`, `text-secondary` | `text-primary`, semibold when due |
| Money in, missed | `xmark.circle.fill`, `danger.ink`, as any missed item. The label says it didn't arrive | `text-primary`, semibold |
| Paused | `pause.circle.fill`, `text-tertiary` | 45% |
| Scheduled transaction | The glyph of its state. Its day card carries the words, since a second mark would crowd the cell | As its state |

- Glyphs, not dots, and no colored cells: a month of washed squares would shout about ordinary days.
- **Selecting a day** gives its cell `accent.soft` and a 2 pt inner `accent.ring`, and shows that day's full cards in a section below, titled with the date. A scheduled transaction shows the same card, says it is one, and has Show Automations in place of Mark Paid. Beside the title sit the day's totals (BL-8 rule 8): to pay, paid, coming in and received, each a label and a figure at body size, only the ones that aren't zero, never netted. A cell shows no total. The calendar opens with today selected. A day with nothing shows one line and a `ghost` that starts a bill due that day.
- Clicking a row or tile selects its day and scrolls its card into view. There is no popover: a busy day has to show whole cards with their buttons, and those already exist.
- Double-clicking an empty part of a day starts a new bill due then. Dragging a bill to another day isn't offered, since it can't say whether it moves one date or all of them.
- Future months show upcoming and paused dates. They can go past the date Left to pay counts to, which is why that figure names its own end date.
- `ViewThatFits` isn't used for the cell's form: the page's width picks one form for the whole grid.
- Month change: the grid cross-fades in place over `fast` as one change; days never slide. The height changes at once when the number of weeks differs. Reduce Motion: at once.
- Keyboard: the grid is one stop. Arrows move by day and week, across month edges; ⌘← and ⌘→ step the month; T goes to today; Return moves focus into the day's cards, Esc comes back.
- VoiceOver: a table with weekday headers. A cell reads "Tuesday, December 1, 5 bills: Rent, paid; Water, due…" with every bill named, whatever the overflow shows.
- `.help` on a row or tile gives the full name, amount and state.
- Increase Contrast: hairlines become `text-tertiary`, glyphs `ink-strong`. Reduce Transparency: nothing changes.
- An empty month keeps the grid, with the section below saying so.

### Automations

```
│  toolbar:                    [ Scheduled | Rules ] [⋯] [ New Scheduled Transaction ]           │
│                                                                                                │
│  💡 Explainer                                                                                  │
│  Needs you                                                                                     │
│  ┌ grouped rows, 56 ───────────────────────────────────────────────────────────┐              │
│  │ ┌──┐ Move to savings                          200.00     [ Post Today ] ⋯   │              │
│  │ └──┘ Checking to Savings, was set for Dec 24                                │              │
│  └─────────────────────────────────────────────────────────────────────────────┘              │
│  Coming up                                                                                     │
│  ┌ grouped rows ─────────────────────────────────────────────────────────────┐                │
│  ▸ Paused  1                                                                                   │
│  ▸ Finished  4                                                                                 │
```

- **Scheduled** and **Rules** sit where Bills has List and Calendar, so the switch in that spot always changes the view. The primary follows the view: one makes a scheduled transaction, the other a rule.
- Rows rather than cards: a scheduled transaction needs no attention once made, and a dozen should be scannable. Tile 24, name and amount on the first line, where it goes and when on the second in `text-secondary`. Row height 56, `GroupedRows`.
- **Needs you** holds missed and due ones (BL-7 rule 13), and any that failed to post, with the reason in `danger.ink` under the name. When its amount is About or Between, Mark Paid… sits before Post Today, since the real figure may differ (as Edit… does for interest, §23). Bills' cards already lead with it.
- **Paused** and **Finished** are collapsed lanes with counts. Paused ones count in no figure. A finished row says how it ended, in rule 15's terms: posted with its date and amount, ended with its last payment, or ended and never posted. It can still be re-filed.
- When a row counts in Left to pay on Bills, its second line says so, so the two pages explain each other.
- ⋯ on a row: Edit…, Mark Paid…, Skip Once, Post for its date (when that isn't today), Post Today, Pause, End, Change Icon…, File As, Delete….
- **Rules** is today's page: stages as sections, sentences as rows. The explanation of stages moves to one WhatsThis on the first stage's title. Its search is a `SearchField` once there are more than ten.
- **The rule editor** opens with one condition and one action as sentences with blanks. "Add a condition", "Add an action", matching any or all, the stage, and the count of transactions it would change are there from the start as text; the stage and advanced operators are under More Options.
- At the 927 minimum the toolbar has 675: the title takes about 90, the switch 153, ⋯ 36 and "New Scheduled Transaction" 226, so it all stays visible. `ToolbarFitTests` covers this page.
- A single empty state per view.

## 14. Closing an envelope or a goal

A `medium` takeover for both, replacing `CloseGoalSheet`. It shares out what is left, or gathers what is missing, and shows the result before anything happens. TB-13 is the rule for every figure here, and goals follow it too (DEBT-8.3).

```
┌──────────────────────────── 560 ─────────────────────────────┐
│ Close Concert tickets?                                    ✕  │ 56
├───────────────────────────────────────────────────────────────┤
│ [What closing does, one sentence]                             │
│                                                               │
│ [Left over]                                       160.00      │ heading, figure 20
│                                                               │
│ [Where it goes]                       Split Evenly (ghost)    │ section title
│ ┌───────────────────────────────────────────────────────────┐ │
│ │ [ To Budget              ▾ ]      [the rest]   100.00     │ │ 56
│ │   40.00 → 140.00                                          │ │ body figures
│ │ ───────────────────────────────────────────────────────── │ │
│ │ [ Groceries              ▾ ]      [       60.00 ]      ✕  │ │ 56
│ │   Available 212.40 → 272.40                               │ │
│ └───────────────────────────────────────────────────────────┘ │
│ + Add an Envelope                                    ghost    │
│                                                               │
│ [90.00 is budgeted here in 2 later months, and stays]         │ body
│ [ ] [Move it to]  [ To Budget ▾ ]                             │ off to begin with
│                                                               │
│ [2 rules and 1 bill still point here]                         │ body, secondary
│ [Restoring it later won't bring this money back]              │ caption, secondary
├───────────────────────────────────────────────────────────────┤
│                              [ Cancel ]  [ Close Envelope ]   │ 64
└───────────────────────────────────────────────────────────────┘
```

**It opens ready.** One row holds the whole leftover with To Budget chosen, and the person splits from there. This follows TB-13.

**It always adds up.** The first row takes whatever the others don't: its amount is text, not a field, and it can't be removed while it is the only one. Every row after it takes a fixed amount. If the others use everything, the first row reads 0.00 and isn't sent, since a row needs an amount above zero.

- **A row** is a place pop-up (to 280 wide, names truncate), an amount field of 140 with arithmetic, and × (24). It offers To Budget and every live, visible, non-income envelope except this one, debt and savings envelopes included, each once. More than 20 choices puts a `SearchField` at the top of the list.
- **Split Evenly** (`ghost`, once there are two rows) fills every row with the core's shares. The first rows get the odd cents (TB-13.7). After it, typing in a row makes the first row the rest again.
- New rows start empty with the field focused. Return in an amount moves to Add an Envelope.
- An amount beyond what is left: the field's invalid state says how far over the rows are, and Close is disabled until they add up. The command refuses too, if the leftover changed while the dialog was open; the dialog then reloads its figures and says so (TB-13.1).
- Every before and after comes from the core's preview, refreshed as amounts change. The dialog does no sums.
- **A shortfall** is the same dialog with the sign turned: the title figure in `money-overspent`, the section asks where to take it from, and the first row takes the rest from To Budget.
- **Warnings, never blocks** (TB-13.6): a source that ends or falls further below zero, To Budget ending below zero, and a destination still overspent after its share each get a line under their row in `warning.ink` with the figure.
- **Later months** (TB-13.8, GOAL-10). Budget already set in later months stays in the closed envelope. The dialog says the total and the number of months. One checkbox, off to begin with, moves it all to one place, and its pop-up shows once checked: the row's place when there is one row, To Budget when there are several or none. It isn't behind More Options, because money staying in a hidden envelope is something to see.
- **A later month that would go below zero** (TB-13.9): a `warning.ink` line names the first one and the amount.
- **What still points here** (TB-13.14): one line with the count of bills, scheduled transactions and rules, as an `accentLink` that lists them. Closing doesn't change them, and the line says new transactions would land in a hidden envelope.
- **Nothing left:** with a leftover of zero there are no rows and Close is enabled at once. Later months still show their line.
- **A goal** is the same dialog with its ring at 52 beside the leftover, and closes with the goal's own motion.
- Closing is one undo step, Close Envelope, with the undo toast. Undo puts back the money and the envelope. Showing it again later brings back only the envelope, and the last line says so (TB-13.12).

**Archive opens this too** (TB-13.13). Archiving an envelope that holds nothing now and nothing later just archives it, with the undo toast. Any other opens this dialog, so an envelope is never hidden with money or overspending in it. The menu keeps both names: Close Envelope… and Archive.

**An archived envelope that holds money again** (TB-13.15), from a late transaction or from before this rule, shows in Budget's archived list with its amount in its money state and a `ghost` Close… that opens this dialog without restoring it.

An income envelope, and every envelope in a tracking budget, is only archived (TB-13.16).

- Where it starts: the envelope's popover and ⋯ (Close Envelope…, above Delete), Budget in the menu bar, a goal's ⋯. Deleting an envelope that has history offers Close first, as the primary.
- A row arrives with `settle` and leaves with `exit`; figures cross-fade over `fast`. Reduce Motion: at once.
- Keyboard: focus starts on Close, since it opens ready. Tab goes through pop-up, amount, ×. ⌘⌫ removes a row, Esc cancels.
- VoiceOver: a row reads "To Groceries, 60 dollars, available goes from 212 dollars 40 to 272 dollars 40". Changing an amount announces the new rest once typing stops.
- At 560 tall the body scrolls; title and footer stay.

## 15. Covering overspending from several envelopes

The cover popover stays for the common case, one envelope covering one shortfall. It gains "Split…" as a `ghost`, which opens §14's dialog with the shortfall and the envelope already chosen, titled for covering and with its own verb on the button. One component (`BudgetSplit`), three jobs: close with a leftover, close with a shortfall, cover.

Covering a past month can leave a later one short. A `warning.ink` line under the rows names the first month, up to this one, where To Budget or a source would newly end below zero, and by how much (TB-14.6). It never disables the button.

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
│  Envelope         To Budget 160.00  Budgeted      Spent      Available         │ 32, opaque
│ ───────────────────────────────────────────────────────────────────────────── │ hairline
│  │ Dining out          ▓▓▓░░         350.00     292.10          57.90        │ rows pass under
```

- One bar, `size-pinned-header` (32) tall in both states, so nothing below moves when it sticks. Columns line up with the rows to the point: it uses `EnvelopeColumns`' widths.
- It leaves the dense card's `GroupedRows` and becomes the same bar at 32 in Dense too.
- **Stuck look:** opaque `surface-window` across the whole page, edge to edge, so rows never show through or beside it. An `edge-grouped` hairline along the bottom. Labels go from `text-tertiary` to `text-secondary`. No shadow, no glass: it sits over figures.
- **To Budget** joins the names while stuck, at the end of the name column, and "Envelope" stays: Ryan wants every column named at a glance (Dec 29). At the 1028 page there is room to spare. At the minimum window the bar column is hidden and the name column is 176, so beside "Envelope" the label goes first and the figure stays alone, in full, with the label in its help and VoiceOver (`ViewThatFits`). The figure is never cut or scaled. Label `caption`, figure `body` semibold in the card's state color (`text-primary`, `money-overspent` when over). Clicking it opens the same actions as the card.
- **When:** To Budget shows only once the card has gone entirely under the toolbar. The bar itself is stuck from the moment it touches.
- **The transition is quick.** The hairline and label color change over `fast`. The figure drops in from 4 pt above with `press`; leaving, it fades over `leave`. It never tracks the scroll position, and crossing the edge back and forth retargets the same spring.
- **Reduce Motion:** everything changes at once. **Increase Contrast:** the hairline is `text-tertiary`, labels `text-primary`. **Reduce Transparency:** no change.
- Changing the month while stuck cross-fades the figure like any other. Editing a budgeted amount updates it, which is the point: the result of an edit is visible at the bottom of a long budget.
- Several months keep their pinned `MonthsHeader` (64), which already shows each month's To Budget. It takes the same stuck hairline and label color, and drops its permanent divider.
- Group headers don't stick. Two pinned layers would leave too little room at 560 tall.
- A row brought into view by the keyboard clears the bar: the scroll inset at the top is 32.
- VoiceOver: one header row, always "Envelope, Budgeted, Spent, Available". To Budget in the bar is a button with the card's own label. It isn't announced when it appears.
- Build: a pinned section header in the existing scroll view (`LazyVStack(pinnedViews:)`) or a top safe-area bar; the stuck state comes from `onScrollGeometryChange` as one Boolean, so scrolling doesn't redraw rows. A UI performance check scrolls 150 envelopes.

## 17. Reports

One sidebar section with four tabs in the toolbar's center: Dashboard | Statements | Tax | Wrapped (`ToolbarSegments`, 319 wide). It opens on the tab last used.

### Dashboard

```
│ toolbar:   [ Dashboard | Statements | Tax | Wrapped ]     [ Main ▾ ] [⋯] [ Add Card ]  │
│                                                                                        │
│  💡 Explainer                                                                          │
│  ┌ card ────────────────────┐ 12 ┌ card ────────────────────┐ 12 ┌ card ──────────┐    │
│  │ [Where your money went]⋯ │    │ [Net profit]             │    │ [Debt paydown] │    │ 12 columns
│  │ 1,120.00                 │    │ 2,030.00                 │    │                │    │ rows of 100
│  │ [change, dates]          │    │                          │    │                │    │
│  │ ▇▇▇▇▇▇▇▇▇▇▇▆▆▆▆▃▃▃░      │    │                          │    │                │    │
│  └──────────────────────────┘    └──────────────────────────┘    └────────────────┘    │
│                                                                                    32  │
│  Your reports                                                    New Report (ghost)    │
│  ┌ grouped rows: name, what it shows, ⋯ ┐                                              │
│                                                                                    32  │
│  All reports                                                                           │
│  ┌ grouped rows ─────────────────────────────────────────────────────────────┐         │
│  │ 📈  Net worth        [one line: what question it answers]              ›  │ 48      │
│  │ 🔀  Money flow       [one line]                                        ›  │         │
```

- The grid keeps its 12 columns, 100 pt rows, 12 gaps and drag to arrange. A card's drag handle and resize corner show on hover and in edit mode only.
- The page menu (Main ▾) shows only when there is more than one dashboard page.
- **When it's narrow.** The tabs and Add Card have `.visibilityPriority(.high)`; the page menu goes to » first, then ⋯. The tabs are how the section is navigated, so they stay on screen (`system.md` §3). At the 927 minimum the toolbar has 675: tabs 319, Add Card about 110, ⋯ 36 and the gaps leave about 170 for the page menu, whose name truncates at 140. That is close enough that `ToolbarFitTests` measures this page in all four tabs, with and without the page menu.
- **All reports** replaces the tiles that all wore one chart icon: each has its own symbol and one line on the question it answers. `SearchField` in its header.
- **Your reports** replaces the Custom reports screen. A report opens as a page and Edit… opens the editor.
- **What it starts with** (RC-10.3, ST-10.11). A new budget has Veritas's five cards in RC's order, then Net worth, "Money flow by envelope" and "Balance with bills" in one row. A budget imported from Actual gets the five in front, and its own cards keep their order, sizes and settings under them. Removing any of them is remembered.
- No cards: an `EmptyState` with Add Card.

### A card

```
┌──────────────────────────────────────┐
│ Title, 15 semibold                ⋯  │ 40; ⋯ on hover and focus
│ 1,812.40                             │ 20 semibold (28 from 5 columns wide)
│ [the change, and the dates]          │ body, text-secondary, up to two lines
│                                      │ 12
│   chart fills what's left            │ min 88
│ ● This month   ┄ Last month          │ caption, only with two or more series
│ ──────────────────────────────────── │ edge-hairline, only with a line under it
│ [350.00 went to loans…]      Fix…    │ body; ghost, small
└──────────────────────────────────────┘
```

- One figure leads. Debt paydown, Net profit and Bills have a second or third that RC names, at `text-body` semibold beside or under it, each with its label. They are never added together on the card.
- **The change** is an amount with a sign and words, never a percentage (RC-1.5). It is in `success.ink` or `danger.ink` for income and net profit only, `text-secondary` for everything else. The core picks the comparison and leaves it out when there isn't enough history, and then the line gives the dates alone.
- **The dates** are always named, because This month ends today (RC-1.2).
- **Lines** are what a figure can't say: a payment that isn't counted, transfers nobody has sorted. Each is a row with its amount and a `ghost` action. They have no symbol and no warning color, since the numbers are right (RC-5.3). They can't be dismissed. A card shows two and "and 1 more", which opens the report with all of them. A card too short for its lines drops the chart first.
- Every figure and part opens the transactions behind it (RC-1.6). Anywhere else but ⋯ opens the full report. ⋯: Edit…, Duplicate, Move to Page, Remove.
- States: loading holds the size and shows the title; too little history says how much it needs; failed is the card form of `ScreenState(.failed)`; an Actual card this version can't draw keeps its place and says so.
- Dark: the same tokens. Legends name the lines, and the second line is dashed, so color is never the only difference.
- VoiceOver: a group named "title, figure, change, dates". Its parts and lines are elements inside it, with "Show chart data" as an action that reads the chart's points through `AXChart`.

### Veritas's cards

The figures, their labels and every line are `docs/finance/report-cards.md` (RC). This table is the look. They sit in this order, three across then two.

| Card | Default, minimum (columns × rows) | Leads with | Then |
|---|---|---|---|
| **Where your money went** | 4 × 3 | Total | One stacked bar, 12 tall, `radius-bar`, 2 pt gaps. Then a row per part: a 10 pt swatch, name, figure. Spending (`chart-expense`), Debt paydown (`chart-debt-paydown`), Savings (`chart-savings`), always in that order and listed even at zero. Unreviewed transfers (`chart-unallocated`) joins them when it has a transaction, with Sort… on its row. A negative part has no width in the bar. Lines: money that came in unreviewed (RC-2.2), a loan inside the budget (RC-3.1), unsorted transfers (RC-5.2) |
| **Net profit** | 4 × 3, 3 × 3 | Net profit | Income and Expenses as two rows, each with a bar from one zero line on one scale: `money-income-fill` and `chart-expense`, 8 tall. A negative one shows its figure and no bar. The change is on Net profit only. Line: unsorted transfers (RC-7.3). Its info text says debt paydown and savings aren't in it and links to Where your money went |
| **Debt paydown** | 4 × 3, 3 × 3 | Debt paydown | Owed on loans beside it, with its own change since the day before the dates began, neutral. Then a row per account with its tile, name and amount, most first. Four or more accounts show three and an "and N more" row holding the core's amount for the rest, so the rows always add up to the figure (RC-6.2). Interest gets a second line under its account only where the payment was split. No chart: the two figures aren't parts of one thing. Lines: a loan inside the budget, paid but not counted (RC-6.4), not a transfer (RC-6.5) |
| **Bills this month** | 6 × 2, 3 × 2 | Left to pay by {date} | Paid in {month} beside it, then the next unpaid bill as a row with a 20 pt tile, date and amount. A count of missed ones in `danger.ink` with its symbol, when there are any. No bar joins the two figures, because late in the month they are about different dates (RC-8.3). No change line |
| **Goal progress** | 6 × 2, 3 × 2 | Added this month | How many dated goals are on track. Up to four goals, or two in 3 columns: ring 52, name, percent, and amount of target in caption. More say "and 3 more". No total target and no overall percentage. No change line |

Where your money went, opened, breaks each part down: Spending by envelope, largest first, Debt paydown by account, Savings by envelope. It also lists Moves between budget accounts, under its own title and outside the total (RC-3.3).

**Fixing a kind from a card** (RC-4). The line's action opens a `small` takeover for one envelope: its name, what it holds in these dates, and three choices as radio rows (Debt paydown, Savings, Spending), none chosen, then the confirm's sentence with how many past transactions change. When every transfer went to loans, Debt paydown is listed first. An open goal's envelope never shows the choices; it says why, and offers File Under Another Envelope…. With several envelopes to sort, the footer says "1 of 3" and Save goes to the next. A payment with no envelope gets the question of what it was, then an envelope picker. When a card changes, its figures cross-fade and its bar eases over `fast`.

**Empty.** Each card says its RC sentence in the card's middle with one `ghost` action where RC gives one, and draws no zero chart. A real zero, such as everything paid, is a figure and is drawn as one.

### Actual's Monthly spending

It stays Actual's card with Actual's number (ST-10.10), and never reads as one of ours.

- The title, then **one signed figure**: the difference, plus or minus, 28 semibold. Below zero is `success.ink`, above is `danger.ink`, zero is `text-secondary`. The sign carries it without color.
- **Two lines** by day of month from zero, unstacked: this month 2 pt solid in `chart-expense` with a 5 pt end mark where it stops, and what it's compared with 1.5 pt dashed in `text-tertiary`. No fill under either, no third series, no end labels.
- **A legend of two names,** and nothing else: no subtitle, no comparison sentence, no "Everything except…".
- Default 4 × 3, minimum 3 × 2. An imported card keeps its size. Its three modes (Single month, Budget, Average) and its filters stay in the editor, and the info text names any filter.
- The ⓘ text is two short sentences at most (ST-10.12). VoiceOver reads the full sentence that the card doesn't show.

A 4-column card is 319 wide at the 1028 page and would be 200 at 674. So under 864 of content (a page of 912), a card up to 6 columns wide takes half the row and a wider one takes all of it, flowing in reading order. The saved layout is untouched and comes back when the window widens.

### Add Card gallery

`large` takeover. Browse on the left, look on the right.

```
┌────────────────────────────── 800 × 540 ───────────────────────────────┐
│ ┌─ 252 ─────────────┬───────────────────── 548 ──────────────────────┐ │
│ │ [ 🔍 Search cards ]│ Spending                                    ✕  │ │ 56
│ │                   │                                                │ │
│ │  Suggested        │ ┌──── 242 ─────────┐ 16 ┌──── 242 ─────────┐   │ │
│ │  Spending         │ │ ┌ live preview ┐ │    │                  │   │ │ 128
│ │  Money in and out │ │ └──────────────┘ │    │                  │   │ │
│ │  Accounts         │ │ Name             │    │                  │   │ │ 15 semibold
│ │  Bills and goals  │ │ [what question   │    │                  │   │ │ caption,
│ │  Looking ahead    │ │  it answers]     │    │                  │   │ │ two lines
│ │  Notes and numbers│ └──────────────────┘    └──────────────────┘   │ │ 212 tall
│ │                   ├────────────────────────────────────────────────┤ │
│ │                   │                  [ Customize… ]  [ Add Card ]  │ │ 64
│ └───────────────────┴────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
```

- Groups are a sidebar list with counts of nothing: just names. A card is filed by the question it answers, never by which app its kind comes from, and every built-in card has exactly one home besides Suggested:

  | Group | Cards |
  |---|---|
  | Suggested | Where your money went, Net profit, Debt paydown, Bills this month, Goal progress |
  | Spending | Where your money went, Monthly spending, Budget analysis |
  | Money in and out | Net profit, Cash flow, Money flow by envelope, Calendar |
  | Accounts | Debt paydown, Net worth, Age of money |
  | Bills and goals | Bills this month, Goal progress |
  | Looking ahead | Balance with bills, Crossover point, Monte Carlo analysis |
  | Notes and numbers | Text, Summary, Formula |
  | Your reports | Each report the person made. The group is left out when there are none |

- A tile is a card with a real preview: the card's own view, drawn from this budget at its minimum size and cropped, never scaled, never made-up numbers. Too little data shows the card's own "needs more history" form.
- Previews load when their tile scrolls in, two at a time, holding their size and fading in over `fast`.
- Click selects (2 pt `accent.ring`, `accent.soft`); double-click or Add Card adds it with good defaults and closes. Customize… replaces the gallery with the editor. Most people never need the editor.
- The new card lands in the first gap that fits, the page scrolls to it, and it wears the ring for `duration-highlight`.
- A card already on the page can be added again, and its tile says so in one line.
- Search covers names, descriptions and questions, across groups.
- Keyboard: ↓ from search into the tiles, arrows between tiles, Return adds, ⌘Return customizes. VoiceOver: "Where your money went, [description], button"; the preview is hidden from it.
- Under 848 wide the dialog shrinks and tiles go to one column.

### Card editor

`large` takeover, for Veritas's cards, Actual's and your reports. It replaces `WidgetConfigSheet` and the 340 pt panel.

```
┌────────────────────────────── 800 × 540 ───────────────────────────────┐
│ Edit Net profit                                                     ✕  │ 56
├────────── 344 ───────────┬───────────────── 456 ───────────────────────┤
│ Name                     │                                             │
│ [ Net profit           ] │     ┌ the card, live, up to 408 ┐           │ neutral.wash
│                          │     │                           │           │
│ Period                   │     │                           │           │
│ [ This month         ▾ ] │     └───────────────────────────┘           │
│ [Compared with November  │                                             │ caption
│  1 to 26]                │                                             │
│                          │                                             │
│                          │                                             │
├──────────────────────────┴─────────────────────────────────────────────┤
│ Reset                                     [ Cancel ]  [ Save ]         │ 64
└─────────────────────────────────────────────────────────────────────────┘
```

- Leading pane: labels above controls, controls full width (296), `space-4` apart, so nothing clips. It scrolls; the preview doesn't.
- Trailing pane: the real card at its size on the page, up to 408 wide, on `neutral.wash`. It redraws 150 ms after a change, keeping the old one until the new is ready, then cross-fading over `fast`. If it can't be drawn, the card's failed form shows there.
- **Veritas's cards have two settings:** the name, and the period in RC-1.2's five forms (This month, a past month, the last N complete months, this year so far, a past year). Under the period, one line says what the core compares it with, or that there isn't enough history. The comparison isn't a choice, and neither is what counts: a card with a figure that means something else would be a different card. Bills this month and Goal progress are about now, so they have the name only.
- **Actual's cards and your reports** have their own options in the same pane. At once: name, dates or mode, which envelopes or accounts. More Options: grouping, chart kind, axis, hidden and off-budget items, filters by condition.
- An option of an Actual card that Veritas doesn't edit is kept as it is and named in one line, so exporting loses nothing.
- Save is the primary, Reset returns to the card's defaults (`ghost`). Esc with changes asks before discarding.
- VoiceOver: after a change settles, the preview's new "figure, change" is announced politely.
- Under 848 wide the panes stack: preview pinned on top at 200, controls under it.

### Wrapped's tab

`§3`'s archive page, unchanged, as the fourth tab.

## 18. Forecast

```
│ toolbar: [Forecast | What-ifs] [ 3 months | 6 months | 10 months | 12 months ]│
│                                                                              │
│  ┌ lead summary ──────────────────────────────────────────────────────────┐  │
│  │ [Balance by Jun 30]                           [Likely range]           │  │
│  │ 14,210.00                                     12,900.00 to 15,400.00   │  │ 40 / 20
│  │ [one line: the lowest point and when]                                  │  │
│  │ ▸ Details                                                              │  │
│  └────────────────────────────────────────────────────────────────────────┘  │
│  💡 Explainer                                                                │
│  ┌ chart card, 280: line, range band, today, zero line, goals' dates ─────┐  │
│  Compare                                             Add a What-If (ghost)   │
│  Goals                                                                       │
│  ▸ Accounts  5                                                               │
```

- The suggested budget section goes, with its Apply buttons and its words. Forecast says what is likely; it never proposes or changes a budget.
- The notes that sat under the figure go in Details, the same at every experience level: the band label, this budget's own warnings, then two lines on what the band is and what it leaves out. One is said sooner: if the forecast can't count something that matters, the summary says so in its context line.
- If the balance is expected to go below zero, the context line says when in `money-overspent` with its symbol. No notice and no card of its own.
- The figures are printed as the core gives them, cents included.
- The months are `ToolbarSegments`, with no ⋯. When the window is too narrow for them they go to », which lists all four with the current one checked.
- Goals are rows: tile, name, and when it gets there.
- Too little history: an `EmptyState` that says how much is needed, not a wide band.
- The chart's data is reachable by keyboard and VoiceOver as today.

## 19. The first screen

What a window shows with no budget open: after a first launch, after Close Budget, and in a new window. The purple full-window screen goes. This is onboarding's split layout (§2) with its source question, so choosing here and choosing in onboarding are one screen (`SourceStep`).

```
┌──────────────────────────── 1280 × 800 ─────────────────────────────────────┐
│ ● ● ●                            │                                          │
│  ◎ Veritas                       │   ┌────────────────────────────────────┐ │
│  lockup, 36, accent.ink          │   │                                    │ │
│                                  │   │   preview of what this choice      │ │
│  [How do you want to start?]     │   │   gives you, real components       │ │
│  28 semibold                     │   │                                    │ │
│  [one sentence]                  │   │                                    │ │
│                                  │   │                                    │ │
│  ┌──────────┐ ┌──────────┐       │   │                                    │ │
│  │ Start new│ │ Actual   │  88   │   │                                    │ │
│  ├──────────┤ ├──────────┤       │   │                                    │ │
│  │ YNAB     │ │ Bank file│       │   │                                    │ │
│  ├──────────┤ ├──────────┤       │   │                                    │ │
│  │ Other app│ │ A Veritas│       │   │                                    │ │
│  │          │ │ budget   │       │   │                                    │ │
│  └──────────┘ └──────────┘       │   └────────────────────────────────────┘ │
│  Recent: [name]  [name]          │                                          │
│                     [ Continue ] │                                          │
│◀──────────── 520 ───────────────▶│◀──────────────────── 760 ───────────────▶│
└──────────────────────────────────────────────────────────────────────────────┘
```

- Left pane: 520, padding 48. The lockup at the top leading, cap height 36, in `accent.ink` on `surface-window`. It is what the launch logo lands on (`motion.md`, Launch).
- Six `AnswerTile`s, two by three, 206 × 88, 12 apart, keeping today's six sources and their accessibility identifiers. Each has a symbol, a name and one line. Start new is selected to begin with.
- Tiles select and don't advance. Continue (`primary`, extraLarge) opens the source's own flow: onboarding for a new budget, the file panel for a file. A double-click on a tile does both.
- **Recent budgets**, when there are any: up to three `ghost` buttons above the footer, and the rest in Open Recent. With recents, Start new isn't preselected; the newest recent has focus and Return opens it.
- Right pane: `surface-window` under `neutral.wash`, with the preview card inset 32. It changes with the choice and cross-fades over `fast`: a new budget's empty envelopes; a budget with accounts and history for Actual, YNAB and another app; a register filling for a bank file; the switcher with a file for a Veritas budget. All drawn from a bundled sample, with a caption that says it's a sample.
- Files dropped anywhere on the window choose their source and continue.
- Below 1100 the right pane hides and the left centers at 560. At 560 tall the tiles scroll under a pinned footer.
- Hello (the very first screen of onboarding) keeps its brand art in the right pane only. Its left pane matches this one, so moving on changes words and never the frame.
- Onboarding's source question gains the two tiles it lacks, so both lists are the same six.
- A failure to open or import shows as a notice at the top of the left pane, with Continue still there to try again.
- Light and dark: tokens only. The brand gradient is left for the launch splash.
- Keyboard: arrows move between tiles, Return continues, ⌘O opens a file from anywhere. VoiceOver: a radio group named by the question; the preview is hidden from it.

## 20. The budgeting lesson

A short story about one month, told in steps. In each, something happens, the person chooses, and the budget shows what came of it. The content-writer and Fred write the story and check the figures; this is its frame.

```
┌──────────────────────────── 1280 × 800 ─────────────────────────────────────┐
│ ━━━━━━━━━━━━━━──────────────────                                        ✕  │
│                                  │   ┌────────────────────────────────────┐ │
│  [What just happened]            │   │  To Budget                         │ │
│  28 semibold, two lines          │   │  0.00                              │ │
│  [The situation, two or three    │   │                                    │ │
│   short sentences]               │   │  Rent          1,200.00  1,200.00  │ │
│                                  │   │  Groceries       400.00    -35.00  │ │ ← changed row
│  ┌─────────────────────────────┐ │   │  Fun money       150.00    150.00  │ │   accent.soft
│  │ [Choice A]                  │ │   │  Car repairs     100.00    300.00  │ │
│  ├─────────────────────────────┤ │   │  Savings         250.00    850.00  │ │
│  │ [Choice B]                  │ │   │                                    │ │
│  ├─────────────────────────────┤ │   │                                    │ │
│  │ [Choice C]                  │ │   │  December, week 2                  │ │
│  └─────────────────────────────┘ │   └────────────────────────────────────┘ │
│  [What that did, one sentence]   │                                          │
│  [The idea to keep, one line]    │                                          │
│  [ Back ]   Skip      [ Next ]   │                                          │
└──────────────────────────────────────────────────────────────────────────────┘
```

**Every step has the same five parts,** in this order: what happened (headline), the situation (two or three sentences), a choice of two or three, the consequence on the board and in one sentence, and the idea to keep in one line.

- Choices are full-width tiles, 424 × 56, 12 apart, title only or title and one line. They take effect at once when clicked, and the person can pick another to compare: the board goes back to the step's start and plays the new one.
- **No choice is wrong.** Each has an honest consequence and the sentence says what it costs. There is no score, check mark, cross or red tile. A choice that leaves an envelope overspent shows that on the board the way the real budget would.
- Next is disabled until something is picked. The choice carries forward: the next step's board starts from what they chose, so the last step looks back on their own month.
- **The board** is made of the real To Budget card and envelope rows, five or six of them, on a preview card, with the date in the story under them. Figures come from the core run on a sample budget in memory, so the lesson can't teach arithmetic the app doesn't do. It touches no real budget.
- **The consequence** plays in order: the rows that change take `accent.soft`, their figures cross-fade, drain bars ease over `fast`, To Budget cross-fades last. All of it inside `story`. Nothing counts up. The highlight stays until the next step.
- The first step can still be done by dragging money to envelopes as well as by choosing.

Suggested steps, for the content-writer to research and change:

| Step | What happens | What it teaches |
|---|---|---|
| 1 | The first paycheck lands | Giving every dollar a job |
| 2 | Rent is due before the next paycheck | Paying what's due first |
| 3 | Groceries run over | Overspending is moved, not hidden: cover it from somewhere |
| 4 | The car needs a repair | Saving a little each month for things that come rarely |
| 5 | The second paycheck, and money left over | Getting ahead: budgeting next month |
| 6 | The month ends | What carries over, and their own choices looking back |

- Progress line as onboarding's, one segment per step. About three minutes in all; no timer.
- Skip leaves for the next onboarding question. Back returns to a step with its choice still made.
- The last step has "Read more" (opens `LearnArticle.zeroSumBudgeting`) as a `ghost` and Continue as the primary. From Help, the lesson ends by closing.
- Under 1100 wide the board moves above the words at the same column width (560), showing To Budget and the rows that matter to the step; the words and choices scroll under it. It never disappears, since it is the lesson.
- **Reduce Motion:** the board changes at once, with the changed rows highlighted.
- **Keyboard:** ↑ / ↓ move between choices, Space or Return picks, Return again goes on, ⌘[ goes back, Esc closes. **VoiceOver:** choices are a radio group; picking one announces the consequence sentence, then the changed envelopes with their new available figures. The board is readable at any time.

## 21. About

A 340 wide window, hugging its content, centered. Top to bottom, `space-3` apart: the app icon at 112, the Veritas wordmark 34 tall in the accent, and the version in body `text-secondary` (selectable). Then `space-4` more and the maker.

```
┌────────────── 340 ──────────────┐
│             [ icon ]            │ 112
│             Veritas             │ the wordmark, 34 tall
│          [version]              │ body, text-secondary
│                                 │ 28
│      ❋  Lattice & Company       │ the horizontal logo, 232 wide
│                                 │ 16
│          [copyright]            │ caption, text-tertiary
└─────────────────────────────────┘
```

- **The horizontal logo,** the rosette with the full name on one line, 232 wide so it sits flush with the copyright line under it: never the rosette alone, and never the name set in a font. At that width the rosette's lines are 1 pt and the letters' thinnest strokes just under half a point, as they were on the two-line logo. It is `LatticeLockup`, one color, `text-primary`: near black in light and near white in dark, as `design/brand/lattice/` draws the two. The ampersand is lighter, 40% in light and 75% in dark. No accent and no shadow. The two-line logo, `LatticeStackedLockup`, is only for a space too narrow for this one.
- Clear space around it is at least the height of its capitals. It isn't a button.
- VoiceOver: one image, "Lattice & Company".
- Increase Contrast draws the ampersand at full strength. Nothing else changes.

## 22. Wallet

Every card a person carries, on one page: gift cards, credit cards, debit cards and transit cards. What a card counts as is Fred's (`docs/finance/wallet.md`, WAL, GC and TR). How a card looks is `components.md`, Card face. The art is `design/card-art.md`. `design/mockups/wallet.html` draws every view below. Words in brackets are placeholders for content-writer.

A card isn't always an account, and the page doesn't make anyone learn that. Each kind behaves the way the plastic does.

| Kind | What it is | Opening it shows |
|---|---|---|
| Gift | An account | Its own register |
| Transit, tracked | An account | Its own register |
| Transit, counted when loaded | A card with no account | Card details, a dialog |
| Credit | A face on a credit card account | That account's register |
| Debit | A face on a checking account | That account's register |

### The page

```
│  Wallet                                                     [⋯] [ Add Card ]   │
│                                                                                │
│  ┌ even summary ────────────────────────────────────────────────────────────┐  │
│  │ [Left on gift cards]     [On transit cards]      [Owed on credit cards]  │  │
│  │ 150.25                   23.60                   696.53                  │  │
│  └──────────────────────────────────────────────────────────────────────────┘  │
│  💡 Explainer (newcomers)                                                      │
│                                                                                │
│  [Gift cards]                                                                  │
│  ╭──────────╮ 16 ╭──────────╮ 16 ╭──────────╮                                  │
│  ╰──────────╯    ╰──────────╯    ╰──────────╯                                  │
│  [Credit cards] … [Debit cards] … [Transit cards] …                            │
│                                                                                │
│  ▸ [Used up]  2                                                                │
```

- **Sidebar:** a section of its own, right after Budget, symbol `wallet.bifold`. It joins View › Sidebar and Go like any section. For someone who has already set their order, it goes in after Budget and nothing else moves. Off for nobody: a budget without cards shows the empty page.
- **Summary:** `even`, with only the figures that have a card behind them (WAL-2.2). One figure fills the card alone. No total of the three, no debit total. With none to show, there is no summary.
- **Sections** in this order, each only when it has a card: gift, credit, debit, transit. Section title, then the grid. The page has no filter and no sort control: the kinds are the filter, and people order cards by hand.
- **Used up** is a collapsed lane with a count, closed for everyone. Its cards are put-away gift and transit cards, latest first, at 35% saturation.
- **The grid** is the app's card grid, 240 minimum and 16 apart.

| Window | Content | Cards |
|---|---|---|
| 1440 | 1140 | 4 of 273 |
| 1280 | 980 | 3 of 316 |
| 1000 | 700 | 2 of 342 |
| 927 | 626 | 2 of 305 |

- **One card** keeps its cell's size at the leading edge. It isn't blown up or centered.
- **Thirty cards** is the same page, scrolled. The section titles don't stick.
- **Toolbar:** `primary` [Add Card]. ⋯ holds [Change Card Password…] once there is one, [Lock Card Details] while unlocked, and [Show Used Up].
- **States:** loading shows each section's faces with empty strips. When figures can't load, the page is the standard error state. Read-only: everything that writes is disabled and Show and Copy still work.

**Empty.** Three cards fanned out by hand, 232 wide and turned −13°, 0° and 13° (`tortoise`, `coffee` and `harbor`, art only), the middle one 24 higher, then a title, one line and [Add Card]. The fan is still. Three cards from the picker, so the first thing someone sees is what they can have. Someone with a credit card account never sees this page: that card is already here.

### Working with a card

- **Click or Return** opens it. **Right-click, ⋯ or ⌃Return** opens its menu. The two menus are the same.
- **Drag** reorders within its kind. The grid makes room with `settle`. A card can't be dropped on another kind. ⌥⌘← and ⌥⌘→ move the focused card, and the menu has [Move Left] and [Move Right].
- **Arrows** move the focus ring by position, across sections and into an open Used up lane. The whole grid is one Tab stop.
- ⌘K finds every card by name and by its kind, and lists the card's main action under it, with the card's name at the end of the row. [Add Card] is there too.

The menu, by kind. A line is a separator.

| Gift | Transit, tracked | Transit, counted | Credit | Debit |
|---|---|---|---|---|
| [Record a Purchase…] | [Reload…] | [Reload…] | [Add Transaction…] | [Add Transaction…] |
| [Add Money…] | [Record a Ride…] | | [Move Money…], filled in as a payment | [Move Money…] |
| [Update Balance…] | [Update Balance…] | | | |
| --- | --- | --- | --- | --- |
| [Copy Number] | [Copy Number] | [Copy Number] | | |
| [Copy PIN] | [Copy PIN] | [Copy PIN] | | |
| --- | --- | --- | --- | --- |
| [Change Design…] | same | same | same | same |
| [Edit Card…] | same | same | same | same |
| --- | --- | --- | --- | --- |
| [Move Left], [Move Right] | same | same | same | same |
| --- | --- | --- | --- | --- |
| [Put Away…] | [Put Away…] | [Remove Card…] | [Remove Card…], for an extra card only | [Remove Card…] |

- Copy items are left out when nothing is saved, not dimmed.
- A credit card account always has one face (WAL-1.4), so its last one can't be removed. Closing the account takes it off the page.
- Removing a face writes no money, so it has an undo toast and no confirm. A counted transit card with a saved number or PIN gets a danger `confirm`, because Undo brings that back only until the budget closes.
- A gift card with no rows has [Delete Card…] in place of [Put Away…] (GC-7.6).
- In Used up the menu is [Bring Back], Copy, [Edit Card…].

### A card's register

Gift cards and tracked transit cards. The header is one card surface in place of the register's `lead` summary and balance graph: a balance that only goes down to zero has nothing to say as a line.

```
│  Corner Coffee                       [⋯] [ Add Money… ] [ Record a Purchase… ] │
│  ┌──────────────────────────────────────────────────────────────────────────┐  │
│  │ ╭──── 256 ────╮  [Left on this card]          Number  ••••••••  Show Copy│  │ rows 32
│  │ │             │  18.40              40 pt     PIN     ••••••••  Show Copy│  │
│  │ │   the art   │  [Purchases take their        Expires           Aug 2028 │  │
│  │ │             │   budget from Gift cards]                                │  │
│  │ ╰─────────────╯                               ◀──────── 360 ───────────▶ │  │
│  └──────────────────────────────────────────────────────────────────────────┘  │
│  ┌──────────────────────────────────────────────────────────────────────────┐  │
│  │ [ Search this card ]                                                     │  │
│  │ Date     Payee                       Envelope          Amount    Balance │  │
│  │ Dec 24   Corner Coffee               Dining Out         −6.10      18.40 │  │
│  │          [6.10 moved from Gift cards to Dining Out]                      │  │ caption
```

- **When the header is under 960 wide** (900 with only Expires in the rows) the art is 200 and the rows go under the figure in the same column. At 927 × 560 the header is about 260 tall and three rows of the table show.
- The art is a button: [Change Design…]. Pressing and holding it is the lamp, below. The envelope's name is an `accentLink` to it in the budget. The Number, PIN and Expires column is drawn only when there is something in it, and its first line shares a baseline with the figure's label. It is 360 wide, so a 19-digit number stays on one line, or 300 with only Expires in it. Show and Hide are as wide as each other, so Copy never moves under the pointer.
- With no card envelope, or with [Budget follows purchases] off, the line under the figure says so and links to [Edit Card…].
- **The caption under a row** says what the budget did (GC-2.2): from, to and how much, and when that is less than the row, that too. Nothing moved, no line. It is `text-secondary` and it isn't a control. A row and its budget move are one undo.
- Cleared, uncleared and [Budget follows purchases] when it is on are in Details under the figure. Details starts open for someone experienced.
- **The main action** is the toolbar's primary: gift, [Record a Purchase…], with [Add Money…] beside it. Tracked transit, [Reload…], with [Update Balance…] beside it. The rest is in ⋯, which has the card's menu plus the register's own items. Reconcile isn't there: Update Balance does its job (GC-4.6).
- **Date about to pass:** a `.warning` notice under the toolbar, a gift card's with Fred's words (GC-8.2). It says nothing about the law.
- **A put-away card** opens the same page with [Bring Back] as the primary and an `.info` notice saying when it was put away.

**A credit or debit card's account** keeps its register as it is (§10), with its cards at the trailing end of the summary: `CardFace(.art)` at 112, name and last four under each in caption, 12 apart. One card with the account's own name leaves the name out, since the register is titled with it. The title keeps the account's tile (its letters or logo, the button that changes them): the card is one face on the account, an account can have several, and this one is already shown below. Two show, then a `ghost` [2 More] opens the Wallet. They stand to the right of cleared and uncleared, and when the window is small the figures stack to leave them that place. Only figures too long for that send them underneath. Clicking one opens its details.

**Card details**, a `small` takeover, titled with the card's name: the whole face at 392 wide, then rows. A counted transit card has Number, PIN, its usual envelope and Expires, with [Edit Card…] and [Reload…] in the footer. A credit or debit card has last four, name on card, Expires and its account as an `accentLink`, with [Edit Card…] and [Done].

### Adding a card

A `medium` takeover, [Add a card]. A segmented control picks the kind and the form changes under it (`fast`). What was typed in a field both kinds have stays. It opens on Gift from the page, and on the section's kind when a section's empty space is right-clicked.

Under the control: the card as it will look, 240 wide and live, with [Change Design…] and the design's name beside it. It starts with the first design in the kind's category that no other card uses, so a first card already looks chosen.

| Gift | |
|---|---|
| Name | Required. The card shows an example name until there is one, and VoiceOver never reads that name as the card's. Eight digits in a row is refused, under the field (WAL-6.6) |
| Balance | Required, 0 or more |
| Where it came from | A pop-up: [Already had it] (the default), [Received as a gift], [From my employer], [A promotion], [Your own money], [A refund or store credit], [Rewards] (GC-3) |
| … then | Gift, employer, promotion: the income envelope. Bought: [Paid from], [Fee] (optional, with its envelope) and [Budget from], the budget it moves (GC-2.4). Refund: the purchase's envelope. Rewards: the card envelope, changeable |
| Set aside in | An envelope pop-up, [Gift cards] preselected, with None. What it does is behind the info button, and only None has a caption |
| Number, PIN | Optional. Shown as typed, so a typo is seen. Hidden for good once saved |
| Expires | Optional. Month and year, or a full date, picked a part at a time from pop-ups. Nothing is filled in, and a date with a part missing can't be saved |
| More Options | [Budget follows purchases], on. What it does is behind the info button |

| Credit, Debit | |
|---|---|
| Account | Credit: open credit card accounts, and any account that can be one. Debit: any account that can have one (WAL-1.3), an off-budget HSA included. An account that can't is listed too, disabled, with one line on why. The last item is [New Account…] |
| Name | Starts as the account's |
| Last four digits | Optional. Takes four digits and stops. A paste of more is refused with one line, and nothing of it is kept (WAL-6.1) |
| Name on card, Expires | Optional |

One line under Account says both cards will show the same figure, when the account already has one. There is no field for a full number, security code or PIN, and one caption says so.

| Transit | |
|---|---|
| Count the money | Segmented: [When I load it] (the default), [As I ride]. In a group of its own above the rest, since it decides what they are. What the choice means is behind the info button (TR-1) |
| Name | As above |
| Usual envelope | [When I load it]: where reloads are filed |
| Balance, Where it came from, Set aside in | [As I ride] only, as for a gift card. [Set aside in] starts on the rides' envelope |
| Number, PIN, Expires | As for a gift card |

- **Making an existing account a card** (WAL-5.3): an account's ⋯ and context menu have [Make It a Gift Card…] and [Make It a Transit Card…] when the account can be one. The same takeover opens without the balance rows.
- **Edit Card…** is this takeover with the kind fixed. Number and PIN show dots, [Replace] and [Erase…]. Replace opens an empty field, and leaving it empty keeps the saved one: only Erase, which is confirmed, loses it. Both can be backed out of with [Keep Current]. Changing the envelope says how much budget moves with it before Save (GC-2.8). Switching how a transit card counts asks what the card says, or says what will be counted as spent (TR-3.5).
- The body scrolls at the smallest window. The kind control and the card stay in the scroll: at 560 tall, pinning them would leave three rows.

### Money dialogs

The first four name the card in their first row and end in a sentence that says what will be written and what budget moves, in the core's figures. The money is one sentence and the budget is the next. It updates a quarter of a second after the typing stops, and an older answer never replaces a newer one. The old sentence stays for that moment so the dialog doesn't jump, with one exception: an amount that can't be read or is refused takes the sentence and the rest row with it. With no budget to move, it leaves that part out. When the save would be refused, the reason is there in its place before Save is pressed. When the save leaves To Budget below 0, a `warning.ink` line under it says what To Budget comes to (GC-2.2).

- **[Record a Purchase…]**, `medium`. The transaction editor with the account fixed: payee, amount, envelope, date, notes. A ride is the same dialog, and starts in the card's envelope. **Bigger than the balance** (GC-4.5): when the card pays some of it, a row [Pay the other 5.60 with] appears with an account picker, starting on None. A line in `warning.ink` says how much it is short until an account is picked, and it stands alone when the card can't pay any. Saving writes two rows and one undo.
- **[Add Money…]** and **[Reload…]** on a tracked card, `small`: amount, where it came from, its rows as above, date. Both start on the last account that put money on the card. Reload starts on [Your own money], and Add Money starts on no answer, because guessing between a gift and money of your own would change what counts as income.
- **[Reload…]** on a counted card, `small`: amount, paid from, the usual envelope, date. The sentence says it counts as spent now.
- **[Update Balance…]**, `small`: [Recorded] with the figure, read only, and [The card says] with the focus. It opens on what is recorded, selected, or on 0 when the card is short. The sentence says what will be recorded and in which envelope. With no card envelope, an envelope row appears and is required. No difference: the button is disabled and there is no sentence. When the card says more, a line and an [Add Money…] link say where a load goes (TR-3.3).
- **[Put Away…]**, `confirm`, neutral. One line on what happens, then a switch, off: [Also erase the number and PIN]. No switch when nothing is saved. **When the balance isn't 0** the same confirm says what is left or how much it is short, and its primary is [Update Balance…], because spending, moving or writing it off has to come first (GC-7.2).

### The card password

One password for the whole budget. It locks numbers and PINs and nothing else, so nothing about money ever asks for it.

| Dialog | When | What is in it |
|---|---|---|
| **Set**, `small` | Saving the first number or PIN in a budget. It replaces the card's dialog and Cancel goes back to it with everything still typed | What it locks. Password, and again. A `warning` line with `exclamationmark.triangle.fill`: forget it and the numbers are gone, and we can't get them back. [Set Password] |
| **Enter**, `small` | Show, Copy, or saving another number while locked | One field. A wrong one keeps the dialog, selects the text and says so in `danger.ink` under the field. [Forgot the Password…] |
| **Change**, `small` | The page's ⋯ | Current, new, again. One line: older backups keep the old password |
| **Forgot**, `confirm`, danger | From Enter or Change | What is lost, with the number of cards. [Erase Numbers and PINs] in `danger.fill`. Then Set, when a number or PIN is waiting to be saved |

- No strength meter. A new password needs at least 8 characters (WAL-6.5b), and that is the only rule. Passwords that don't match say so when the second field is left, not on every key.
- The system's AutoFill can save and fill it. The fields are marked as a password.
- While the key is worked out, the button shows its spinner and the fields are disabled. The dialog doesn't change size.

### At zero

When the person's own action brings a gift card to exactly 0 across all its rows and as of today:

1. The lamp passes over the card. A soft band crosses the art from left to right in a second, and where it falls the card is in its other form: the lamp form in light mode, the day form in dark.
2. A `.success` notice folds in at the top, above anything that scrolls: [This card is empty.] and [Put Away…]. On the Wallet page it names the card: [Corner Coffee is empty.]

- It plays in the card's register, or on its face when the action came from the Wallet page, which scrolls to the card first. The dialog leaves before it starts. From anywhere else nothing plays, and the notice is there the next time either page opens.
- Once per time it reaches zero. Never for an import, a sync, a bill Veritas posted, an undo or a delete, never when a card is opened already at 0, never for a transit card. No confetti, no figure, no sound.
- The notice stays until × or Put Away, and comes back only if the card reaches zero again. Closing it leaves the card open at 0, which is fine.
- **Putting it away** from the Wallet moves the face into Used up with `settle` as the count goes up. From its register, it goes back to the Wallet first. The undo toast is there for 6 seconds.
- **Coming back:** a refund on a put-away card brings it back in the same step, and the toast or the import review says so (GC-7.5). It takes the place of the change's own toast. A change to an account that takes its credit or debit card out of the Wallet says that the same way, and Undo puts both back.
- A picture someone added has no other form. It rises 2 pt and settles, and the notice comes as usual.

### Holding the lamp

Press and hold the art on a card's own page and you are holding the lamp over it. Ryan asked for it on 2026-12-26. It works on the register's header card and on the face in Card details, and nowhere else: on the Wallet page a press is a click or the start of a drag. The words are final and in `card-words.md`.

- **With the pointer:** after 300 ms still down, a soft round pool of light opens under the pointer. Inside it the card is in its other form: the lamp form in light mode, the day form in dark. It follows the pointer while the button is down, stays inside the card, and closes on release. Its radius is 0.32 of the card's width. Moving during the 300 ms doesn't cancel it: the pool opens wherever the pointer is by then. In Card details the face has a strip, and the pool is cut off at its top edge: the strip never changes form.
- **A click is still a click.** Released before 300 ms, it does what the art's button does ([Change Design…]). Once the lamp is on, letting go does nothing else. Moving out of the card keeps the pool at the nearest edge. Esc puts it out.
- **With the keyboard:** the art takes focus as a button. Space held for 300 ms lights the whole card from its middle, since there is no pointer to follow. Letting go puts it out. A short Space or Return opens the picker.
- **Without holding:** the card's ⋯ has Turn On the Lamp, which lights the whole card and becomes Turn Off the Lamp. It goes off when you leave the page or close the dialog, and when the design changes. While it is on, holding the art does nothing more. If the appearance switches while it is on, it stays on and shows the new appearance's other form. It is there for anyone who can't hold a key or a button, and it is the only place the page says there is a lamp.
- **VoiceOver:** the art is a button labeled with the design's name, with Turn On the Lamp and Turn Off the Lamp as actions. Turning it on, here or from the ⋯, announces the design's sentence for the form it brings up: the night sentence in light mode, the day sentence in dark. Turning it off announces that it is off. A hold with the pointer or Space announces nothing.
- **Reduce Motion:** no pool. The whole card cross-fades to its other form, and back on release (`motion.md`).
- **Not saved, not counted.** It changes nothing about the card, plays no sound and adds no undo.
- **A picture someone added** has no other form, so holding does nothing and the ⋯ has no lamp item.

### The sidebar

- Credit accounts stay in Credit, checking in Cash. One new group under Credit and above Investments holds open gift cards and tracked transit cards. No sidebar group shows a subtotal, and this one doesn't either. [Gift and transit cards]: it says exactly what is in it, and [Stored value] or [Prepaid] would need explaining. It shows once there is one.
- Rows drag to reorder as accounts do. The order is the Wallet's, so the two agree. The context menu is the card's.
- A credit account shows its card in the sidebar (`components.md`, Card in the sidebar).

### Levels, words and access

- **Newcomers** see one Explainer, on gift cards being money already set aside, and ⓘ on [Budget follows purchases] and [Count the money]. **Experienced** people get the same page with the register's Details open. Nothing else changes.
- **VoiceOver:** the page is the summary's figures, then a group per kind with its count. The Used up lane says expanded or collapsed. Reaching zero announces the notice and nothing about the lamp. The art's lamp actions are in Holding the lamp.
- **Increase Contrast:** face edges in `edge-control`, the strip's text unchanged (14.58:1 at worst). **Reduce Transparency:** nothing on this page is glass but the toolbar. **Reduce Motion:** `motion.md`.
- **Dynamic colors:** nothing on a face uses the accent. Focus, the primary and links do, as everywhere.
- **Menu bar:** Transactions gains [Add Card…], [Record a Purchase…], [Reload…] and [Update Balance…]. The last three work on the card that is open or picked in the Wallet, and read as that card's own menu does: a gift card has [Add Money…] and a transit card [Record a Ride…].

### What was measured

In the mockup, light and dark: 1440, 1280, 1000 and 927 × 560. Names of 60 characters and figures of 1,234,567.89 and −1,234,567.89 on a face. White and black pictures. The nine kinds of face state side by side. Not measured: the real app, a custom accent, VoiceOver, and how the 300 ms hold feels on a trackpad.

## 23. Interest

Mockup: `design/mockups/interest.html`. What everything means is `docs/finance/interest.md`; this section is how it looks. Every word is in `design/interest-words.md`, which wins wherever this section quotes one. It also has the bill screens in §13 and §24.

Interest has no page. It lives on the accounts that have it, in five places a person already goes: the account, Accounts, the reconcile bar, import review and Statements. An account without a rate looks as it does today, apart from one link on savings accounts and loans.

### One look for estimates

| | Recorded | Estimated |
|---|---|---|
| A figure | `text-primary` | "about" before it, figure in `text-secondary` |
| Said with | Nothing | "about" alone on screen. VoiceOver adds "estimate" |

- **An amount in the books is never drawn as an estimate,** even when the bank hasn't confirmed it, because the balance includes it. The register says so in its Notes column: "Estimate", in the column's own ink, until the row clears. The cleared circle is empty beside it. No tag, no tint. It reads `RegisterRow.isUnconfirmedEstimate`, which the core already has for bills and nothing draws yet, so bills with an About amount gain the same word.
- An estimate is never larger than the recorded figure next to it, and is never the lead.

### The rate on an account

```
┌──────────────────────────────────────────────────────────────────────────┐
│ Balance                        Cleared      Uncleared    Interest rate   │
│ $10,000.00                     10,000.00    0.00         4.40% APY       │ the rate is a figure button
│ ▸ Details                                                                │
└──────────────────────────────────────────────────────────────────────────┘
  Needs you                                                                    only when something waits
┌──────────────────────────────────────────────────────────────────────────┐
│ January's interest                     about 36.64  Skip  Edit…  Add  ⋯  │
│ 4.40% APY, Jan 1 to 31                                                   │
└──────────────────────────────────────────────────────────────────────────┘
  balance graph, filters, table: as today, but a loan's graph (below)
```

- **A loan's graph plots what's owed,** so it falls as the debt falls and agrees with the percentage beside it. Today it plots the signed balance and rises. The hover, the audio graph and the spoken range say "owed" too. A day that is overpaid says so and is never read as a negative amount owed. The register's own amounts keep their signs.
- **Savings:** Interest rate is the third supporting figure. While the table is filtered, "Filtered balance" takes its place, because `lead` holds three.
- **Loans:** the lead is "Balance owed", positive, as of today. "Including interest" and "Interest rate" are beside it. Cleared and Uncleared move to Details and keep their sign. An overpaid loan's lead says it is overpaid, with the amount, and has no "Including interest".
- **Change it in one step.** Clicking the rate opens a `veritasPopover`, 320 wide, with the rate selected. Type, Return, done: it applies from today. From is the only other field. "All Rates…" is `ghost` in the footer. A loan's popover adds that it wants the interest rate and not the APR. On a loan whose interest builds every day it also has More Options, with one checkbox: "Interest a payment doesn't cover is forgiven" (INT-4.11). It belongs to the rate because it starts and ends on a date, as a rate does.
- **All rates:** a medium takeover, newest first, each row the dates it covers and the rate. A future rate sits on top. ⋯ has Edit Rate… and Delete Rate…. "Add a Rate…" leads the footer. A loan's sheet has a second section listing each stretch when it wasn't being paid, with the interest added in it. Changing or deleting one shows what happens to its interest first, in the list of interest changes, and Back reopens the popover with the dates typed.
- **Details** holds what someone checks once: when interest arrives, whether we ask, and how far the last estimate was from the bank's figure, when it was off.
- **No rate:** the figure's place holds "Add a Rate…" as an accent link, on savings accounts and loans only. Any other account that can have interest gets it from ⋯. A valued account and a credit card don't list it. An on-budget loan offers Move Off Budget first.

### Setting it up

One small takeover each. The face asks only what a person knows without a statement in hand, and More Options holds what we assumed.

| | On the face | In More Options | Assumed |
|---|---|---|---|
| **Savings** | Rate, with a unit pop-up (APY, Interest rate). On interest day: Ask me, Add it | Interest arrives (every month, every 3 months). Last arrived on. Goes to (on-budget only) | The last day of every month, each day's balance, and which month is first |
| **Loan** | Interest rate. Paying it now? If yes, Payment. If not, Is interest still building? Check the rate | Interest builds (every day, by the month). Last payment, from the register when it has one. Unpaid interest, Payment day, Lender. When not paying: Not paying since, Interest on added interest (not yet, from a date, as it's added) | How interest builds, from the kind of loan: by the month for a mortgage, every day for the rest |

- **Compounding is asked only when the unit is Interest rate.** The row opens under Rate, every day by default, and the caption shows the APY it makes. With APY there is no question.
- **"Last arrived on" answers two questions:** the day interest arrives, and where we start. A month's last day means the last day of every month.
- **A loan has one dialog.** This is today's Loan details with more in it, not a second sheet. It opens by itself once, right after someone adds a loan with a rate (Ryan). Cancel leaves the loan as it was added. New Account shows the same rate row for savings accounts and loans, and it can stay empty. A savings account that starts with a rate asks before it adds anything.
- **"Is interest still building?"** is the whole question about a loan that charges nothing for now, so nobody needs to know the word "subsidized". Its caption counts accrued or unpaid interest on a statement as yes, so a paused loan that is still building interest isn't answered No. No is a 0% rate from the day payments stopped, kept in the loan's rates like any other. It is wording over the rate history, not a new setting.
- **"Interest starts again"** follows No: a date, or "Not sure yet", which it starts on. A date puts the typed rate back from that day. Not sure yet sets Check the rate to every 6 months, unless it's already more often, so a 0% stretch isn't forgotten (INT-4.10).
- **"Pause its bill"** is a switch, on, under Not right now, with the bill's amount and day in its caption. Choosing Yes later shows "Resume its bill" the same way. Neither shows for a loan without a bill.
- **A new monthly loan** with no payment in its register shows "Last payment: None yet" and, under it, "First payment due". Once a payment is there the row is gone.
- **A last payment we can't take** says why under Last payment, wherever that row is, and Save is off. More Options opens to show it. While More Options is closed, the reason is under the card with any other.
- **A loan's rate above 100%** is asked about wherever it's typed or found, in one warning line by the rate. The first Save shows it and the next one goes ahead. Another rate is asked about again, and a rate the loan already has isn't. When Loan details also has a line about unpaid interest, both show and one more Save answers them.
- **Loan details asks for the rate once.** With a rate set there is no rate field, as on the savings sheet: the rate has its popover, which asks from when. The field comes back when the answer stops interest or starts it again, because that sets a rate too.
- **"Balance includes unpaid interest"** is a switch on the face of Loan details, off to start and always there (INT-4.1g). What saving would add is said under the card, as one entry or as the first and last with their total. With the switch on it covers only the days after the loan was added, and goes when that is nothing. On a loan with no payment yet, the switch also takes "Unpaid interest" away, since that is already in the balance.
- **"Unpaid interest"** says in its caption which payment the figure is about and how much of it the balance has. Its caption can take three lines. When the figure is lower than what the balance has, or higher because its entry has an amount we don't change, one line under it says by how much. The first Save shows it and the next one saves.
- **"Check the rate"** is one pop-up: every month, 3 months, 6 months, once a year, or "Never, it's fixed".
- Opened again, the savings sheet has "Keep track of interest" as a switch at the top and no rate field: the rate has its popover. Off dims the rest. The page then says "Interest is off" under the rate.

### Interest day

- **The row** is the same everywhere: what it is, a line with the rate and the days, the amount, Skip, Edit…, Add, ⋯ (Always Add It, Change Rate…, Show Account). All three are `ghost`, as in Bills' Needs you. There is no `primary`.
- **Change Rate…** opens the rate's own popover from the row, because the row is where someone sees that a rate is out of date. A row that spans a change names both rates: "4.40% APY to Jan 14, then 4.15% APY". Add All gives no warning, since every row already names its rate.
- **Edit… is for someone who knows the real figure** (Ryan, 2026-12-27). It opens Bills' Mark Paid popover (`BillPayPopover`, 320 wide here), anchored to the button: the date it was received, the amount with ours selected, Cancel and Add. Return adds it. The row stays as it is underneath, so nothing moves.
- **The amount isn't a button.** Clicking it did the same thing with nothing to show for it, so Edit… is the one way.
- **A figure they enter is theirs.** It has no "about", and the register never says "Estimate" beside it, even when it equals ours. It stays uncleared until the account is reconciled or the bank's line arrives. Changing an added row's amount or date in the register does the same (INT-3.6).
- **What Edit… takes:** any date from the first day the interest covers through today, and an amount above 0. At 0, Add is dimmed and the caption says to skip it instead.
- **Several months:** oldest first. Only the oldest has Skip, Edit… and Add; the others show their amounts, and take their turn as each is answered, so none can be passed over by accident. Their amounts change if an earlier one is skipped. "Add All 3" is `ghost` in the section header.
- **More than four months:** three show, and one row stands for the others where the first of them would be: how many, "about" their total in the amount column, and their rates when a row on screen doesn't name them. Its answer is "Show Them", which is where the row goes. The core says which months are left out (INT-6.14), and never one that asks something, has no rate or may already be paid. Add All stops before the first that asks something or may already be paid, and its count is only what it adds, whether or not a row for it is showing. The "now comes to" rows shorten the same way, with what the books hold and what the months come to now. Once shown, a list too long for the page scrolls with the summary over the table (§6).
- **On Accounts,** Needs you is the first section, one row per account with its tile, for that account's oldest month: "November's interest, the first of 3". "Add All Interest" is in the header, and never answers a question that isn't an amount.
- **Sidebar:** Accounts carries a count of the waiting interest entries (INT-6.13), in the same style as Magic Money's count. Interest day raises no notice.
- **After adding:** the row leaves, the balance cross-fades, and the toast says "Added January's interest" with Undo. Skipping shows none; ⌘Z undoes it.
- **Automatic:** no row. The interest is in the register with "Estimate" in Notes. Turned on while months wait, those keep their rows until they're answered. The toast still says what was added, with Undo (INT-6.9). Catching up on several months is one toast, "Added interest for 3 months", and one Undo. With unpaid interest typed in Loan details among them, it counts entries instead: "Added 3 interest entries".
- **Already reconciled past that date:** the row waits even on an automatic account or a loan, and its line says the balance may already include this interest (INT-6.5).
- **Later payments may have paid it:** the line says how much of the interest they may already include and what is left to record. One line shows, the first that applies: a match, reconciled past, no rate, then this.
- **It may already be there:** when a row in the register looks like this interest, the row asks "Is this January's interest?" and names it, with "No, Add 36.64" and "Yes, That's It". Neither is the default.
- **Something changed later:** "January's interest now comes to 34.95", with Keep and Use naming both figures.
- **Unpaid interest typed in Loan details** has a row of its own, named by its date and never by a month: "Unpaid interest on Mar 20", with "Brings the loan's unpaid interest up to what you entered" where a month has its rates and days. Its amount is exact, so it has no "about" and is in `text-primary`. It takes its turn by date like the others, has the same answers, and is never left out of a long list. A match, reconciled past or later payments replace its line as they do a month's.
- **A row typed by hand** in a savings account has "Mark as Interest" in its context menu.
- **No rate for some of the days:** the title says where it starts and the line says why.

**When the bank's line arrives,** import review leads with "Is this the interest?": the bank's line and a segmented choice that names both figures, Use 36.71, Keep 36.64 and Add both. A sure match starts on the bank's figure. When the figure in the register is one they entered, the choices are Keep 36.64, chosen to start with, and Use 36.71 (INT-7.4). A possible match starts on nothing, and Import stays off until one is chosen. Afterwards the row holds the bank's amount and date, cleared, and "Estimate" is gone.

**Reconciling:** while interest waits, the strip asks about it before it shows the statement balance: the same row, with Cancel in place of ⋯. Oldest first, one at a time, then the strip becomes today's. Needs you hides while the strip is asking.

**Closing, or moving on or off budget:** the row is at the top of the dialog. Closing dims the rest until it's answered. Moving shows nothing else until then, because what the move changes isn't known before the answer. Closing then offers the bank's final interest as a field. A savings account moving on budget picks where its interest goes, and the caption under that choice gives how many past interest entries go there with it and their total, because they become income in their own months and raise To Budget. A loan with added interest can't move, and the dialog says why.

### A loan's page

- **Being paid:** "Balance owed" at 40, and "Including interest" at 20 with "about" and in `text-secondary`. Size, ink and "about" each keep the two apart, so no one depends on color.
- **Not being paid, and growing:** one context line says we add its interest each month, with "Change…". We add it without asking (Ryan, 2026-12-27): marking the loan is the yes. Details has the interest added so far and when it starts being charged interest itself.
- **Not being paid, and not growing,** as with some student loans: "Including interest" goes when nothing is unpaid, the rate reads "0%", with the rate it goes back to under it when that has a date, and the context line says the loan isn't being paid, with the same "Change…".
- **"Change…" always opens Loan details,** where all of this is set. Choosing Yes for "Paying it now?" opens a First payment row, and the sentence says when we'll add interest for the last time: the interest day before a payment still to come, or the day before one already made (INT-4.1f). There is no second sheet for starting again.
- **Interest changes:** one medium takeover shows what a change does to interest already on a loan before it is saved (INT-6.15). It opens from Loan details, whose Save reads "Review Changes…" while there is something to read, from a stretch edited or deleted in All rates, from keeping payments whole, and from a found rate. It opens over its sheet, which stays as it was, so Back loses nothing. A save that only adds interest skips it, and a line says what it adds: under the card in Loan details, in the stretch's popover, and under a found rate. If what it adds changed since the line was read, the save stops once and the line shows the new figure.
  - **What it shows:** the net change at the top, in words with the amount at 20. How many of each, when there's more than one kind. A warning when payments have no interest recorded. Then Changed, Added, Removed and Kept as they are, oldest first and always with the year. A date or amount that stays the same shows once. Dates stack over amounts when one line is too tight, and no amount shrinks.
  - **It never folds or shortens the list,** because Return agrees to all of it (`system.md` §15). The arrows and Page Up and Page Down scroll it, and its scroll bar shows as it opens.
  - **If the loan changed while it was open,** nothing is saved. The message shows at the top, above the net change, because both are new by then. The list scrolls to it and VoiceOver reads it.
- **Unpaid interest,** in More Options, says under it how much is already in the balance, and that line doesn't change as they type. A figure lower than that shows a warning under More Options once they pause. The first Save shows it if it hasn't shown yet, and the next one goes on. More Options opens with it, so the figure it's about is there.
- **Keeping payments whole:** "Add Interest to the Balance from Dec 16…" in the row's ⋯ menu asks in a confirm, with what is due already as its first sentence. It goes on adding interest, so it asks even when nothing is due yet. When it changes interest already there, the interest changes open instead. If the figures changed before the press, nothing is saved and the confirm opens again with the new ones.
- **90 days without a payment:** one row in Needs you, asked once for each gap: "Are you still paying this loan?" with "Yes, Still Paying" and "Not Right Now…", which opens Loan details with that already chosen, so the person is asked whether interest is still building.
- **A payment on a loan marked as not being paid:** one row, asked once: "Are you paying this loan again?", with "Just This Once" and "Yes…", which opens Loan details with Yes chosen and the payment's date filled in. Just This Once changes nothing and isn't followed by the question again. Cancel in the sheet leaves the row there. On Accounts both questions are one row with "Answer…", which opens the loan. Neither blocks anything.
- **A payment** fills in the interest, with "about" before the field while it holds our figure. Typing removes "about".
- **Counted another way:** an interest row typed into a loan that is being paid gets a warning line under the card (INT-4.1b). It still saves. While we add a loan's interest, a payment's Interest field starts empty with a line under it, and only what is typed above the interest that has built gets the warning below (INT-4.1h).
- **The first payments after a deferment,** typed as a statement shows them: a warning line under the card says how much would be counted twice. The footer changes to Cancel, "Keep 200.00" and "Use 32.33", with the last as `primary`. When all of the interest was already added it's "Use 0.00", still `primary`, and the whole payment goes to principal. The confirm is the footer, so no dialog opens over a dialog.

### When the rate isn't known

"Don't Know the Rate?" under the rate field opens it. On a loan, its first line says the statement usually prints the rate.

1. Balance, the date, and when to ask again. The button names the day: "Ask Again on Feb 1". The page then says "We'll ask again on Feb 1".
2. On the day, a Needs you row asks for the balance. The sheet holds the new balance, its date, and the interest, filled in with what the transactions don't explain. It can be typed over.
3. The answer at 40, and nothing else. Nothing is saved until "Use 4.40%".

- **A loan can fit two rates.** Both show as radio rows with when each is right, the kind of loan's own method first. "Wait for the Next One" asks again after the next statement.
- **Unusually high:** the rate still shows, with a warning line, and Change the Numbers is `primary`.
- **No sense:** no rate and no way to accept one. The title says so, and the card lays out the balances with what's missing, so the person can find it.

### Update all values

Two titled sections, each only when it has something: what things are worth, then "Loan rates". A rate row is the name, when it was last checked, a "Still 7.25%" checkbox, a field for a new rate and ⋯ with "Don't Ask Again". Typing clears the checkbox and ticking dims the field. A row left alone saves nothing and stays due. The Accounts row wears the same caption values do: "Rate last checked Dec 12, 2025".

### Statements and reports

Interest added to a loan is inside Net profit (Ryan, 2026-12-27; INT-17).

- **One caption, on a loan whose principal alone would mislead** (INT-10.2: no payment for more than 45 days, or two months unpaid on a monthly loan): "Plus about 82.06 of unpaid interest" on the balance sheet, its PDF and the Debt paydown card. Nothing else about interest is captioned or footnoted: not estimates, which the register tags, and not waiting interest. The statement's own asterisk note stays.
- **Never in a column.** Waiting and unpaid interest are in no column and no total.

| Page | What shows |
|---|---|
| Balance sheet | The unpaid-interest caption on a loan behind on payments |
| Income statement | An expense line, "Interest added to loans" |
| Owner's equity | "Interest earned off budget" |
| Cash flow | "Add back interest added to loans", under Net profit |
| Net profit | The add-back above Debt paydown |
| Money flow | "Added to loans (no cash)" as a source, and an equal expense, so the two sides still match |
| Tax | Caption on the Interest income bucket while some of it is estimated. One line under the table while something waits, with "Show It". Off-budget interest in Details, and the lender's statement for loan interest in a year with a payment that covered added interest |
| Debt paydown card | Interest added in these dates beside Debt paydown, and the unpaid-interest caption under Owed on loans when a loan is behind |

The PDF is the same paper, so it carries the same caption. Details don't print: what they hold becomes the tax summary's foot note.

### States

| State | What shows |
|---|---|
| No rate | "Add a Rate…" in the figure's place |
| Finding the rate | "Find It Now…" and when we'll ask |
| Couldn't work it out | A failed row where Needs you would be: what happened, and Try Again. The balance and the table still show |
| Off | The rate, and "Interest is off" |
| Closed | The last rate, not a button. No Needs you |
| 0% | "0%", and no row on interest day. On a loan, the context line says it isn't being paid |
| Import, or Magic Money, is saving | Skip, Edit… and Add wait, as every write does |

### Keyboard, VoiceOver, narrow windows, motion

- **Keyboard:** Tab reaches the rate, then each row's Skip, Edit…, Add and ⋯. After a row leaves, focus moves to the next row's Add, or to the table when none is left.
- **VoiceOver order** on an account: name, Balance, the other figures, the context line, Details, Needs you, the graph, filters, the table. The rate is a button: "Interest rate, 4.40 percent APY". A row is one group, "January's interest, about 36.64, 4.40 percent APY, January 1 to 31", with Add, Skip, Edit, Always Add It and Change Rate as actions. A later month adds "after November's". An estimate always speaks "about" or "estimate"; ink is never the only sign. On a loan, "Balance owed" is read first, and "Including interest, about 19,759.12, estimate" second.
- **Announced once:** "Added January's interest, balance 10,036.64".
- **At 927 wide** the row keeps one line. A caption wraps before a button moves. Long figures use the summary's first fallback, all of them under the lead in one row.
- **Increase Contrast:** estimates take `text-primary`. "About" and the captions still tell them apart.
- **Motion:** `motion.md`, Interest.

## 24. Money coming into the budget

Rules: `docs/finance/loans.md` LN-17. Mockup views `moveback` to `markmove`. Every word is in `interest-words.md`.

Money leaving the budget already asks what it was for (`TransferPurposeSection`). The same section now asks where the money is from when it comes in, in the same place, with the same three radio rows and the same Envelope row under them. It shows only when one side is outside the budget.

- **Preselected:** savings from a House or Car account, a loan or debt from a loan.
- **From a loan, income envelopes aren't listed**, and nothing on screen says so.
- **Transaction sheet:** the section sits under the card, as it does for money out. An existing transfer opens with its answer, and it can be changed.
- **On a split line** the line's envelope pop-up is the answer, preselected the same way. A line takes a typed minus when it goes against the rest, as closing costs do on a sale.
- **Mark as Move Money** joins two rows that are already there. When money comes in, a small takeover shows both accounts and the amount and asks the same question. When the deposit was filed as income, a warning line says which envelope it leaves. When nothing needs asking, it still happens at once.
