# To Budget quick actions (extends R-BUD-4; the Architect assigns the ID)

Status: draft for the independent Fred's D49 review. TB-12 (Assign withholding) is Built (contract v57), decided by Ryan (option A of the PR #186 review). Owner: Fred. Builds on debt.md (DEBT-8, GOAL-n, DEBT-6 A.6), classification.md (CLS-3, CLS-12) and statements.md. Applies to the Budget screen's To Budget figure and the actions that spend it. Envelope math is Actual's and is not redefined here (R-BUD-1). Amounts are integer cents on the one scale every currency uses (CLS-12.15), summed with checked arithmetic. Nothing here divides except DEBT-8.1's own ceiling. Examples use made-up names and amounts, a 2-place currency written as `$` unless an example says otherwise, and cents in the data lines.

## TB-1 The To Budget card and its popover

- **TB-1.1** The Budget screen shows the month's To Budget figure as a centred hero card. Its label follows Actual's (`ToBudgetAmount.tsx:59`): `To Budget:` when the figure is 0 or more and `Overbudgeted:` when it is negative. The figure is Actual's `to-budget` for the displayed month, unchanged (R-BUD-1). **The $0 state.** When the core's `allAssigned` is true, the card is teal (`color-to-budget-done`) and shows a check and the words "All assigned" in place of the figure; VoiceOver still reads the amount. `allAssigned` is `toBudget == 0 && (budgetedTotal > 0 || forNextMonth > 0)`: $0 because money was assigned or held. An empty month is $0 too, but nothing was assigned in it, so it keeps "To Budget: $0.00" in the normal accent. The shell never derives the flag from an amount.
- **TB-1.2** Clicking the card opens a popover with these rows, each with a subtitle that says what it would do before it is clicked:
  - **Assign to Underfunded** (TB-3)
  - **Fund Goals for This Month** (TB-4)
  - **Hold for Next Month…** (TB-5)
  - and Actual's own rows, as the Budget screen already offers them, with Actual's conditions (`ToBudgetMenu.tsx:30-80`): `Move to an Envelope` (Actual's "Move to a category") when To Budget is above 0, `Cover from a category` when it is below 0, and `Release Held Money` (Actual's "Reset next month's buffer") or `Disable current auto hold` when something is held.
