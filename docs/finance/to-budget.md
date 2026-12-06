# To Budget quick actions (extends R-BUD-4; the Architect assigns the ID)

Status: draft for the independent Fred's D49 review. Owner: Fred. Builds on debt.md (DEBT-8, GOAL-n, DEBT-6 A.6), classification.md (CLS-3, CLS-12) and statements.md. Applies to the Budget screen's To Budget figure and the actions that spend it. Envelope math is Actual's and is not redefined here (R-BUD-1). Amounts are integer cents on the one scale every currency uses (CLS-12.15), summed with checked arithmetic. Nothing here divides except DEBT-8.1's own ceiling. Examples use made-up names and amounts, a 2-place currency written as `$` unless an example says otherwise, and cents in the data lines.

## TB-1 The To Budget card and its popover

- **TB-1.1** The Budget screen shows the month's To Budget figure as a centred hero card. Its label follows Actual's (`ToBudgetAmount.tsx:59`): `To Budget:` when the figure is 0 or more and `Overbudgeted:` when it is negative. The figure is Actual's `to-budget` for the displayed month, unchanged (R-BUD-1).
- **TB-1.2** Clicking the card opens a popover with these rows, each with a subtitle that says what it would do before it is clicked:
  - **Assign to underfunded** (TB-3)
  - **Fund goals' monthly** (TB-4)
  - **Hold for next month…** (TB-5)
  - and Actual's own rows, as the Budget screen already offers them, with Actual's conditions (`ToBudgetMenu.tsx:30-80`): `Move to a category` when To Budget is above 0, `Cover from a category` when it is below 0, and `Reset next month's buffer` or `Disable current auto hold` when something is held.
