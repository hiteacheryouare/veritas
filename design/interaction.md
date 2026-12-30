# Interaction notes

Keyboard flows, the arithmetic field and motion.

## Global shortcuts

| Keys | Action |
|---|---|
| ⌘K | Command palette: "Go to account", "New bill", "Move money", any envelope, any screen |
| ⌘N | Quick entry sheet, from anywhere. The Budget toolbar's Add transaction button does the same |
| ⌘← / ⌘→ | Previous / next month on Budget, Net profit, Money flow and the register's month filter |
| ⌘1 … ⌘8 | The sidebar's sections, in the order the sidebar shows them |
| ⌘F | Search the current list |
| ⌘, | Settings popup |
| Esc | Close the top takeover dialog or popover, or leave edit mode |

## Steppers

- Every pair of previous and next arrows has the current view between them: ‹ November 2026 ›. One component (`ArrowStepper` in VeritasDesign) draws them on Budget, Net profit, Money flow, the standard reports, Statements, Tax and Wrapped.
- The middle is plain text. Where a control already lived there it stays in the middle: the period button on Statements (opens the period chooser) and the year menu on Tax.
- Wrapped's arrows are the large size, centred under the spread, with the spread's title between them.
- On Budget and Money flow the window title is the screen name, so the stepper alone names the month or period.
- The label reserves the width of the longest text it can show, so the arrows stay put as it changes. Each arrow's help names its shortcut: "Previous Month (⌘←)", and "Previous spread (←)" on Wrapped.
- Wrapped's spread leaves room for the stepper beneath it. Its narrow stacked layout keeps plain Previous and Next buttons.
- ⌘← / ⌘→, the arrow ids and the disabled states are unchanged.

## Budget

- Add transaction is the Budget screen's primary button (accent fill, ⌘N in its help). It is disabled when the budget is read-only.
- ↑ / ↓ move the selection between envelope rows. Group heads are skipped.
- ⌥↑ / ⌥↓ jump to the previous or next group.
- Return, or typing any digit or operator, opens the Budgeted field of the selected row.
- ⇧⌘D toggles Dense. It keeps the selection and the scroll position.
- Move budget opens with the selected envelope as From.

## Arithmetic fields

Every amount field (budgeted, quick entry, Move money, Paid, split amounts) behaves the same way. This is Actual's behavior.

1. **Open.** The field shows the current value as plain text with grouping separators and no currency symbol: `1,650.00`, `412.00`. The whole value is selected.
2. **Type over.** Typing a number replaces the selection.
3. **Append.** If what you type is a single operator (`+ - * / ^`) while the whole value is selected, it is appended to the value instead of replacing it. Typing `+40` on `412.00` gives `412.00+40`. Source: `reference/actual/packages/desktop-client/src/components/table.tsx:371-382`.
4. **Expressions.** `+ - * / ^`, parentheses and a leading minus are allowed. Grouping separators and a currency symbol inside a number are ignored. Grammar: `reference/actual/packages/loot-core/src/shared/arithmetic.ts`.
5. **Preview.** While the text is an expression, the row shows the result beside the field ("Comes to 452.00").
6. **Return** commits. In the budget it also moves to the next envelope's Budgeted field, and **Shift-Return** to the previous one (`reference/actual/packages/desktop-client/src/components/budget/BudgetTable.tsx:205-213`). In a sheet or form it presses the default button, as it does from any other field.
7. **Tab** commits too. In the budget it does the same as Return, as in Actual. In sheets, forms and popovers it moves to the next field, and **Shift-Tab** to the previous one. There it never saves.
8. **Esc** puts back the value from before editing and leaves the field. Nothing is written. In a sheet or form it closes the sheet.
9. **Invalid input** does not commit. The field gets a red outline and the note "We can't read 412.00+ as an amount." The text stays as typed.
10. **Negative amounts.** Because a lone `-` appends, typing `-50` over a selected value gives `value-50`. To enter a negative number, delete the value first, then type `-50`.

## Accounts and Move money