- **TB-1.3** A row that cannot act is disabled and says why in its subtitle: "To Budget is $0.00" when it is 0, "Overbudgeted by $50.00 until you move budget to cover it" when it is negative (the card says Overbudgeted, and the Budget screen's Move budget makes that move), "Nothing is underfunded", "No active goal needs funding". Opening the popover writes nothing.
- **TB-1.4** Assign to underfunded and Hold apply to the **displayed month `M`**, which may be any month Actual has created. Fund Goals for This Month applies to the **current month only** (TB-4.1), and is disabled for any other month with the subtitle "Goals can be funded in the current month only", because DEBT-8.1's months left and carry are defined for the current month.

## TB-2 What the three actions share

- **TB-2.1** They only **add** budget to envelopes, or hold To Budget back. None takes budget from an envelope, none touches a transaction, and none moves money between accounts (a budget change is not a transaction, TB-15.1).
- **TB-2.2** **The cap.** Every amount is clamped to the To Budget that is left at that point. Each write reduces To Budget by what it writes, so the next write is clamped against what remains, as `fundPrincipal` does (debt.md DEBT-6 A.6). To Budget therefore never goes below 0 through these actions, and the sum written is at most the To Budget the action started with. A write that cannot be filled in full is filled in part with what is left (`min(need, To Budget left)`), and the rows after it get nothing.
- **TB-2.3** **Order.** Envelopes are taken in the Budget screen's order: category group order, then category order, then category id. Hidden groups and hidden categories are left out of the automatic actions, so hiding an envelope is never undone by a click. The popover's subtitle says "n hidden envelopes aren't included" when any hidden envelope would otherwise qualify.
- **TB-2.4** **One undo step.** Each action is one command: one SQLite transaction (R-REL-1) and one undo step (R-REL-5), named after the row ("Undo Assign to underfunded"). The plan is computed inside the command from the sheet as it stands, so a To Budget that changed since the popover opened gives the result of the rules on the current sheet. The result line reads "Assigned $412.00 to 3 envelopes" with Undo. Undo restores changed budget cells and notes exactly. A month-note row that an action created is retired by the session's undo (its text becomes NULL), as for any created Actual row.
- **TB-2.5** **Which writes.** Each write uses one of Actual's own budget actions, so Actual reads the file as if the user had made the same move there (parity, TB-7).
- **TB-2.6** **Retired (D83, 2026-12-01).** Through D74 the three actions were disabled in a currency without 2 places, because To Budget mixed the register scale and the budget scale. Every stored amount is now on one scale (CLS-12.15), so To Budget is a true figure in every currency and the three actions run in a yen budget as they do in a dollar budget, with the same caps. The one exception is a budget that still holds amounts saved at the old scale (CLS-12.20): its To Budget can be off by a factor of 100 until the user enters those amounts again, and the CLS-12.20 notice says so. The actions do not run differently there. Veritas does not guess which cells are old.
- **TB-2.7** **A preview is required while the CLS-12.20 notice stands.** In a budget that shows the CLS-12.20 notice (a currency without 2 places, no `amount_scale` marker, and at least one non-zero budget amount, hold, stored goal or Veritas goal, the same test as the notice), Assign to underfunded, Fund Goals for This Month and Hold do not write on the first click. The popover first shows the plan: each envelope or goal with its amount, and the total (for Hold, the amount to be held and the To Budget left after it), in the notice's wording, that some amounts may have been saved at an older scale and could be off by a factor of 100. The user confirms, and only then does the one command run (TB-2.4). The core read returns `requiresConfirm` for these actions in that state (TB-10.1). Once the marker is stamped the actions behave as in any budget. Reason: `goal - budgeted` can be about 100 times too large when a goal was stored at the new scale and a cell is still at the old one, and the TB-2.2 cap would then be the only brake.

## TB-3 Assign to underfunded

- **TB-3.1** **Candidates.** Live, non-income, non-hidden envelopes (TB-2.3). A category of kind `debt_principal` or `savings` is a candidate like any other (CLS-3), since an unfunded loan-principal envelope shows overspent in Actual (debt.md A.6).
- **TB-3.2** **Pass 1: overspent envelopes.** For each candidate with `available < 0`, in order, cover the whole overspending from To Budget: Actual's `coverOverspending` with `from = To Budget` (`actions.ts:518-577`), which adds `min(-available, To Budget left)` to the envelope's budgeted amount and, like Actual, appends its movement note "Reassigned {amount} from To Budget → {category} on {Month dd}" to the month's notes (`addMovementNotes`, `actions.ts:727-777`).
- **TB-3.3** **Pass 2: monthly goal shortfalls.** After pass 1, for each candidate with a **monthly goal** in Actual's own figure, `zero_budgets.goal` for `M` with `long_goal` not 1, and `budgeted < goal`, in order, add `min(goal - budgeted, To Budget left)` to the budgeted amount, as Actual's "Fund goal from To Budget" does (`BalanceMenu.tsx:41-48`, `transferAvailable`, `actions.ts:578-593`). This is the shortfall Actual's goal status calls "Underfunded" (`GoalStatus.tsx:36-60`). Veritas reads the stored figure and never computes templates (R-BUD-6). A long-term goal (`long_goal = 1`) is a target and not a monthly amount, so it is not filled here. A Veritas goal's own monthly suggestion is filled by TB-4, not here. No movement note, as `transferAvailable` writes none.
  - **Since Actual 26.12 the stored goal can exist without a template run (D84, PAR-9).** Saving a category's automations in Actual's editor now records that category's `goal` for the month the editor is showing, without budgeting anything: Actual runs the templates as a dry run and stores the projected goal and `long_goal` (`goal-template.ts:40-90`, `getMonthGoal` at `:456`, release note `goal-on-automation-save`). The meaning of `goal` has not changed. It is still the amount the category's templates call for in that month, and `long_goal = 1` still marks a `#goal` target. Only when it is written has changed. TB-3.3 keeps its rule and reads the stored figure, so a category that Actual now shows as "Underfunded" right after its automations are saved is also one this pass tops up, which is what Actual's own "Fund goal from To Budget" row does for that envelope (`BalanceMenu.tsx:41-48`). Veritas matches Actual here and adds no rule.
  - **Three things to read the figure with.** The figure is per month: saving automations while looking at March stores March's goal and no other month's, so another month reads "Nothing is underfunded" until its goal is stored. The projection ignores To Budget, so the goal can be more than the user can fund, and TB-2.2's cap decides what is written. A stored goal's age is unknown, so each line in the plan's list says where its figure came from: "Goal of $X from Actual's budget automations", never a bare amount.
  - **A budget with old-scale amounts (CLS-12.20).** If the goal was stored by Actual 26.12 at the new scale while the cell is still at the old scale, `goal - budgeted` is about 100 times too large and the cap decides what is written. The CLS-12.20 notice is the warning, and the action does not behave differently.
- **TB-3.4** **Pass 1 before pass 2.** Overspending is covered before any goal is topped up, and pass 2 reads each budgeted amount after pass 1.
- **TB-3.5** **The subtitle** reads "{n} envelopes, ${total}" from the same rules, with the list a tap away, and "Nothing is underfunded" when `n` is 0. Disabled when To Budget is 0 or below.
- **TB-3.6** **Retired (D83).** Assign to underfunded runs in every currency (TB-2.6).

## TB-4 Fund Goals for This Month

- **TB-4.1** **Candidates, and the month.** The action is offered only when the displayed month is the **current** month, because DEBT-8.1 defines months left and carry for the current month. For a past or a future month it is disabled (TB-1.4). Each Veritas goal (DEBT-8) with status `active`, whose category is live and not hidden, in order. Goals that are `reached`, `closed` or spent (DEBT-8.2, GOAL-10) get nothing, because a reached goal has no refill suggestion.
- **TB-4.2** **The amount.** The goal's monthly suggestion for `M` as the Goals screen shows it (DEBT-8.1: `remaining = max(0, target - carry)`, `monthly = ceil(remaining / months_left)`), and for each goal the need is `max(0, monthly - budgeted(M))`. Its budgeted amount is raised by `min(need, To Budget left)`. Following the suggestion leaves the carry unchanged (DEBT-8.1, G-1b), so running the action twice in a month writes nothing the second time. It never lowers a budgeted amount that is already above the suggestion.
- **TB-4.3** **Skipped, and said so.** A goal with no target date has no suggestion (DEBT-8.1), and is skipped and listed in the subtitle: "1 goal skipped because it has no target date", and "N goals skipped because they have no target date" for more than one.
- **TB-4.4** **Writes.** `transferAvailable` (`actions.ts:578-593`): the budgeted cell only, no movement note, no transaction. The goal's status is re-tested by DEBT-8.2's rule after the command (a goal whose available now reaches the target becomes `reached`).
- **TB-4.5** **The subtitle** reads "{n} goals, ${total}", and "No active goal needs funding" when `n` is 0.

## TB-5 Hold for next month…

- **TB-5.1** This is Actual's hold (`budget/hold-for-next-month`, `actions.ts:486-512`, and `calcBufferedAmount`, `actions.ts:34-41`), which Veritas already implements (`holdForNextMonth(month:amount:)`, `resetHold(month:)`). The row is offered when To Budget is above 0 and nothing is auto-held, as Actual's menu offers it (`ToBudgetMenu.tsx:46-54`). It opens a field "Hold this amount:" that defaults to the whole To Budget and accepts arithmetic like every amount field (R-BUD-3). The button is "Hold".
- **TB-5.2** **The clamp.** `change = min(max(amount, -held), max(To Budget, 0))`, and the new hold is `held + change`. Holds add up, a negative amount releases part of a hold, nothing above To Budget is held, and nothing is held or released when To Budget is 0 or below (Actual returns `false`), and Reset is the way to release then.
- **TB-5.3** **What it writes.** The month's `buffered` figure only. Held money leaves To Budget for the month and reappears in next month's To Budget. Reset (`resetHold`, `actions.ts:514-516`) sets `buffered` to 0.
- **TB-5.4** **Retired (D83).** Hold runs in every currency. Actual clamps the hold against To Budget, which is a true figure on the one scale (TB-2.6).

## TB-6 Naming

- **TB-6.1** **Decision (Ryan, 2026-11-26), on Fred's ruling: both names stay. The Budget screen's action is "Move budget" and is not renamed "Move money".** "Move money" is already the register's action for a transfer between accounts (R-XFER-1, `MoveMoneySheet`, the command palette and ⌘K). That action writes a pair of transactions. Moving budget between envelopes writes no transaction and does not change any balance (TB-15.1, classification CLS-2). One name for both would invite a user to think an envelope move is a transfer or the reverse. Actual keeps them apart too: "Transfer to another category" and "Move to a category" for budget, a transaction transfer for accounts.
- **TB-6.2** **Exact labels.**
  - Register toolbar, command palette: **Move money** (accounts, unchanged).
  - Budget toolbar and its sheet title and button: **Move budget** (envelopes, unchanged).
  - To Budget popover: **Assign to Underfunded**, **Fund Goals for This Month**, **Hold for Next Month…**, and the existing **Move to an Envelope** (Actual: "Move to a category"), **Cover from a category**, and **Release Held Money** (Actual: "Reset next month's buffer"). Button and menu labels are Title Case (Ryan, 2026-12-21).
- **TB-6.3** **Tour wording for the hero card** (`TourWords.swift`, `.toBudget`). Approved text, verbatim: "To Budget is money that's come into your budget but isn't in an envelope yet. Once you've assigned all of it, the card reads All assigned. If it goes below zero, the card says Overbudgeted until you move budget from an envelope to cover it." It says "come into your budget", not "the money you have": the figure is Actual's `to-budget` (TB-1.1), which does not read account balances or off-budget accounts (CLS-9). The negative case follows TB-1.1 and TB-1.3.

## TB-7 Parity with Actual

| Veritas | Actual | Source |
|---|---|---|
| Hold, Reset | `holdForNextMonth`, `resetHold`; the clamp `min(max(amount, -buffered), max(toBudget, 0))` | `actions.ts:34-41, 486-516`; `HoldBufferModal.tsx`; `ToBudgetMenu.tsx:46-54` |
| Pass 1 | `coverOverspending` from `to-budget`, with the movement note | `actions.ts:518-577, 727-777` |
| Pass 2 and TB-4 | `transferAvailable` ("Fund goal from To Budget", `fundAmount = min(goal - budgeted, toBudget)`), no note | `actions.ts:578-593`; `BalanceMenu.tsx:41-48` |
| Underfunded | `GoalStatus`: for a monthly goal, `budgeted - goal < 0` | `GoalStatus.tsx:36-60` |
| Not done | "Apply budget template" and "Overwrite with budget template", which run `#template` notes by priority over the categories (the unbudgeted ones unless forced), spending To Budget, and write `goal` and `long_goal` | `BudgetMonthMenu.tsx:85-93`; `goal-template.ts:71-116, 240-300` |

Actual shows its "Fund goal from To Budget" row and the Underfunded status only when its goal-templates flag is on (`BalanceMenu.tsx:30`, `GoalStatus.tsx:36-60`). Veritas does not depend on that flag (DEBT-8, the Goal definition), so this is a difference of availability and not of rule. TB-3.3 reads only a stored `goal` figure, which exists only after Actual's templates have run or, since 26.12, after a category's automations were saved (D84, PAR-9), so a file with no stored goals gets pass 1 only, and "Nothing is underfunded" is then true to the stored data. Veritas does not run Actual's template engine (R-BUD-6), and these actions are not an equivalent of it. TB-3 and TB-4 write budgeted amounts only. A budget whose goal categories carry `#template` lines can still run Actual's own apply in Actual. Both write budget cells without a transaction and clamp to To Budget.

## TB-8 Worked examples (tests)

Month `M` is 2026-11. Envelopes in Budget screen order: Groceries, Gas, Insurance, Old Gym (hidden).

1. **Assign to underfunded.** To Budget 50000. Groceries available -12000, Gas available -3000, Old Gym (hidden) available -5000, Insurance budgeted 5000 with a monthly goal of 20000 (`long_goal` 0). Pass 1: Groceries covers 12000 (To Budget 38000), Gas 3000 (35000). Old Gym is left out. Pass 2: Insurance 20000 - 5000 = 15000 (20000 left). Written: Groceries +12000, Gas +3000, Insurance +15000, total 30000, To Budget after 20000. Two movement notes, one per covered envelope, none for Insurance. The subtitle reads "3 envelopes, $300.00" and notes "1 hidden envelope isn't included".
2. **The cap bites.** To Budget 10000, the same envelopes. Pass 1: Groceries covers `min(12000, 10000)` = 10000 (it stays 2000 short), To Budget 0. Gas, Insurance get nothing. Total 10000.
3. **Nothing to do.** To Budget 0 or negative: Assign to underfunded is disabled ("To Budget is $0.00"). With To Budget 50000 and no envelope below 0 or below its monthly goal: "Nothing is underfunded".
4. **Fund Goals for This Month.** "New laptop": target 150000, target date 2027-06-15, carry 0, budgeted 5000 in `M`. Months left from 2026-11 through 2027-06 is 8, `monthly = ceil(150000 / 8)` = 18750, need 18750 - 5000 = 13750. "Trip": target 60000 due 2027-03-31, 5 months left, `monthly` 12000, budgeted 12000, need 0. "Emergency" is `reached`: nothing. To Budget 10000: Laptop gets `min(13750, 10000)` = 10000, shown "$100.00 of $137.50". Run again with To Budget 20000 and Laptop budgeted 15000: need 18750 - 15000 = 3750.
5. **Idempotent.** The setup of example 4 but with To Budget of 20000: the first run funds the whole 13750 (budgeted 18750, To Budget 6250). Running the action again writes 0, because budgeted 18750 equals the suggestion (need 0).
6. **Hold.** To Budget 35000, nothing held. The field defaults to 35000. Hold 20000: To Budget 15000, "For next month" 20000. Hold -5000 (a release): change `max(-5000, -20000)` = -5000, held 15000, To Budget 20000. Hold 30000: change `min(30000, 20000)` = 20000, held 35000, To Budget 0. Reset: held 0, To Budget 35000. With To Budget 0 the row is disabled, so a release needs Reset, because Actual's hold does nothing when To Budget is 0 or below.
7. **A budget without 2 places (D83).** A yen budget that carries the `amount_scale` marker (no notice, no TB-2.7 preview), with ¥50,000 of income (stored 5000000) and ¥49,500 budgeted (stored 4950000). To Budget reads 5000000 - 4950000 = 50000, ¥500, a true figure. Envelopes: Groceries available -1200000 (¥12,000 over) and Insurance budgeted 500000 with a monthly goal of 2000000. Assign to underfunded: pass 1 covers `min(1200000, 50000)` = 50000 into Groceries (it stays 1150000 short, TB-2.2) and To Budget is 0, so Insurance gets nothing. The result line reads "Assigned ¥500 to 1 envelope". The same steps in a dollar budget give the same arithmetic in cents. Nothing is disabled.
8. **Fund Goals for This Month in another month.** On 2026-11-22 with the Budget screen showing 2026-10 or 2027-01, the action is disabled with "Goals can be funded in the current month only". Assign to underfunded and Hold stay available there.
9. **One undo step.** After example 1, Undo restores Groceries, Gas and Insurance to their earlier budgeted amounts and the month's notes to their earlier text, as one step.
10. **A goal stored when automations were saved (D84, PAR-9).** Month `M` is 2026-11. The user saved Insurance's automations in Actual 26.12 while looking at November. Actual stored `goal` 20000 with `long_goal` empty for November and budgeted nothing, so Insurance's budgeted amount is 5000. To Budget 50000, no overspent envelope. Pass 2: 20000 - 5000 = 15000, written (35000 left). The list line reads "Insurance +$150.00, goal of $200.00 from Actual's budget automations". Looking at December the same pass reads no stored goal and writes nothing for Insurance: "Nothing is underfunded".
11. **A `#goal` target is not a monthly goal.** Vacation has `goal` 300000 with `long_goal` 1 (a `#goal` target, or Veritas's own goal, D36) and budgeted 10000. Pass 2 skips it. A category with a null `goal`, or a `goal` of 0, has no need either.

## TB-9 Decisions and open questions

**Decisions (Ryan, 2026-11-26)**

1. **Naming.** Both names stay: "Move budget" is for envelopes and "Move money" is for accounts (TB-6).
2. **"Assign to underfunded"** tops up to Actual's own stored goal figure for the month, the non-long goal (TB-3.3). A Veritas goal's own monthly suggestion is filled by "Fund Goals for This Month" (TB-4).

**Open questions.** The defaults above stand until answered.

3. **Partial fills.** Default: the first envelope that cannot be filled in full gets what is left (TB-2.2). The alternative skips an envelope that cannot be filled in full.
4. **Hidden envelopes.** Default: left out and mentioned (TB-2.3). The alternative includes them.
5. **Running these actions in a currency without 2 places.** Resolved by D83 (Ryan, 2026-12-01): they run, because every currency has one scale and To Budget is a true figure (TB-2.6).

## TB-10 What the contract must carry, and how to implement it

- **TB-10.1** **A core read, not Swift.** `toBudgetActions(month:today:)` returns everything the popover shows, because the shell computes no figure (PLAN section 6.1): the To Budget figure and its state (positive, zero, overbudgeted), and for each of the three actions whether it is enabled, its disabled reason (TB-1.3, TB-1.4), whether the action needs a preview first (TB-2.7), its plan with the amount for each envelope or goal and the total, the number of hidden envelopes left out (TB-2.3), and the goals skipped with their reasons (TB-4.3). The subtitles are formatted from these figures. The read writes nothing.
- **TB-10.2** **Two new commands.** `assignToUnderfunded(month:)` and `fundGoalsMonthly(month:)`, each one command and one undo step (TB-2.4). Hold uses the existing `holdForNextMonth(month:amount:)` and `resetHold(month:)`. A command re-plans from the sheet inside its transaction (TB-2.4), so it takes no plan from the read.
- **TB-10.3** **Implementation note: apply each write before planning the next.** A command that touches several envelopes must apply each write to its working copy of the sheet, and read To Budget, each budgeted amount and the month's notes from that updated copy, before it plans the next write. Planning every write from the sheet as it was at the start has two faults: the clamps never shrink, so the total can exceed To Budget (TB-2.2), and each movement note is built on the month's old notes and overwrites the one before instead of appending (TB-3.2). Examples 1 and 2 catch both: example 1 must append two notes, and example 2 must stop at 10000.
- **TB-10.4** **Undo.** A budget cell the command created comes back from undo as a 0-budgeted row, because the session's undo retires a created cell and does not delete it. It carries no goal figure: a cell these commands create is written with the budgeted amount only, and the retired form of a created cell clears `goal` and `long_goal` (MIG-7.5). Changed cells and notes return exactly (TB-2.4).


## TB-11 The hero's figures and allocation bar

The To Budget card shows the totals Actual shows beside To Budget, and a bar of where the month's money went. Every figure is a core field (TB-10.1's rule); the shell adds, negates and classifies nothing; it only chooses which core stats to show.

**The identity.** `To Budget = (income + from last month) + overspent last month (at most 0) - the expense groups' budgeted - held for next month`. Spending is not in it: a purchase lowers its envelope, not To Budget.

- **TB-11.1** **Stats.** Four, in this order, each its own accessibility element:
  - **Available funds**, `availableFunds`: Actual's `available-funds`, income plus from last month. A tooltip names the two: "Income {x}, from last month {y}". Always shown.
  - **Overspent in {previous month}**, `overspentLastMonth`, as it comes (at most 0). Shown only when not 0.
  - **Budgeted**, `budgetedTotal`: the sum of `budgeted` over every expense group, hidden groups included, as a positive figure. `BudgetMonth.budgeted` is Actual's negated total; the shell never negates it. Always shown.
  - **Held for next month**, `forNextMonth`. Shown only when above 0.

  "Income" and "Spent" are not headline stats. Income alone does not reconcile with To Budget (income 500000, from last month 100000, budgeted 440000 gives To Budget 160000 with nothing overspent or held, not the 60000 that income minus budgeted suggests), and Spent does not enter To Budget and includes debt paydown and savings envelopes, which are not spending (CLS-9). Both stay where they are: Income in the Available funds tooltip, Spent in each envelope's column. The word is "Budgeted", Actual's and the column header's; "Assign" stays a verb ("Assign to underfunded", "All assigned").
- **TB-11.2** **Allocation.** `allocation` is an ordered list the core builds from the same sheet: one segment per expense group with `budgeted` above 0 (hidden groups too, labelled "{name} (hidden)"), then "Held for next month" when above 0, then "To Budget" (the hatched stretch) when above 0. When any expense group is below 0, a legend entry "Reduced by" holds the sum of what those groups took out, and when To Budget is below 0 a last entry "Overbudgeted" holds the amount over. Those two entries have no width, and no hatched stretch is drawn when To Budget is below 0. The core builds the "Overbudgeted" entry before it checks for an empty list, so it shows even when nothing is budgeted or held.

  Each segment has its true `amount` and a `weight`. The weights are taken in bar order and cut at `max(0, availableFunds + overspentLastMonth)`, the money there was to budget: the segment that crosses the limit is cut, later ones get 0, and `Reduced by` and `Overbudgeted` are 0. So the bar is never wider than that money, with or without a negative group or an overbudgeted month. The shell draws by `weight`, adds no clipping, and shows no percentage. The legend keeps the true amounts. The list is empty only when To Budget is 0 and there is nothing budgeted, held or left.
- **TB-11.3** **Where it shows.** Not in a tracking budget (no To Budget, no carry-in, no hold). The card in Dense keeps the stats and drops the bar and legend.
- **TB-11.4** **Wording.** Legend entries are "{label} {amount}": "Bills $2,500.00", "Old (hidden) $100.00", "Held for next month $400.00", To Budget $1,000.00", "Reduced by $50.00", "Overbudgeted $500.00". No percentages and no caption. VoiceOver reads the bar and legend as one element, "Budget allocation", whose value is the entries in bar order joined by ", ".

**Worked examples (tests).** Amounts in cents.

- **A.** Income 500000, from last month 100000, overspent last month -20000. Groups Bills 250000, Everyday 150000, Fun 30000, Old (hidden) 10000. Held 40000. Available funds 600000, Budgeted 440000, To Budget 600000 - 20000 - 440000 - 40000 = 100000. The segments are 250000, 150000, 30000, 10000, 40000 and 100000, which sum to 580000, the money there was to budget (600000 - 20000).
- **B.** Income 300000, Bills 250000, Fun 100000. To Budget -50000. Two group segments with weights 250000 and 50000, which sum to 300000, no hatched stretch, and the legend ends "Overbudgeted $500.00". The legend still reads "Fun $1,000.00".
- **F.** Income 100000, overspent last month -150000, nothing budgeted. To Budget -50000. The only entry is "Overbudgeted $500.00", with weight 0.
- **G.** Bills 20000 and Refund -5000, 16000 to budget, To Budget 1000. Bills weight 16000, "To Budget" weight 0, and the legend ends "Reduced by $50.00".
- **C.** Income 300000, budgeted 300000. To Budget 0: no hatched stretch.
- **D.** Income 0, from last month 80000, nothing budgeted. Available funds 80000; the bar is one hatched stretch of 80000.
- **E.** Everything 0: no bar.

**Open for Ryan (defaults stand).** Many groups: every group is drawn and the legend wraps; the alternative is for the core to fold the smallest into "Other groups". A group with a negative total draws nothing and adds the "Reduced by" line (Fred's ruling).


## TB-12 Assign withholding (gross paychecks)

Status: Built (contract v57). Decided by Ryan: option A of the PR #186 review. To Budget stays Actual's number (R-BUD-1) and is never edited, offset or shown net of anything. The gross-split paycheck flow (CLS-10, FIN-4) gets one offer that assigns budget to the envelopes the paycheck itself spent from.

**Why.** A paycheck recorded gross (CLS-10) adds the gross wages to To Budget and charges the withholding children to envelopes that usually have 0 budgeted. In example C-16 To Budget rises by 400000 while only 234400 reached the bank, so it reads 165600 too high until the withholding envelopes are covered. Actual does not charge current-month spending to To Budget (TB-11 identity); the shortfall surfaces next month as overspent last month. Assigning the withholding first makes To Budget read the cash that arrived.

**D57 stays.** D57 says withholding categories are normal envelopes and Veritas never budgets them on its own. TB-12 keeps that: nothing is budgeted until the user presses Assign, every time. It is the "one click covers it" of D57, not the "auto-cover from the paycheck" option D57 turned down. Saving a paycheck never writes a budget cell.

**Definitions.**

- **Gross-split paycheck.** A split transaction in an on-budget account of a budget that has To Budget (TB-11.3: not a tracking budget), whose parent is a positive deposit, with at least one positive child in an `income`-kind category and at least one negative child in an `expense`-kind or `savings`-kind category (CLS-10 rows 12, 13 and 7).
- **Withholding envelope.** The category of any negative child of that same paycheck, except an `income`-kind category. Kinds `expense`, `savings` and `debt_principal` all qualify (a 401k loan repayment taken from pay spends from its envelope exactly as a tax does). The set comes from the paycheck's rows, never from category names or tax buckets, because the premium row has no bucket and the user can name categories anything. The trigger still needs one `expense` or `savings` negative child (above).
- **Withholding amount** of an envelope: the sum of the paycheck's negative children in that category, as a positive number.
- **Plan total** and **envelope count**: the sum of the plan's amounts, and the number of plan rows with an amount above 0.

### Rules

- **TB-12.1** **Trigger.** The offer follows the **add** of a gross-split paycheck, in the To Budget month `M` of the transaction's date (not the current month). An edit never re-offers (TB-12.11). It is not made on import, sync, migration or reconciliation, nor for a split a schedule posts (automatic, like sync): only for an add the user makes in the register. The core decides whether an offer exists: after the shell saves a new split from the register it asks the read (TB-12.10), and the read returns nothing when the transaction does not qualify, when `M` is not a created month, or when the **plan total is 0** (every withholding envelope has `available >= 0`, or To Budget in `M` is 0 or below). The offer is never shown with a total of $0.00. The shell compares no drafts. The transaction is saved first and is its own undo step (R-REL-5). Saving never assigns budget by itself (D57). The register enters a gross paycheck as a deposit split: one positive line in an income category and a negative line for each withholding envelope, typed with a minus, the deposit being what is left.
- **TB-12.2** **The plan.** Withholding envelopes in the Budget screen's order (TB-2.3, with one exception: a hidden envelope is included, because the user's own paycheck row spent from it and left it overspent, and leaving it out would leave To Budget too high with no visible cause). For each, in order, the amount written is `min(-available, withholding amount, To Budget left)`, and 0 when `available >= 0`. This is TB-3.2's pass 1, Actual's `coverOverspending` from To Budget (`actions.ts:518-577`), including the movement note appended to the month's notes ("Reassigned {amount} from To Budget → {category} on {Month dd}", `addMovementNotes`, `actions.ts:727-777`). The one difference from TB-3.2 is the `withholding amount` ceiling, so that overspending in the same envelope from before the paycheck is not covered by this offer. Each write is applied to the working copy before the next is planned (TB-10.3). No other pass runs: no goal is topped up and no other envelope is touched. **Assign never unhides** a category or a group; a hidden envelope stays hidden.
- **TB-12.3** **Existing budgeted amounts.** Nothing already budgeted is lowered or replaced. `available` already includes the envelope's budgeted amount and carry, so an envelope budgeted 50000 and charged 62000 is short 12000 and gets 12000. An envelope whose `available` after the save is 0 or more gets 0 and is not listed, however much was budgeted. The ceiling is applied to each offer on its own and keeps no state, which is why an edit never re-offers (TB-12.11).
- **TB-12.4** **The cap and overspending.** TB-2.2 applies: the sum written is at most To Budget at the start, and To Budget never goes below 0 through this action. When To Budget runs out, the envelope in progress gets what is left and the rest get 0, so those stay overspent. The plan's list shows each short envelope as "short $X" (`shortBy`). Unfilled overspending follows Actual's rule into next month as overspent last month (TB-11.1), **unless the envelope carries its overspending** (Actual's carry-over setting), in which case it keeps its negative balance into next month and does not reduce next month's To Budget. Overspending that was in an envelope before the paycheck stays as it was (TB-12.2).
- **TB-12.5** **The offer.** A confirmation after the save, in plain words: "Assign $1,656.00 of withholding to 6 envelopes?" with the list (each envelope, the amount, "(hidden)" when hidden, "short $X" when capped) and the buttons **Assign** and **Not Now**. The sheet's one-line explainer reads: "Taxes and deductions came out of this paycheck, and their envelopes may be short. Assign covers each shortfall from To Budget, up to what To Budget has." (Each envelope gets min(shortfall, withholding amount, To Budget left), TB-12.2.) The count is the envelope count (rows with an amount above 0). It states the To Budget it would leave: "To Budget will be $2,344.00". The read writes nothing (TB-10.1's rule). It is a sheet, not a banner (WH-Q4, decided below). The shell opens it only after the user adds a split in the register, never after an edit, import or schedule post, and "Assign" is the default button. While the CLS-12.20 notice stands (`requiresConfirm`), the sheet carries the notice's wording above the buttons.
- **TB-12.6** **Declining.** **Not Now** (or closing the offer) writes nothing and is not remembered: no flag, no second prompt for the same save. To Budget stays as Actual computes it, the withholding envelopes show overspent, and next month carries them as overspent last month (WH-4). The user can still run Assign to underfunded later (TB-3.2), which covers all overspending, not only the paycheck's.
- **TB-12.7** **One command, one undo step.** Assign is one command: one SQLite transaction (R-REL-1) and one undo step named **Assign Withholding** (title case, as `UndoName` names every step since v28; the Edit menu shows "Undo Assign Withholding"), re-planned from the sheet inside the transaction (TB-2.4), taking no plan from the read. The result line reads "Assigned $1,656.00 to 6 envelopes" with Undo. Undo restores the budgeted cells and the month's notes exactly (TB-10.4) and does not touch the paycheck. Undo is a stack, so the assignment is undone before the paycheck's save. **A plan total of 0 at command time writes nothing and records no undo step**; it is a refusal (TB-12.10).
- **TB-12.8** **No paycheck plan.** TB-12 reads only the saved paycheck's own rows. It never reads, writes or pre-fills from the onboarding paycheck answer. That answer (a net take-home "typical deposit") now becomes an expected income bill (bills.md BL-5), and the `paycheck.typical_deposit` setting that PR #186 added as contract v46 was deleted (BL-5 rule 12, Ryan, 2026-12-21). The bill does not touch To Budget until it is marked Paid (BL-5 rule 8), and TB-12 reads no paycheck plan and no bill. The forecast today takes income from income schedules (FC-2) or category history (FC-1); this spec does not change that. If a later change lets the forecast or a schedule match read the bill's amount for the offer, it is comparable to the **deposit** (the split parent amount, net), never to the gross income child. That change owns the matching rules. A user who records paychecks gross is unaffected here.
- **TB-12.9** **What this is not.** It does not change classification: withholding is still an `expense`, retirement and HSA are still `savings_contribution` (CLS-10), and Net Profit is unchanged. It writes budget cells only: no transaction, no transfer, no category change (TB-2.1). It does not appear in the To Budget popover; the offer belongs to the save of the paycheck. In a budget that shows the CLS-12.20 notice, the TB-2.7 rule applies: the offer is already a confirmation, so `requiresConfirm` only adds the notice's wording ("these could be off by a factor of 100") to that same screen, and the shell builds no second confirm step.
- **TB-12.10** **Contract.**
  - **Read:** `withholdingOffer(transactionId:today:)` returns `WithholdingOffer?`, `nil` when there is nothing to offer (TB-12.1). It takes `today` as `toBudgetActions` and `holdPreview` do (v15). When `M` is outside the months the budget has created (v36's range), it returns `nil`, since the command could not write there either. A non-nil value carries the month `M`, the plan rows, the plan total, the envelope count, the To Budget after, and `requiresConfirm`. Each row carries `categoryId`, `name`, `hidden`, `amount` and `shortBy`, so the shell looks nothing up. `shortBy` is what this offer wanted to cover and could not: `max(0, min(-available before the offer, withholding amount) - amount)`. It is 0 for an envelope that is fully covered, already covered, or only overspent from before the paycheck beyond the ceiling (WH-6). The read returns the rows with `amount > 0` or `shortBy > 0`. The read writes nothing, and the shell asks it after every add of a split from the register.
  - **Command:** `assignWithholding(transactionId:)`, one command and one undo step (TB-12.7). It takes no plan from the read and re-plans inside its transaction. It is refused, with no undo step, using the existing `CoreError` cases and adding none: `NotFound` when the transaction is gone (the user undid the save or deleted it), and `Invalid` with the reason "not a gross-split paycheck" (it no longer qualifies) or "There's nothing to assign right now." (the re-plan totals 0). The shell sends the command once per offer: a second call re-plans from the sheet and could cover overspending from before the paycheck.
  - The shell computes nothing and compares no drafts.
- **TB-12.11** **Edits never re-offer.** An edit, including a changed child amount, category or date, does not produce an offer. Reason: the ceiling keeps no state. If an edit re-offered, a changed Federal child (-50000 to -50100) would plan `min(8100, 50100, left)` in WH-6 and cover the -8000 from before the paycheck, which TB-12.2 says the offer does not do. Covering only the increase would need a stored record of what was last assigned, and the core would have to compare versions. A user who edits a paycheck can run Assign to underfunded (TB-3.2). Lowering a withholding child never takes budget back (TB-2.1). Moving the date to another month leaves the old month's assignments alone.

### Worked examples (tests)

Amounts in cents. Envelope order: Federal, State, Social Security and Medicare (FICA), Retirement, HSA, Health. Month `M` has nothing budgeted before the paycheck unless stated. Assumption for WH-4 and WH-5: no envelope carries its overspending. Each example's checks close to the cent.

- **WH-1** **C-16 (CLS-10).** To Budget 0 before. Deposit 234400, gross +400000, children -50000 Federal, -20000 State, -30600 FICA, -40000 Retirement, -10000 HSA, -15000 Health (sum 165600). Saved, To Budget is 400000 and the six envelopes show -50000, -20000, -30600, -40000, -10000, -15000. Plan: 50000, 20000, 30600, 40000, 10000, 15000, total 165600, envelope count 6. After Assign: To Budget 400000 - 165600 = **234400**, every withholding envelope's available 0, six movement notes. Check: To Budget equals the net deposit, the cash the paycheck added. Offer text "Assign $1,656.00 of withholding to 6 envelopes?", "To Budget will be $2,344.00". One Undo restores To Budget to 400000 and the six cells to 0.
- **WH-2** **Withholding varies.** `M` is a later month. 70000 came in from last month and was all budgeted (Federal 50000, State 20000), so To Budget is 0. This paycheck: gross +400000, Federal -62000 (a bonus), State -24800, FICA -30600, Retirement -40000, HSA -10000, Health -15000, children 182400, deposit 400000 - 182400 = 217600. Saved, To Budget 400000. Available: Federal 50000 - 62000 = -12000, State 20000 - 24800 = -4800, FICA -30600, Retirement -40000, HSA -10000, Health -15000. Plan: 12000, 4800, 30600, 40000, 10000, 15000, total 112400. After: Federal budgeted 62000, State 24800, To Budget 400000 - 112400 = **287600**. Check: the 70000 carried plus the 217600 deposit is 287600.
- **WH-3** **Envelope already covered.** WH-1, but 15000 came in from last month and was budgeted to Health, so To Budget is 0 before the paycheck. Health's available after its child is 15000 - 15000 = 0, so it gets 0 and is not listed. Plan: 50000 + 20000 + 30600 + 40000 + 10000 = 150600, envelope count 5. To Budget after the save is 400000, after Assign 400000 - 150600 = **249400**. Check: the 234400 deposit plus the 15000 carried is 249400.
- **WH-4** **The user declines (Not Now).** WH-1's paycheck, nothing written, To Budget 400000, six envelopes overspent. The user then budgets all 400000 to other envelopes, To Budget 0. Next month, nothing earned, carry 0: To Budget = 0 + 0 + overspent last month (-165600) - 0 = **-165600**, shown "Overbudgeted $1,656.00". Check: 234400 is in the bank, 400000 was assigned, and the 165600 difference is the overbudgeting. Had the user accepted the offer, the same steps leave 234400 to budget and nothing overbudgeted next month.
- **WH-5** **The cap bites.** WH-1's paycheck, but To Budget before is -300000 (overbudgeted), so after the save it is 100000. Plan in order: Federal min(50000, 100000) = 50000 (50000 left), State 20000 (30000 left), FICA min(30600, 30000) = 30000 (0 left), then Retirement, HSA and Health 0. Total 100000, envelope count 3, offer text "Assign $1,000.00 of withholding to 3 envelopes?", To Budget after 0, never below 0. FICA stays -600, Retirement -40000, HSA -10000, Health -15000, listed as "short $6.00", "short $400.00", "short $100.00", "short $150.00" (`shortBy` 600 = `min(30600, 30600) - 30000`, then 40000, 10000, 15000, total 65600 = 165600 - 100000; Federal and State have `shortBy` 0 and are listed by their amounts). Those shortfalls are next month's overspent last month.
- **WH-6** **Earlier overspending is left alone.** Federal was already at available -8000 (a separate purchase) before WH-1's paycheck. After the child it is -58000. The amount is `min(58000, withholding amount 50000, To Budget left)` = 50000, leaving Federal at -8000 for Assign to underfunded to cover, not this offer. Federal's `shortBy` is `max(0, min(58000, 50000) - 50000)` = 0, so its row shows no "short" line. To Budget after: 400000 - 165600 = 234400.
- **WH-6b** **An edit does not re-offer.** After WH-6 is assigned, the user edits the Federal child to -50100. No offer is made (TB-12.11). The deposit becomes 234300 so the split still sums, and Federal's available is -8100 (budgeted 50000, spent 58100). The user can run Assign to underfunded, which covers 8100. Had an edit re-offered, the plan would have been `min(8100, 50100)` = 8100, covering the earlier -8000, which is why the rule is no re-offer.
- **WH-7** **A hidden withholding envelope.** WH-1 with Health hidden. It is still in the plan (TB-12.2), 15000, and the list labels it "Health (hidden)". Health stays hidden after Assign, and no history is dropped (CLS-3.2).
- **WH-8** **No offer (the read returns nil).** An imported paycheck; a deposit with no negative child; a gross wage with no income-kind child; a paycheck in a tracking budget; a paycheck whose withholding envelopes all have `available >= 0`; a paycheck in a month the budget has not created; and a paycheck saved while To Budget in `M` is still 0 or below (for example To Budget -400000 before, so 0 after the save, plan total 0). In that last case the command, called directly, is refused with "There's nothing to assign right now.", writes nothing and records no undo step.
- **WH-9** **A debt-principal child.** WH-1 with an extra child -5000 in a `debt_principal` category "401k Loan" (deposit 229400, children 170600). That envelope is in the plan (5000) and the total is 170600, To Budget after 400000 - 170600 = **229400**.
- **WH-10** **A yen budget without the marker (CLS-12.20).** A yen budget with no `amount_scale` marker and one non-zero budget amount shows the notice. A gross paycheck is added: the offer opens with the plan, the notice's wording and the total on the same confirmation (`requiresConfirm` true), and nothing is written until the user presses Assign. After the marker is stamped, the same offer carries no notice wording.

### Decisions and open questions

**Decision (Ryan, option A of the PR #186 review).** To Budget is Actual's number and is not netted. The gross-paycheck flow offers Assign withholding (TB-12.1 to TB-12.7) and D57 stands (above). TB-12 reads no paycheck plan (TB-12.8).

**Fred's rulings (independent review).** Ceiling at the paycheck's own withholding amount (TB-12.2). Hidden envelopes included and labelled, and Assign never unhides (TB-12.2). The edit re-offer ruling is superseded by TB-12.11 (it fails WH-6b); Ryan decided WH-Q3 in favour of TB-12.11 (below).

**Decided by Ryan (2026-12-07).** WH-Q3: an edit never re-offers (TB-12.11). Re-offering only the increase was declined, because it needs a stored last-assigned version.

**Decided by Ryan (2026-12-13).** WH-Q4: a confirmation sheet.

**Open questions.** The defaults above stand until answered.

- **WH-Q1** **Hidden withholding envelopes.** Default: included, labelled "(hidden)" (TB-12.2). The alternative follows TB-2.3 and leaves them out.
- **WH-Q2** **Ceiling.** Default: capped at the paycheck's own withholding amount. The alternative is TB-3.2 unchanged.

## TB-13 Close an envelope (Fred, 2026-12-26, D93)

Closing an envelope shares out what it holds, then archives it. Archiving on its own only hides, so it can put money where nobody sees it. A goal closes by the same rules (debt.md DEBT-8.3).

### Definitions

- **`M`.** The current budget month, whatever month is on screen.
- **`L`, the leftover.** The envelope's `available` in `M` from Actual's envelope math. It already holds what was carried in, budgeted and spent.
- **Row.** One line of the split: a place and an amount above 0. A place is a live, visible, non-income envelope other than this one, or To Budget. Each place appears once. Envelopes of kind `debt_principal` and `savings` are allowed.
- **Later months.** The months after `M` that the budget has created.

### Rules

- **TB-13.1** **What must add up.** The rows sum to `|L|` exactly. The command also takes the `L` the person saw, sign included. It recomputes `L` and refuses, writing nothing, when it differs from the one seen or when the rows don't sum to `|L|`. So a balance that changed while the sheet was open can never be shared out wrongly, a leftover that became a shortfall of the same size included.
- **TB-13.2** **`L` above 0: rows are destinations.** Each row is one Actual `transferCategory` move out of the envelope (`actions.ts:700-734`): the envelope's budgeted amount falls by the row, and the destination's rises by it. A To Budget row only lowers the envelope's budgeted amount, and To Budget rises by the same amount through Actual's math.
- **TB-13.3** **`L` below 0: rows are sources.** Each row moves budget into the envelope: a source envelope's budgeted amount falls, this one's rises. A To Budget row only raises this one, and To Budget falls. One closing never mixes directions.
- **TB-13.4** **`L` is 0: no rows.** Nothing is moved in `M`, no place has to be chosen, and Close is enabled at once. Later months can still hold budget, and TB-13.8 covers it.
- **TB-13.5** **The end state.** After the command the envelope's `available` in `M` is exactly 0. Its budgeted amount in `M` may be negative, which Actual allows (GOAL-2).
- **TB-13.6** **Warn, don't block.** The preview gives each place's figure before and after. It says when a source ends below 0 or falls further below, and when To Budget ends below 0. A destination that is still overspent after its row says so too. The person decides (GOAL-3, GOAL-8). Nothing is clamped, because a clamp would leave the envelope short of 0.
- **TB-13.7** **Filling the rows.** When `L` isn't 0, the sheet opens with one row holding all of `|L|` and To Budget chosen, so Close is enabled at once. The person can change the place or split from there. It opens the same way when `L` is below 0, with To Budget as the source, and TB-13.6's warning shows from the start when that leaves To Budget below 0. A row the person adds has no place until they choose one. "Split evenly" gives each of `n` rows `floor(|L| / n)`, and the first `|L| mod n` rows get one cent more. The core does that division. The sheet always shows how much is still unassigned, and Close is disabled until it is 0 and every row has a place.
- **TB-13.8** **Later months.** Budget already set in later months stays in the closed envelope unless the person moves it. The sheet states the total and the number of months with an amount other than 0 (GOAL-10's line). One option, off by default, moves it all to **one** place:
  - with one row, the default place is that row's;
  - with no rows (`L` is 0), the default is To Budget;
  - with several rows, the default is To Budget, because splitting months in proportion would invent amounts nobody chose;
  - the person can pick any place TB-13's rows allow.

  Each later month with an amount `b` gets one move of `b`, in the same command. A negative `b` moves the other way.
- **TB-13.9** **What carries after closing.** The closed envelope starts the month after `M` with 0. Money that used to carry into later months no longer does, so spending already dated in a later month can leave the envelope overspent there. The preview names the first later month where the envelope would end below 0, and the amount.
- **TB-13.10** **Overspending that carries, on or off.** The switch is read through `L` and never changed.
  - **On:** a negative balance from earlier months is already inside `L`, so the rows cover it.
  - **Off:** earlier overspending already came out of To Budget (`last-month-overspent`, `envelope.ts`), so it isn't in `L` and isn't covered twice.
  - The stored switch stays as it is. At a balance of 0 it does nothing.
- **TB-13.11** **History.** No transaction is written, edited, moved or deleted, and months before `M` keep every figure. Reports keep the envelope under its own name, marked archived (ST-10.3). Each move adds Actual's movement note to its month (`addMovementNotes`), in row order, each one appended to the last (TB-10.3).
- **TB-13.12** **What is written.** The budgeted cells and month notes above, the category's `hidden` flag, and `archived_on` = today. One command, one SQLite transaction and one undo step, "Close Envelope". Undo restores all of it. Restoring the envelope later unhides it and does not bring the money back, and the sheet says so.
- **TB-13.13** **Archive uses this too.** Archiving an envelope whose `L` is 0 and whose budgeted amount is 0 in every later month needs no sheet. Otherwise Archive opens this sheet: with an `L` other than 0, or with an `L` of 0 and any later month whose budgeted amount isn't 0, even when those amounts add up to 0. Veritas never hides an envelope with money in it, or with overspending, without saying so.
- **TB-13.14** **What still points at it.** The preview counts the active schedules and the rules that file into the envelope. They are not changed. New transactions they file would land in a hidden envelope.
- **TB-13.15** **An archived envelope that holds money again.** An archived envelope that isn't a goal and whose `available` in the current month is not 0 is listed with that amount, and can be closed again without restoring it. This finds late transactions, and envelopes archived before this rule. A closed goal keeps GOAL-6.
- **TB-13.16** **Where it doesn't apply.** An income category has no balance, so it is only archived. A tracking budget has no To Budget and no envelope balances to share, so there too it is only archived. An open goal uses Close Goal, which follows these rules and also sets the goal's status.

### Worked examples (cents, `M` = 2026-12)

- **CE-1 Three places.** Hobbies: 9000 carried in, 5000 budgeted, -2000 spent, so `L` = **12000**. The sheet opens with one row, To Budget 12000. The person splits it into Groceries 7000, Gifts 3000, To Budget 2000. Hobbies budgeted 5000 - 12000 = **-7000**, available 9000 - 7000 - 2000 = **0**. Groceries and Gifts budgeted rise by 7000 and 3000. To Budget rises by exactly **2000**. Three movement notes. No transaction changes.
- **CE-2 A shortfall from two places.** Hobbies budgeted 2000, `L` = **-6500**. The sheet opens with one row, To Budget 6500, and To Budget holds 1000, so it already warns of 5500 overbudgeted. The person splits it into Dining 4000, To Budget 2500. Hobbies budgeted **8500**, available **0**. Dining available 9000 to **5000**. To Budget 1000 to **-1500**: the preview warns that it ends 1500 overbudgeted, and the command still runs.
- **CE-3 Split evenly.** `L` = 10000 over 3 rows: **3334, 3333, 3333**.
- **CE-4 Doesn't add up.** `L` = 12000, rows 7000 and 3000: refused, nothing written. The same when a -500 purchase arrives while the sheet is open and the rows still sum to 12000 against `L` = 11500. Also refused: a -24000 purchase arrives instead, so `L` = -12000. The rows still sum to `|L|`, but the person saw +12000.
- **CE-5 Overspending that carries.** November ended at -3000. December: budgeted 1000, spent -500.
  - Switch on: `L` = -3000 + 1000 - 500 = **-2500**. Rows of 2500 bring it to 0.
  - Switch off: December started at 0 and December's To Budget already fell by 3000. `L` = 1000 - 500 = **500**, shared out as a leftover. The 3000 is not touched.
- **CE-6 Later months.** CE-1, with 5000 budgeted in January and in February. The sheet says 10000 in 2 later months.
  - Option off: both cells stay. Before closing, January's available was 12000 + 5000 = 17000. After, it is **5000**, and February's is **10000**.
  - Option on: there are three rows, so the default place is To Budget. Both cells become 0, and January's and February's available are 0. January's To Budget rises by 2000 (carried from December) + 5000 = **7000**. February's rises by 7000 + 5000 = **12000**.
- **CE-7 Spending already dated later.** `L` = 12000 all moved out, no later budget, and a purchase of -4000 dated 2027-01-10. January's available goes from 8000 to **-4000**. The preview names January 2027 and 4000.
- **CE-8 A goal, two places.** "New laptop" is debt.md R-1 with `L` = 2000. Rows: General Savings 1500, To Budget 500. Goal budgeted -2000, available 0, status `closed`. General Savings +1500, To Budget +500.
- **CE-9 Nothing left.** `L` = 0 and no later budget: archived with no sheet, no budget cell and no note written.
- **CE-10 A late transaction.** After CE-1, a purchase of -1000 dated 2026-12-29 is filed in Hobbies. Its available is **-1000**, and it is listed as an archived envelope that is overspent (TB-13.15).
- **CE-11 Nothing left now, budget later.** `L` = 0, with 5000 budgeted in January and 5000 in February. Archive opens the sheet with no rows. It says 10000 in 2 later months, and Close is enabled.
  - Option off: archived, no cell and no note written. January's available is **5000** and February's **10000**, in the archived envelope.
  - Option on, default place To Budget: both cells become 0. January's To Budget rises by **5000** and February's by 5000 + 5000 = **10000**. December's doesn't change. One movement note in each later month.
- **CE-12 Closed as it opens.** Nothing is changed on the sheet.
  - CE-1's envelope: Hobbies budgeted 5000 to **-7000**, available **0**. To Budget rises by **12000**. One movement note.
  - CE-2's envelope: Hobbies budgeted 2000 to **8500**, available **0**. To Budget 1000 to **-5500**. The preview warns that it ends 5500 overbudgeted, and the command still runs.

### Contract

- **Read:** a preview that takes the category, the rows, and the later-months choice, and returns `L`, the unassigned amount, before and after for each place, the later-month total and count, the first later month below 0, the counts of TB-13.14 and the warnings. It writes nothing.
- **Command:** close envelope, with the category, the `L` the person saw, the rows and the later-months choice. Close Goal takes the same `L` and rows.
- A goal's `released` stores `L`. `released_to` stores the envelope when there is exactly one row and it is an envelope. Otherwise it is null, and the month's movement notes hold the detail.

## TB-14 Cover overspending from several places (Fred, 2026-12-26)

The cover popover takes one source. "Split…" (layouts.md §15) covers the same shortfall from several. It is TB-13.3's gather without the closing: nothing is archived.

### Definitions

- **`N`.** The month whose overspent figure was opened: the month on screen, or that column's month when several show. It may be before or after the current month.
- **`S`, the shortfall.** `-available` of the covered envelope in `N`, from Actual's envelope math. There is something to cover only when `S` is above 0.
- **Row.** A source and an amount above 0. A source is a place TB-13 allows: To Budget, or a live, visible, non-income envelope other than the covered one. Each source appears once.

### Rules

- **TB-14.1** **Full cover only.** The rows sum to `S` exactly, so the envelope's `available` in `N` ends at exactly 0. The preview and the command recompute `S` from the sheet as it stands.
- **TB-14.2** **What each row writes.** In `N` only, the source's budgeted amount falls by the row and the covered envelope's rises by it. A To Budget row only raises the covered envelope, and `N`'s To Budget falls through Actual's math. A source's budgeted amount may become negative.
- **TB-14.3** **No clamping.** The popover's one-source cover stays Actual's `coverOverspending` (`actions.ts:575-633`): it takes at most what the source has, nothing from a source at 0 or below, and can leave the envelope overspent. A split row is a move the person typed, like Actual's `transferCategory` (`actions.ts:700-734`), and is written in full.
- **TB-14.4** **Warn, don't block.** As TB-13.6: each source's figure and To Budget before and after, with a warning when a source ends below 0 or falls further below, and when To Budget ends below 0. Sources with nothing left are offered, with their warning.
- **TB-14.5** **Filling the rows.** As TB-13.7: the dialog opens with one row holding all of `S`, from the source chosen in the popover (To Budget when none was), and the confirm button enabled. "Split evenly" gives the first rows the odd cents.
- **TB-14.6** **Later months.** No budgeted cell, note or switch outside `N` is written, and the dialog has no later-months option. Computed figures after `N` still change, so the preview names the first month after `N`, up to and including the current month, where To Budget or a source would newly end below 0.
  - **Compared.** For each month `k` with `N` < `k` <= the current month, the figure in the sheet as it stands and in the sheet recomputed with the rows: To Budget's `to-budget`, and each source's `available`. A place is newly below 0 in `k` when it is 0 or more before and below 0 after. A place already below 0 in `k` is not named for `k`, even if it falls further. It can still be named for a later month where it is newly below.
  - **Watched.** To Budget, always, even when no row uses it, and every envelope that is a row's source. No other envelope is watched. The covered envelope can't be newly below 0, because a cover never lowers it.
  - **One is named.** The earliest such month. When several places are newly below 0 in that month, To Budget comes first, then the sources in row order.
  - **The amount** is where that place would end in that month, after the cover: the whole figure below 0, not how much the cover changed it. For To Budget it is the amount overbudgeted.
  - **No month to name.** When `N` is the current month or later, or no watched place is newly below 0, the preview says nothing about later months.
  - **Carryover and overspending.** Neither has a case of its own: both sheets are computed by Actual's envelope math and the results compared. A month with a switch off carries a positive `available` and drops a negative one (`envelope.ts:48-71`). The dropped amount comes out of the next month's To Budget, and overspending with the switch on doesn't (`envelope.ts:129-148`). To Budget itself carries forward whatever its sign, with any amount held (`envelope.ts:105-113`). So:
    - A To Budget row lowers later To Budget when the covered envelope's overspending carried. When it didn't carry, the cover replaces the amount To Budget was going to lose, and later months don't move.
    - An envelope row lowers that source in later months, and To Budget too when the source's new overspending isn't carried and the covered envelope's was.
  - **Warn, don't block.** As TB-13.6 and TB-13.9: it never disables the confirm button, and the command neither checks nor refuses it. It follows the rows as they change, including rows that don't yet add up.
- **TB-14.7** **Overspending that carries.** The switch is read through `S` and never changed (TB-13.10). With it on, `S` includes what was carried in, and covering it in `N` leaves earlier months as they were.
- **TB-14.8** **Which envelopes.**
  - **Covered:** any live expense envelope of an envelope budget that is overspent in `N`, including kinds `debt_principal` and `savings`, goal envelopes, and a hidden envelope the screen is showing. Covering it doesn't unhide it.
  - **Never a source:** a hidden or archived envelope (a closed goal's is one), one in a hidden group, or an income category.
  - **Goals:** an open goal's envelope may be either. Its target, dates and status don't change.
  - **Not offered:** income categories have no shortfall, and a tracking budget has no To Budget to cover from. The command refuses both.
- **TB-14.9** **Refusals.** Nothing is written when:
  - `S` is 0 or below: the envelope is no longer overspent. This is checked first, because a balance of +6500 has the same size as a shortfall of 6500.
  - the rows don't sum to `S`: the shortfall grew or shrank while the dialog was open. The dialog reloads its figures and says so.
  - a source is no longer allowed (hidden, archived or deleted since), repeats, or has an amount of 0 or below, or there are no rows.

  A source whose own balance changed is not a refusal. The preview's warnings follow it.
- **TB-14.10** **History and undo.** No transaction is written or changed. Each row adds Actual's movement note, source → covered envelope, to `N`'s month note, in row order (`addMovementNotes`, `actions.ts:784-835`). One command, one SQLite transaction and one undo step, "Cover Overspending", the popover's own name.

### Worked examples (cents, month on screen 2026-11, current month 2026-12)

- **CV-1 Three sources, a past month.** Dining: budgeted 10000, spent -16500, so `S` = **6500**. Gifts budgeted and available 2500. Household budgeted and available 9000. To Budget 1000. The dialog opens with To Budget 6500 and warns of 5500 overbudgeted. The person splits it: Gifts 2500, Household 3000, To Budget 1000.
  - Dining budgeted **16500**, available **0**. Gifts budgeted **0**, available 0. Household budgeted **6000**, available 6000. To Budget **0**. Three movement notes in November.
  - December, overspending not carried, nothing held: its To Budget rises by **5500** (6500 no longer counted as overspent last month, less the 1000 no longer carried), and Gifts and Household carry 2500 and 3000 less. No December cell is written.
- **CV-2 Not clamped.** Same start, one row Gifts 6500. Gifts budgeted **-4000**, available **-4000**, with a warning. Dining available **0**. The popover's Cover from Gifts would instead move 2500 and leave Dining at **-4000**.
- **CV-3 Split evenly.** `S` = 6500 over 3 rows: **2167, 2167, 2166**.
- **CV-4 The shortfall changed.** CV-1's rows, sum 6500. A -700 purchase dated in November arrives (`S` = 7200), or a 500 refund does (`S` = 6000): refused both times.
- **CV-5 No longer overspent.** CV-1's rows. A 13000 refund arrives and Dining's available is **+6500**: refused, although the rows sum to 6500. The same at an available of 0.
- **CV-6 Carried in.** Switch on: October ended at -3000, November budgeted 1000, spent -500, so `S` = **2500**. One row, To Budget 2500: budgeted **3500**, available **0**. October is unchanged and the switch stays on.

### Worked examples for later months (cents, current month 2026-12, `N` = 2026-10 unless stated)

Each case starts from this, with nothing held and no other transaction, budgeted amount or hold. Income 30000 in October. Dining: budgeted 10000 in October, spent -16500 in October, so `S` = **6500**. "Dining on" means its switch is on in October, November and December, and "off" means off in all three. The same words apply to a source. Before and after figures are listed October, November, December.

- **CV-7 To Budget, newly below 0 later.** Dining on. Household budgeted 9000 in November and 8000 in December. One row, To Budget 6500.
  - To Budget before: 20000, 11000, 3000. After: 13500, 4500, **-3500**.
  - Named: To Budget, December 2026, **3500**. Nothing ends below 0 in October, so this is the only warning.
- **CV-8 Nothing carried, so nothing moves.** CV-7 with Dining off.
  - To Budget before: 20000, 4500, -3500. After: 13500, 4500, -3500.
  - Named: nothing. December is below 0 with or without the cover.
- **CV-9 Already below 0 is skipped.** Dining on. Household budgeted 21000 in November. Income 5000 in December. One row, To Budget 6500.
  - To Budget before: 20000, -1000, 4000. After: 13500, -7500, **-2500**.
  - Named: To Budget, December 2026, **2500**. November is not named, although it falls further.
  - Without the December income, To Budget is -1000 before and -7500 after in both November and December, and nothing is named.
- **CV-10 A source that spent the money later.** Dining off. Gifts off, budgeted 8000 in October, spent -5000 in November. One row, Gifts 6500.
  - Gifts before: 8000, 3000, 3000. After: 1500, **-3500**, 0.
  - To Budget before: 12000, 5500, 5500. After: 12000, 12000, 8500.
  - Named: Gifts, November 2026, **3500**.
- **CV-11 The source's switch.** Dining on. Gifts budgeted 8000 and spent -5000, both in October. Household budgeted 10000 in November. One row, Gifts 6500. Gifts ends October at -3500 both ways, which TB-14.4 warns about.
  - Gifts off: Gifts before 3000, 3000, 3000, after -3500, 0, 0. To Budget before 12000, 2000, 2000, after 12000, **-1500**, -1500. Named: To Budget, November 2026, **1500**, although no row uses To Budget.
  - Gifts on: Gifts before 3000, 3000, 3000, after -3500, **-3500**, -3500. To Budget is 12000, 2000, 2000 both ways. Named: Gifts, November 2026, **3500**.
- **CV-12 The current month.** `N` = 2026-12. Dining on, budgeted 10000 and spent -16500 in December instead of October. Household budgeted 19000 in December, so December's To Budget is 1000. Household also budgeted 5000 in January 2027. One row, To Budget 6500.
  - December's To Budget ends at **-5500**, which TB-14.4 warns about.
  - Named: nothing, although January 2027 falls from -4000 to -10500. No month after `N` is also no later than the current month.
- **CV-13 Two sources, different months.** Income is 40000 instead of 30000. Dining off. Gifts off, budgeted 8000 in October, spent -5000 in November. Household off, budgeted 9000 in October, spent -7000 in December. Rows, in this order: Household 2500, Gifts 4000.
  - Gifts before: 8000, 3000, 3000. After: 4000, **-1000**, 0.
  - Household before: 9000, 9000, 2000. After: 6500, 6500, **-500**.
  - Named: Gifts, November 2026, **1000**. The earlier month wins over the row order, and Household's December is not named.
- **CV-14 The same month.** CV-13 with Household's -7000 dated in November. Both sources are newly below 0 in November: Household at -500 and Gifts at -1000. Named: Household, November 2026, **500**, the first row. With the rows the other way round: Gifts, **1000**.
- **CV-15 To Budget wins a tie.** Dining on. Gifts on, budgeted 8000 in October, spent -5000 in November. Household budgeted 10000 in November. Rows, in this order: Gifts 4000, To Budget 2500.
  - Gifts before: 8000, 3000, 3000. After: 4000, **-1000**, -1000.
  - To Budget before: 12000, 2000, 2000. After: 9500, **-500**, -500.
  - Named: To Budget, November 2026, **500**, although Gifts is the first row.
- **CV-16 The current month is the last one looked at.** Dining on through January 2027. Household budgeted 15000 in January 2027. One row, To Budget 6500. To Budget is 20000 in October to December both before the cover and 13500 after. January's is 5000 before and **-1500** after. Named: nothing, because January is after the current month.

### Decisions and open questions

- **TB14-Q1** **A partial cover.** Default: not offered in Split (TB-14.1), because the dialog's first row always takes the rest. The alternative lets the rows add up to less than `S` and leaves the envelope overspent by the difference; Actual allows a partial cover through an editable amount (`CoverMenu.tsx`).
- **TB14-Q2** **Months after the current one.** Default: not looked at (TB-14.6), so covering the current month, or a past one, can lower a future month without a word. TB-13.9 looks at every later month the budget has created. The alternative does the same here.
- **TB14-Q3** **The popover's one-source cover.** It has no preview and says nothing about later months. Default: left as Actual has it (TB-14.3). The alternative shows TB-14.6's line there too.

### Contract

- **Read:** a preview that takes the category, `N` and the rows, and returns `S`, the unassigned amount, before and after for each source, the warnings, and TB-14.6's later month when there is one (the place, the month and its figure below 0). It writes nothing.
- **Command:** cover from several, with the category, `N` and the rows. It takes `N` from the caller, never from today's date.

## TB-15 Reading budget figures (moved from the retired assistant spec, 2026-12-26)

- **TB-15.1** **Words.** The words "spent" and "spending" are never used for a budget month's `activity`, which includes debt principal and savings (CLS-9). Reassigning budgeted money is a budget change, not a transaction. (Was AI-7.3. The Budget screen's own Spent column is D78.)
- **TB-15.2** **Months before the budget.** `budgetMonth(month:today:)` is clamped to the months Actual has created, so asking for an earlier month returns the first month's sheet. A reader compares each month it wants with `BudgetMonth.firstMonth` and leaves out a month before it. It never uses a clamped sheet for an earlier month, and never sends or averages one as zeros. (Was part of AI-10.1.)