- **TB-1.3** A row that cannot act is disabled and says why in its subtitle: "To Budget is $0.00" when it is 0, "Overbudgeted by $50.00. Move budget from an envelope to cover it." when it is negative (the card says Overbudgeted:, and the Budget screen's Move budget makes that move), "Nothing is underfunded", "No active goal needs funding". Opening the popover writes nothing.
- **TB-1.4** Assign to underfunded and Hold apply to the **displayed month `M`**, which may be any month Actual has created. Fund goals' monthly applies to the **current month only** (TB-4.1), and is disabled for any other month with the subtitle "Goals are funded for the current month only.", because DEBT-8.1's months left and carry are defined for the current month.

## TB-2 What the three actions share

- **TB-2.1** They only **add** budget to envelopes, or hold To Budget back. None takes budget from an envelope, none touches a transaction, and none moves money between accounts (a budget change is not a transaction, AI-7.3).
- **TB-2.2** **The cap.** Every amount is clamped to the To Budget that is left at that point. Each write reduces To Budget by what it writes, so the next write is clamped against what remains, as `fundPrincipal` does (debt.md DEBT-6 A.6). To Budget therefore never goes below 0 through these actions, and the sum written is at most the To Budget the action started with. A write that cannot be filled in full is filled in part with what is left (`min(need, To Budget left)`), and the rows after it get nothing.
- **TB-2.3** **Order.** Envelopes are taken in the Budget screen's order: category group order, then category order, then category id. Hidden groups and hidden categories are left out of the automatic actions, so hiding an envelope is never undone by a click. The popover's subtitle says "n hidden envelopes aren't included" when any hidden envelope would otherwise qualify.
- **TB-2.4** **One undo step.** Each action is one command: one SQLite transaction (R-REL-1) and one undo step (R-REL-5), named after the row ("Undo Assign to underfunded"). The plan is computed inside the command from the sheet as it stands, so a To Budget that changed since the popover opened gives the result of the rules on the current sheet. The result line reads "Assigned $412.00 to 3 envelopes" with Undo. Undo restores changed budget cells and notes exactly. A month-note row that an action created is retired by the session's undo (its text becomes NULL), as for any created Actual row.
- **TB-2.5** **Which writes.** Each write uses one of Actual's own budget actions, so Actual reads the file as if the user had made the same move there (parity, TB-7).
- **TB-2.6** **Retired (D83, 2026-12-01).** Through D74 the three actions were disabled in a currency without 2 places, because To Budget mixed the register scale and the budget scale. Every stored amount is now on one scale (CLS-12.15), so To Budget is a true figure in every currency and the three actions run in a yen budget as they do in a dollar budget, with the same caps. The one exception is a budget that still holds amounts saved at the old scale (CLS-12.20): its To Budget can be off by a factor of 100 until the user enters those amounts again, and the CLS-12.20 notice says so. The actions do not run differently there. Veritas does not guess which cells are old.
- **TB-2.7** **A preview is required while the CLS-12.20 notice stands.** In a budget that shows the CLS-12.20 notice (a currency without 2 places, no `amount_scale` marker, and at least one non-zero budget amount, hold, stored goal or Veritas goal, the same test as the notice), Assign to underfunded, Fund goals' monthly and Hold do not write on the first click. The popover first shows the plan: each envelope or goal with its amount, and the total (for Hold, the amount to be held and the To Budget left after it), in the notice's wording that the amounts may be off by 100. The user confirms, and only then does the one command run (TB-2.4). The core read returns `requiresConfirm` for these actions in that state (TB-10.1). Once the marker is stamped the actions behave as in any budget. Reason: `goal - budgeted` can be about 100 times too large when a goal was stored at the new scale and a cell is still at the old one, and the TB-2.2 cap would then be the only brake.

## TB-3 Assign to underfunded

- **TB-3.1** **Candidates.** Live, non-income, non-hidden envelopes (TB-2.3). A category of kind `debt_principal` or `savings` is a candidate like any other (CLS-3), since an unfunded loan-principal envelope shows overspent in Actual (debt.md A.6).
- **TB-3.2** **Pass 1: overspent envelopes.** For each candidate with `available < 0`, in order, cover the whole overspending from To Budget: Actual's `coverOverspending` with `from = To Budget` (`actions.ts:518-577`), which adds `min(-available, To Budget left)` to the envelope's budgeted amount and, like Actual, appends its movement note "Reassigned {amount} from To Budget → {category} on {Month dd}" to the month's notes (`addMovementNotes`, `actions.ts:727-777`).
- **TB-3.3** **Pass 2: monthly goal shortfalls.** After pass 1, for each candidate with a **monthly goal** in Actual's own figure, `zero_budgets.goal` for `M` with `long_goal` not 1, and `budgeted < goal`, in order, add `min(goal - budgeted, To Budget left)` to the budgeted amount, as Actual's "Fund goal from To Budget" does (`BalanceMenu.tsx:41-48`, `transferAvailable`, `actions.ts:578-593`). This is the shortfall Actual's goal status calls "Underfunded" (`GoalStatus.tsx:36-60`). Veritas reads the stored figure and never computes templates (R-BUD-6). A long-term goal (`long_goal = 1`) is a target and not a monthly amount, so it is not filled here. A Veritas goal's own monthly suggestion is filled by TB-4, not here. No movement note, as `transferAvailable` writes none.
  - **Since Actual 26.12 the stored goal can exist without a template run (D84, PAR-9).** Saving a category's automations in Actual's editor now records that category's `goal` for the month the editor is showing, without budgeting anything: Actual runs the templates as a dry run and stores the projected goal and `long_goal` (`goal-template.ts:40-90`, `getMonthGoal` at `:456`, release note `goal-on-automation-save`). The meaning of `goal` has not changed. It is still the amount the category's templates call for in that month, and `long_goal = 1` still marks a `#goal` target. Only when it is written has changed. TB-3.3 keeps its rule and reads the stored figure, so a category that Actual now shows as "Underfunded" right after its automations are saved is also one this pass tops up, which is what Actual's own "Fund goal from To Budget" row does for that envelope (`BalanceMenu.tsx:41-48`). Veritas matches Actual here and adds no rule.
  - **Three things to read the figure with.** The figure is per month: saving automations while looking at March stores March's goal and no other month's, so another month reads "Nothing is underfunded" until its goal is stored. The projection ignores To Budget, so the goal can be more than the user can fund, and TB-2.2's cap decides what is written. A stored goal's age is unknown, so each line in the plan's list says where its figure came from: "Goal $X in your automations", never a bare amount.
  - **A budget with old-scale amounts (CLS-12.20).** If the goal was stored by Actual 26.12 at the new scale while the cell is still at the old scale, `goal - budgeted` is about 100 times too large and the cap decides what is written. The CLS-12.20 notice is the warning, and the action does not behave differently.
- **TB-3.4** **Pass 1 before pass 2.** Overspending is covered before any goal is topped up, and pass 2 reads each budgeted amount after pass 1.
- **TB-3.5** **The subtitle** reads "{n} envelopes, ${total}" from the same rules, with the list a tap away, and "Nothing is underfunded" when `n` is 0. Disabled when To Budget is 0 or below.
- **TB-3.6** **Retired (D83).** Assign to underfunded runs in every currency (TB-2.6).

## TB-4 Fund goals' monthly

- **TB-4.1** **Candidates, and the month.** The action is offered only when the displayed month is the **current** month, because DEBT-8.1 defines months left and carry for the current month. For a past or a future month it is disabled (TB-1.4). Each Veritas goal (DEBT-8) with status `active`, whose category is live and not hidden, in order. Goals that are `reached`, `closed` or spent (DEBT-8.2, GOAL-10) get nothing, because a reached goal has no refill suggestion.
- **TB-4.2** **The amount.** The goal's monthly suggestion for `M` as the Goals screen shows it (DEBT-8.1: `remaining = max(0, target - carry)`, `monthly = ceil(remaining / months_left)`), and for each goal the need is `max(0, monthly - budgeted(M))`. Its budgeted amount is raised by `min(need, To Budget left)`. Following the suggestion leaves the carry unchanged (DEBT-8.1, G-1b), so running the action twice in a month writes nothing the second time. It never lowers a budgeted amount that is already above the suggestion.
- **TB-4.3** **Skipped, and said so.** A goal with no target date has no suggestion (DEBT-8.1), and is skipped and listed in the subtitle: "1 goal skipped: no target date".
- **TB-4.4** **Writes.** `transferAvailable` (`actions.ts:578-593`): the budgeted cell only, no movement note, no transaction. The goal's status is re-tested by DEBT-8.2's rule after the command (a goal whose available now reaches the target becomes `reached`).
- **TB-4.5** **The subtitle** reads "{n} goals, ${total}", and "No active goal needs funding" when `n` is 0.

## TB-5 Hold for next month…

- **TB-5.1** This is Actual's hold (`budget/hold-for-next-month`, `actions.ts:486-512`, and `calcBufferedAmount`, `actions.ts:34-41`), which Veritas already implements (`holdForNextMonth(month:amount:)`, `resetHold(month:)`). The row is offered when To Budget is above 0 and nothing is auto-held, as Actual's menu offers it (`ToBudgetMenu.tsx:46-54`). It opens a field "Hold this amount:" that defaults to the whole To Budget and accepts arithmetic like every amount field (R-BUD-3). The button is "Hold".
- **TB-5.2** **The clamp.** `change = min(max(amount, -held), max(To Budget, 0))`, and the new hold is `held + change`. Holds add up, a negative amount releases part of a hold, nothing above To Budget is held, and nothing is held or released when To Budget is 0 or below (Actual returns `false`), and Reset is the way to release then.
- **TB-5.3** **What it writes.** The month's `buffered` figure only. Held money leaves To Budget for the month and reappears in next month's To Budget. Reset (`resetHold`, `actions.ts:514-516`) sets `buffered` to 0.
- **TB-5.4** **Retired (D83).** Hold runs in every currency. Actual clamps the hold against To Budget, which is a true figure on the one scale (TB-2.6).

## TB-6 Naming

- **TB-6.1** **Decision (Ryan, 2026-11-26), on Fred's ruling: both names stay. The Budget screen's action is "Move budget" and is not renamed "Move money".** "Move money" is already the register's action for a transfer between accounts (R-XFER-1, `MoveMoneySheet`, the command palette and ⌘K). That action writes a pair of transactions. Moving budget between envelopes writes no transaction and does not change any balance (AI-7.3, classification CLS-2). One name for both would invite a user to think an envelope move is a transfer or the reverse. Actual keeps them apart too: "Transfer to another category" and "Move to a category" for budget, a transaction transfer for accounts.
- **TB-6.2** **Exact labels.**
  - Register toolbar, command palette: **Move money** (accounts, unchanged).
  - Budget toolbar and its sheet title and button: **Move budget** (envelopes, unchanged).
  - To Budget popover: **Assign to underfunded**, **Fund goals' monthly**, **Hold for next month…**, and the existing **Move to a category**, **Cover from a category**.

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
4. **Fund goals' monthly.** "New laptop": target 150000, target date 2027-06-15, carry 0, budgeted 5000 in `M`. Months left from 2026-11 through 2027-06 is 8, `monthly = ceil(150000 / 8)` = 18750, need 18750 - 5000 = 13750. "Trip": target 60000 due 2027-03-31, 5 months left, `monthly` 12000, budgeted 12000, need 0. "Emergency" is `reached`: nothing. To Budget 10000: Laptop gets `min(13750, 10000)` = 10000, shown "$100.00 of $137.50". Run again with To Budget 20000 and Laptop budgeted 15000: need 18750 - 15000 = 3750.
5. **Idempotent.** The setup of example 4 but with To Budget of 20000: the first run funds the whole 13750 (budgeted 18750, To Budget 6250). Running the action again writes 0, because budgeted 18750 equals the suggestion (need 0).
6. **Hold.** To Budget 35000, nothing held. The field defaults to 35000. Hold 20000: To Budget 15000, "For next month" 20000. Hold -5000 (a release): change `max(-5000, -20000)` = -5000, held 15000, To Budget 20000. Hold 30000: change `min(30000, 20000)` = 20000, held 35000, To Budget 0. Reset: held 0, To Budget 35000. With To Budget 0 the row is disabled, so a release needs Reset, because Actual's hold does nothing when To Budget is 0 or below.
7. **A budget without 2 places (D83).** A yen budget that carries the `amount_scale` marker (no notice, no TB-2.7 preview), with ¥50,000 of income (stored 5000000) and ¥49,500 budgeted (stored 4950000). To Budget reads 5000000 - 4950000 = 50000, ¥500, a true figure. Envelopes: Groceries available -1200000 (¥12,000 over) and Insurance budgeted 500000 with a monthly goal of 2000000. Assign to underfunded: pass 1 covers `min(1200000, 50000)` = 50000 into Groceries (it stays 1150000 short, TB-2.2) and To Budget is 0, so Insurance gets nothing. The result line reads "Assigned ¥500 to 1 envelope". The same steps in a dollar budget give the same arithmetic in cents. Nothing is disabled.
8. **Fund goals' monthly in another month.** On 2026-11-22 with the Budget screen showing 2026-10 or 2027-01, the action is disabled with "Goals are funded for the current month only." Assign to underfunded and Hold stay available there.
9. **One undo step.** After example 1, Undo restores Groceries, Gas and Insurance to their earlier budgeted amounts and the month's notes to their earlier text, as one step.
10. **A goal stored when automations were saved (D84, PAR-9).** Month `M` is 2026-11. The user saved Insurance's automations in Actual 26.12 while looking at November. Actual stored `goal` 20000 with `long_goal` empty for November and budgeted nothing, so Insurance's budgeted amount is 5000. To Budget 50000, no overspent envelope. Pass 2: 20000 - 5000 = 15000, written (35000 left). The list line reads "Insurance +$150.00, goal $200.00 in your automations". Looking at December the same pass reads no stored goal and writes nothing for Insurance: "Nothing is underfunded".
11. **A `#goal` target is not a monthly goal.** Vacation has `goal` 300000 with `long_goal` 1 (a `#goal` target, or Veritas's own goal, D36) and budgeted 10000. Pass 2 skips it. A category with a null `goal`, or a `goal` of 0, has no need either.

## TB-9 Decisions and open questions

**Decisions (Ryan, 2026-11-26)**

1. **Naming.** Both names stay: "Move budget" is for envelopes and "Move money" is for accounts (TB-6).
2. **"Assign to underfunded"** tops up to Actual's own stored goal figure for the month, the non-long goal (TB-3.3). A Veritas goal's own monthly suggestion is filled by "Fund goals' monthly" (TB-4).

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

The To Budget card shows the totals Actual shows beside To Budget, and a bar of where the month's money went. Every figure is a core field (TB-10.1's rule); the shell adds and compares nothing.

**The identity.** `To Budget = (income + from last month) + overspent last month (at most 0) - the expense groups' budgeted - held for next month`. Spending is not in it: a purchase lowers its envelope, not To Budget.

- **TB-11.1** **Stats.** Four, in this order, each its own accessibility element:
  - **Available funds**, `availableFunds`: Actual's `available-funds`, income plus from last month. A tooltip names the two: "Income {x}, From last month {y}". Always shown.
  - **Overspent in {previous month}**, `overspentLastMonth`, as it comes (at most 0). Shown only when not 0.
  - **Budgeted**, `budgetedTotal`: the sum of `budgeted` over every expense group, hidden groups included, as a positive figure. `BudgetMonth.budgeted` is Actual's negated total; the shell never negates it. Always shown.
  - **Held for next month**, `forNextMonth`. Shown only when above 0.

  "Income" and "Spent" are not headline stats. Income alone does not reconcile with To Budget (income 500000, from last month 100000, budgeted 440000 gives To Budget 100000, not 60000), and Spent does not enter To Budget and includes debt paydown and savings envelopes, which are not spending (CLS-9). Both stay where they are: Income in the Available funds tooltip, Spent in each envelope's column. The word is "Budgeted", Actual's and the column header's; "Assign" stays a verb ("Assign to underfunded", "All assigned").
- **TB-11.2** **Allocation.** `allocation` is an ordered list the core builds from the same sheet: one segment per expense group with `budgeted` above 0 (hidden groups too, labelled "{name} (hidden)"), then "Held for next month" when above 0, then "To Budget" (the hatched stretch) when above 0, or, when To Budget is below 0, a last entry "Overbudgeted" holding the amount over. That entry is a legend line with no width and no hatched stretch is drawn. The bar's width is the sum of its drawn segments, which equals `availableFunds + overspentLastMonth` whenever To Budget is 0 or more. Widths use the integer amounts as relative weights; no percentage is shown. When nothing is budgeted, held or left, the list is empty and no bar is drawn.
- **TB-11.3** **Where it shows.** Not in a tracking budget (no To Budget, no carry-in, no hold). The card in Dense keeps the stats and drops the bar and legend.
- **TB-11.4** **Wording.** Legend entries are "{label} {amount}": "Bills $2,500.00", "Old (hidden) $100.00", "Held for next month $400.00", "To Budget $1,000.00", "Overbudgeted $500.00". No percentages and no caption. VoiceOver reads the bar and legend as one element, "Budget allocation", whose value is the entries in bar order joined by ", ".

**Worked examples (tests).** Amounts in cents.

- **A.** Income 500000, from last month 100000, overspent last month -20000. Groups Bills 250000, Everyday 150000, Fun 30000, Old (hidden) 10000. Held 40000. Available funds 600000, Budgeted 440000, To Budget 600000 - 20000 - 440000 - 40000 = 100000. The segments are 250000, 150000, 30000, 10000, 40000 and 100000, which sum to 580000, the money there was to budget (600000 - 20000).
- **B.** Income 300000, Bills 250000, Fun 100000. To Budget -50000. Two group segments, no hatched stretch, and the legend ends "Overbudgeted $500.00".
- **C.** Income 300000, budgeted 300000. To Budget 0: no hatched stretch.
- **D.** Income 0, from last month 80000, nothing budgeted. Available funds 80000; the bar is one hatched stretch of 80000.
- **E.** Everything 0: no bar.

**Open for Ryan (defaults stand).** Many groups: every group is drawn and the legend wraps; the alternative is for the core to fold the smallest into "Other groups". A group with a negative total draws nothing, so the bar does not close in that case; the alternative is a legend line "Reduced by {amount}".