- In a register, ↑ / ↓ move between transactions and Return edits the selected one. Transfer rows read as a direction plus the other account: `→ To Savings`, `← From Checking`.
- The balance graph covers the register's date filter, and never runs past today (ST-9.9). Moving the pointer over it shows the balance at the end of that day. Hovering is the only interaction; the date filter changes the range.
- Clicking a tag in Notes sets the tag filter to that tag. The tag filter also opens from its popup, and Esc clears it. While a tag filter is on, the Balance column is hidden and the filter bar shows the count and total of the matching rows.
- Move money opens with the current account as From. Tab order: From, To, Amount, Date, then Interest when the destination is a loan. Principal is read-only and is always the rest of the amount.
- Return triggers "Move money" when the amounts add up. Esc cancels.

## Quick entry (⌘N)

- Payee first. Picking a known payee fills the envelope and amount from that payee's history, and the amount is selected so it can be typed over or appended to.
- Tab walks Payee, Amount, Envelope, Account, Date, Notes. Return saves and closes. ⌘Return saves and opens a fresh entry.
- Typing `#` in Notes opens a list of existing tags, most used first, narrowed as you type. ↑ / ↓ pick one, Return or Tab inserts it. A tag that isn't in the list yet is added to it when the transaction is saved. Actual finds new tags in notes the same way (`tags-discover`, `reference/actual/packages/loot-core/src/server/tags/app.ts:30`).

## Settings and other takeover dialogs

Every dialog behaves as Settings does below (`components.md`, Takeover dialogs).


- ⌘, or the sidebar's Settings opens a dialog over the page you are on. The page behind darkens and blurs, as in Bootstrap 6's Dialog. Esc, the close button or a click outside closes it. The page behind keeps its place.
- The popup is modal. The page and toolbar behind it are disabled and hidden from VoiceOver, and the Go shortcuts, ⌘←/⌘→, ⌘N, ⌘K, ⌘F and ⇧⌘D do nothing until it closes. Going anywhere else (a banner's button, an import that opens another budget) closes it. Esc closes only the popup. When it closes, the page takes keyboard focus back, so ↑ / ↓, Return and digits work without a click.
- Sections run down the left: Appearance (theme, accent, app icon, the seasonal touches and Pretend it's), Sidebar, Budget screen (dense rows, show hidden envelopes), Dates & numbers, Celebrations & nudges (show the tour, reset all hints), Backups (with the budgets on this Mac), Import & export, and Magic Money. The open section is on the right.
- The search box matches a catalog of keywords per control ("dark mode", "retention", "location"). Every word has to match. Results replace the open section. A result opens its section, scrolls to the control and highlights it for about a second and a half. A section result opens the section at its top.
- Clicking a section cross-fades the right side. With Reduce Motion the dialog's own arrival is a fade too.

## Tags (Settings)

- Click a tag name to rename it, or press Return on the selected row. Return saves, Esc cancels.
- The color well opens the system color picker. Description, tax bucket and Hidden save as soon as they change.
- Hidden tags still show in notes and count in reports. They are left out of the tag filter and the `#` list.

## Bills

- In the list, the arrow keys move between cards. Return opens the bill, and P is the same as clicking Mark Paid: the amount field opens with the expected amount selected.
- Return in that field marks the bill paid with the entered amount. Esc puts the card back.
- In the calendar, the arrow keys move by day and week, ⌘← and ⌘→ change the month, T goes to today, Return moves into the day's cards and Esc comes back (`layouts.md` §13).

## Goals

- Arrow keys move between goal cards. Return opens the goal.
- Close Goal and Close Envelope open the same dialog (`layouts.md` §14). It opens with To Budget chosen for everything left over, so Return closes it that way, and the person splits from there. Close is disabled until every cent has a place. When a place would end below zero, or a later month would, the warning is there before the button is pressed and doesn't block it. Archive opens the same dialog unless the envelope is empty now and in every later month.

## Reports and Forecast

- Every number in Net Profit and every Sankey node can take focus. Return opens its transactions, the same as a click.
- Forecast: the horizon control is a segmented control (←/→ when focused). Up to three what-ifs; the add button says how many are left.
- Wrapped: ← / → change cards.

## Emoji

Emoji appear in empty states and success moments, one at the end of short copy: "No bills yet 🧾", "Nothing due in the next 7 days 🎉", "Reached 🎯", "No problems found ✅". They are drawn but never spoken: the text carries the meaning, and VoiceOver reads it without the emoji (`Moment`). They are not used in buttons, labels, errors or data, with one exception: the Settings index shows an emoji as the leading icon of each group row. Category and account emoji are separate and unchanged.

## Onboarding

- The first launch and File, New Budget replace the window's content with one conversation. The left pane asks one question to a screen in large type, in plain instructions or the second person (Veritas never says "I"), with a thin progress line on top, Back and Continue at the bottom and Close at the top right. The right pane previews the budget being built (`layouts.md` §2). Escape closes it.
- Every screen opens on a default, so Return always continues. Tiles select and never advance by themselves.
- Order: hello, how to start, whether the person has budgeted with envelopes before, the lesson unless the answer was yes, then name, paycheck, 401(k) and HSA, accounts, starter envelopes and the first assignment. An import skips the lesson and setup, shows what it found and asks to confirm.
- **The experience question is asked once, however the budget arrives.** A budget opened or imported outside the conversation asks it over the window while the file is read, so it adds no waiting. Closing it counts as "A little". A window going back to the budget it had open doesn't ask.
- The lesson is a story about one month in about six steps. Each has a choice, and the board shows what the choice did (`layouts.md` §20). The core runs it on a sample budget in a temporary folder, so it reads and writes none of the person's own. Help, Replay the budgeting lesson runs it again.
- The first assignment uses the core for every figure. "I'll do this later" lands on the Budget screen with a banner that reopens just this step.
- After landing, three coach marks point at To Budget, the month stepper and Move budget. Help, Show the tour again replays them, and Settings, Celebrations & nudges, Reset All Hints brings back every first-time hint.
- Number format and first day of the week are never asked. `LearnArticle.zeroSumBudgeting` opens in the browser from "Read More" on the lesson's last screen and from Help › Read About Zero-Sum Budgeting.
- The same six source tiles, with a preview beside them, are what a window shows with no budget open (`layouts.md` §19).
- "Bank file" is a source tile. Its step follows the envelopes: pick the account, choose a QIF or OFX file, review what is in it, and Continue. The review is the File, Import Transactions sheet.
- While the conversation or the lesson replay is up, the File menu's budget actions and Settings are disabled. The conversation only ever changes the budget it made or imported.

## Motion

Tokens are in `tokens.md`; the full system is in `motion.md`.

| What | Motion | Notes |
|---|---|---|
| Sidebar, ⌘1 … ⌘8, ⌘K | Page fade-through | The old page fades out over 100 ms; the new one fades in over 200 ms, starting 60 ms in and rising 4 pt. Its content appears when loaded, and a spinner only after 250 ms |
| A row opening its page (Accounts to a register) | Push | Comes in 24 pt from the trailing side as the list leaves |
| Dashboard card to its page | Morph | The card grows into the page and shrinks back into its slot. The grid keeps its scroll position |
| Drain bar after a budget change | `fast` | Width eases to the new value when Return commits |
| A figure changed by a commit | `fast` cross-fade | Never rolls through digits |
| Row selection, hover, focus ring | `fast` | Background only |
| Month change | `fast` cross-fade of the figures | Drain bars change at once. No sliding. On a budget with more than 20 envelopes, only To Budget cross-fades and the rows change at once. A held ⌘← or ⌘→ changes without animation after the first press |
| Dashboard drag | `settle` | The card follows the pointer, settles into its slot on release and holds it while the core moves it. Neighbours settle around it |
| Find and reconcile bars | `settle` | The page below settles as one comes or goes |
| Takeover dialogs | `overlay` | Scrim, blur and an 8 pt rise. A loading dialog opens at its final height, and a dialog's height is never animated. Popovers are AppKit's |
| Notices | `settle` | Fold in and out; the page below settles |
| Onboarding steps | `fade` | The question cross-fades in place and the progress line settles to its new length. The preview changes only where the answer changed it |
| Coach mark | `settle` | Moves to its next anchor, or to a target that appears late |
| Wrapped moment change | `story`, `turn` | The figure block and chart cross-fade, the figure rising 12 pt. The reader pages it; nothing advances on its own |

- Amounts never count up or roll. They cross-fade or change in place, and an amount being typed never animates.
- Nothing moves unless the user did something, except the seasonal layers. The loops are listed in `motion.md`, Loops.
- With Reduce Motion on, movement becomes a 150 ms fade at most, and small changes happen at once.

## Focus and accessibility

- The focus ring is `color-focus-ring`, 3.5 px outside the control. It shows on keyboard focus only.
- VoiceOver reads rows as a sentence: "Dining out, budgeted 180 dollars, spent 214 dollars 75, overspent by 34 dollars 75."
- State is never only color. See tokens.md, Color.
