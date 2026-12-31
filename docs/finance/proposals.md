# Proposal inbox (D87 Decision 2, `veritas.proposal/1`)

Status: decided. Ryan decided PROP-8 items 1 to 4 on 2026-12-17. Revised 2026-12-17: PROP-3.8 (a move into or out of an income category is refused), PROP-3.9 (a categorize aimed at a value-update row, or at a row in an account outside the budget, is refused on the card), the order of problems in PROP-4.1.1, and examples E-17 to E-20. Revised 2026-12-26 for D93: PROP-9 (the sentence, what stays visible and what goes under Details) and PROP-10 (consent before connecting an AI app). The ruling in PROP-8 item 5 is Fred's, for Ryan to confirm. Owner: Fred. Builds on to-budget.md (TB-n), snapshot.md (SNAP-n), classification.md (CLS-n), debt.md (DEBT-8) and actual-format.md section 5.6 and 5.8. The proposal's shape, limits, validation and the MCP bridge are in D87 and are not repeated here. This file rules on what each card shows, which month's To Budget is "the effect", how `expect` is checked and when a change is called large. Amounts are stored integers with 2 implied decimals in every currency, called cents here (CLS-12.15). Examples are made up and written in cents.

## PROP-0 Definitions

- **Month `M`.** The `month` of a change. For `transaction.categorize` it is the month of the transaction's date. Goal ops have no month.
- **Current month `C`.** The month of `today`, where `today` is one civil date taken once when the card is built (the same rule as SNAP-0.1). It is never read twice.
- **Read.** `budgetMonth(month, today)` for an envelope sheet, the goals read for goals, the classification (CLS-7) for a transaction's kind. A card shows figures from these reads and no others.
- **Before and after.** The same read taken on the budget as it is, and on a scratch copy after the change's command has run on it (PROP-2.1).
- **Effect on To Budget.** For one month, the after `toBudget` minus the before `toBudget`, from the same read, in checked i64. It is the only arithmetic a card does, and it is never taken from the command's inputs.

## PROP-1 The inbox in brief

- **PROP-1.1** Each change is its own card with its own approve and dismiss. (The command keeps the older name, `reject_proposal_change`, and is undone as "Dismiss Suggestion".) Clean budget changes for one month share a card, and one button approves the ones that are checked (PROP-11, D96). Nothing approves a whole inbox or a whole reply without the rows in front of the person. The order is the user's.
- **PROP-1.2** An approved change runs through the normal command path: the same validation as a click, one undo step (R-REL-5). A `BulkEdit` snapshot is taken before the first apply from a proposal (D87).
- **PROP-1.3** A change that depends on another (two moves out of the same envelope, a budget.set after a move) is not ordered by the importer. Each card is recomputed after every other change in the proposal is applied or undone (PROP-2.5), so its before figures are the real ones, and its `expect` is judged against the real figures too (PROP-4.3). The changes of a group are read together (PROP-11).

## PROP-2 How a card is computed

- **PROP-2.1 Plan on a scratch copy. Approved.** The core builds the card by running the change's real command on a copy of the budget and reading the same figures before and after. The copy is in memory or a temporary file inside the app's own container, is never the working budget, writes no undo entry, and is deleted when planning ends. The command is the one the apply will run, so validation and results cannot differ. Nothing is computed outside the core's reads. This is the "hypothetical scenarios never touch real data" rule.
- **PROP-2.2 One date, one read.** Before and after use the same `today` and the same read function. A read returns the month it was asked for or the card says "That month isn't in this budget." and the change cannot be approved. The clamped sheet is never used (SNAP-2.1, TB-15.2).
- **PROP-2.3 Exact, always.** A card shows exact amounts in the budget's currency, whatever the snapshot's redaction was. Redaction protects what leaves the Mac, and a card never does. Sign convention: the Budget screen's (budgeted positive, Spent positive for money out, available negative when overspent).
- **PROP-2.4 A refused change.** When the command refuses on the copy, the card shows the command's own message, no figures, and approve is disabled. Dismiss still works. A change the AI app wrote wrongly (a bad amount, a misspelled field) gets the format's own reason after `The AI app made a mistake in this change. Ask it to try again, and tell it this:`. The card never repairs a change (no clamping, no rounding, no "closest category").
- **PROP-2.5 Recompute.** The card is rebuilt when it is first shown, after any other change from the same proposal is applied or undone, and again at the moment of the approve click. If any figure on the card differs at the click, nothing is applied, the card refreshes and says `These figures changed after you opened this card, so we haven't approved it yet. If they still look right, approve it again.` and the user must click again.
- **PROP-2.6 Which month's To Budget.** The card compares To Budget for `M` and, when `M` is before `C`, also for `C`. When `M` is after `C`, only `M`. It shows a figure only for a compared month whose To Budget changes (PROP-9.4). Reason: To Budget carries forward (`from-last-month = to-budget[P] + buffered-selected[P]`, actual-format 5.6), so a change to an old month reaches this month's To Budget, and that is the figure the user can act on. The months between are not shown. When a created month exists after the last month compared, the card adds `Later months build on this one, so their figures can change too.`
- **PROP-2.7 A past month.** A change whose `M` is before `C` carries `This changes a month that's already over.`
- **PROP-2.8 Nothing changes To Budget.** When every To Budget pair on the card is equal, the card prints one line instead of the pairs, and the line depends on the op (PROP-3). The card never prints a zero effect as `0.00`.

## PROP-3 What each op's card shows

Figures are before then after, for month `M` unless said. PROP-9 decides which of them are visible at once and which are under Details.

| Op | Figures shown | To Budget line when nothing changes |
|---|---|---|
| `budget.set` | The envelope's `budgeted` and `available`. | `To Budget stays the same.` (only when the amount is already the stored one) |
| `budget.move`, category to category | `budgeted` and `available` of the from envelope and of the to envelope. | `To Budget stays the same.` The two To Budget figures are read, and are equal by construction. A difference is a defect: the card prints the figures and approve is disabled. |
| `budget.move`, from To Budget | The to envelope's `budgeted` and `available`, and To Budget. | |
| `budget.move`, to To Budget | The from envelope's `budgeted` and `available`, and To Budget. | |
| `goal.create` | The goal's `target`, `targetDate`, and when it has a date the `suggestedMonthly` and `monthsLeft` (DEBT-8.1) read after. Before: "This is a new goal, and it gets its own envelope." | `To Budget stays the same.` |
| `goal.update` | Before and after of `target`, `targetDate`, `suggestedMonthly`, `monthsLeft`, `progressPercent` (DEBT-8), each only when it exists. | `To Budget stays the same.` |
| `rule.create` | The rule in the sentence form of R-RULE-2, and when the core can preview it, `{n} transactions you already have match this rule, and adding it won't change them.` (`1 transaction you already have matches this rule, and adding it won't change it.` for one, `None of the transactions you already have match this rule.` for none). No before and after figures. | `To Budget stays the same for now.` |
| `transaction.categorize` | The transaction (date, payee as the register shows it, account, amount, and for a split line its parent's date). Category before and after. How it counts before and after, read from the classification (CLS-7), never decided by the card, and in the words of PROP-9.6. For the old category and the new category in `M`: Spent (`activity` negated once by the core) and `available`; an income category shows Received (`activity` as it is) and no `available`. | `To Budget stays the same.` |

- **PROP-3.1 To Budget is shown for `M` and `C` (PROP-2.6)** on every op that has a month and every `transaction.categorize`. Goal ops and `rule.create` never show To Budget pairs.
- **PROP-3.2 `budget.set`** sets the cell to `amount`, it does not add to it. The effect on `M`'s To Budget is the negative of the change in `budgeted` for an expense envelope (actual-format 5.6, `total-budgeted`).
- **PROP-3.3 `budget.move` from or to To Budget.** The To Budget end is written `{ "toBudget": true }` in `from` or `to`. Moving from To Budget lowers To Budget by `amount` and raises the envelope's `budgeted` by `amount`. Moving to To Budget does the opposite.
- **PROP-3.4 Warnings that do not block.** `This leaves {name} overspent by {amount} in {month}.` when the after `available` of an envelope that was not overspent is below 0, or deepens. `{month}` is `M`, written as in the next line. `This leaves To Budget {amount} below zero in {month}, so more is budgeted than you have.` when the after To Budget of a month the card shows (`M`, and `C` when it is shown, PROP-2.6) is below 0 and was not, or is lower than it was. `{month}` is the English month name in full and the year, `February 2027`, and it is always written, also when `M` is `C`, so the line reads the same in every case. Each month that goes negative gets its own line, so when both `M` and `C` go negative the card shows two lines, `M` first, and each names its own month and its own amount. The user's click is the approval, and the same moves are possible on the Budget screen.
- **PROP-3.7 `budget.set` on an income category is refused.** An income category (a category in a group with `isIncome`) has no budget to set: its cell changes nothing in an envelope budget (SNAP-2.5 shows `received`, not `budgeted`). The change is a per-change problem like PROP-2.4: the card shows the message, no figures, and approve is disabled. The message is exactly:

  `Income envelopes don't have a budget, so there's nothing to set.`

  It is decided from the category's group before the command runs, and it comes before any `expect` check.
- **PROP-3.8 `budget.move` into or out of an income category is refused.** The same reason as PROP-3.7: an income category has no budget, so there is nothing to move into or out of it. The refusal applies when either end of the move is an income category, including a move from or to To Budget. It is a per-change problem like PROP-2.4 (the card shows the message, no figures, approve is disabled, Dismiss works). The message is exactly:

  `Income envelopes don't have a budget, so there's nothing to move.`

  It is decided from the category's group before the command runs, and it comes before any `expect` check (PROP-4.1.1 gives the order).
- **PROP-3.5 `transaction.categorize`.**
  - A split parent is refused (`This transaction is split, so the envelope has to go on one of its lines.`, CLS-4 row 1). A line is addressed by its own id.
  - Categorizing into an income category raises `M`'s To Budget by the amount, because `total-income` feeds it. Categorizing an expense envelope changes activity and available, and reaches To Budget only through `overspentLastMonth` of the next month when the envelope's leftover goes negative without rollover (actual-format 5.6). Both appear because the card reads the sheets.
  - A row that takes no category is refused on the card, not approved with no effect (PROP-3.9).
  - Uncategorizing is not a v1 operation. If it is added, it is refused for the same rows as categorizing (PROP-3.9).
- **PROP-3.9 A categorize aimed at a row that takes no category is refused.** Two kinds of row take no category, and a `transaction.categorize` aimed at either one is a per-change problem like PROP-2.4: the card shows the message, no figures, approve is disabled and Dismiss works. The AI helper's `propose` tool makes the same check when it receives the change, from the same function, and refuses with the same sentence, so the AI hears the refusal at once and not later on the card.
  - **A value-update row** (a row VAL-3.9 derives from a valuation, `valueUpdate` in the snapshot, SNAP-6.4). The message is exactly the bus's own (`VALUE_UPDATE_IS_DERIVED`):

    `This row is a value update. Change the account's value instead.`

  - **Any other row in an account outside the budget**, including a mirror leg. Actual gives rows in such an account no category and clears one on every update (`reference/actual/packages/loot-core/src/server/transactions/index.ts:92`, `:119`, `actual-format` section 4.2), so the write changes nothing, and Veritas keeps that result (compatibility is the spec). What Veritas decides is the label: a card that is Ready, then recorded as Approved while nothing was written, tells the user a change happened that did not. The message is exactly:

    `This transaction is in an off-budget account, so it can't have an envelope.`

  - **Order of problems for a `transaction.categorize`:** unknown reference (a left-out id is unknown, SNAP-0.8.5), then the split parent, then the value-update row, then the account outside the budget. A value-update row is always in an account outside the budget, so it gets its own, more specific message first. The first problem found is the only one shown. These refusals come before any `expect` check, and a refused card shows no figures, so no line about what the AI saw (PROP-4.3) appears on it.
  - **The side of an on to off transfer that is in a budget account** is in a budget account and is categorized as before (CLS-1: the on-budget row carries the category and the kind). Only the off-budget side, the mirror, is refused.
  - **At the click.** PROP-2.5's recompute at the click runs this same check, so a card that was Ready when opened and whose row has since become a value update, or whose account has since gone off budget, applies nothing and refreshes into the refusal.
- **PROP-3.6 What a card does not show.** Net profit, other months' envelopes, and the effect on later months beyond PROP-2.6. PROP-9.6 is how a reader sees that a categorization changes how the transaction counts.

## PROP-4 `expect`

- **PROP-4.1 Which fields.** `expect` is optional on every change. An absent key is not checked. A key not listed for the op makes the change invalid (`deny_unknown_fields`). Amount strings follow D86 and the signs the AI saw in the snapshot (SNAP-0.4).

  | Op | Keys | Compared with |
  |---|---|---|
  | `budget.set` | `budgeted`, `available` | the envelope's `budgeted` and `available` in `M`, before the change |
  | `budget.move` | `fromAvailable`, `toAvailable`, `toBudget` | `available` of the from envelope and of the to envelope in `M`, and `toBudget` of `M`, before the change. `fromAvailable` and `toAvailable` are not allowed when that end is To Budget |
  | `goal.create` | none | |
  | `goal.update` | `target`, `targetDate` (`null` means no date) | the goal's current `target` and `targetDate` |
  | `rule.create` | none | |
  | `transaction.categorize` | `categoryId` (`null` means it was uncategorized), `amount` | the transaction's current category id and amount (the line's own amount for a split line) |

- **PROP-4.1.1 `expect` on a To Budget end is refused.** A `budget.move` with `from` `{ "toBudget": true }` that carries `expect.fromAvailable`, or with `to` `{ "toBudget": true }` that carries `expect.toAvailable`, is never skipped silently. The change is refused as a per-change problem (PROP-2.4: the card shows the message, no figures, approve disabled, Dismiss works). The card reads, for either end:

  `To Budget isn't an envelope, so the AI app has to send this change again with the To Budget figure it saw.`

  The AI app reads, for `fromAvailable` and `toAvailable`:

  `To Budget isn't an envelope, so send this change again with toBudget instead of fromAvailable.`

  `To Budget isn't an envelope, so send this change again with toBudget instead of toAvailable.`

  When both ends are To Budget the move is refused by its own rule before this one. A change that carries both a refused `expect` key and another problem shows the first problem in this order: unknown reference, PROP-3.7 (for `budget.set`) or PROP-3.8 (for `budget.move`), this rule. For `transaction.categorize` the order is in PROP-3.9.
- **PROP-4.2 Comparison.** Amounts compare as integers in cents, exactly, after parsing. Ids compare exactly. There is no tolerance. A figure that cannot be read now (the category is gone) is a mismatch.
- **PROP-4.3 When.** At review (when the card is built) and again at apply (PROP-2.5). A mismatch marks the change `{what} was {x} when the AI app looked, and it's {y} now.` with the exact figures on the card. `{what}` names the figure that moved (what's budgeted for or available in an envelope by name, To Budget, a goal's target or target date, the transaction's amount or its envelope), and a transaction with no envelope reads Uncategorized. The button reads `Approve Anyway` and needs a second click. After another change of the same proposal has been applied, a mismatch on a figure it moved is expected and is shown the same way.
- **PROP-4.4 Rounded or percentage snapshots. Ruling: the AI omits amount-valued `expect` fields, and the importer compares exactly.** When the snapshot's `redaction.rounding` is `nearest` or `percent`, the AI saw an approximation of every amount, so an amount `expect` can never equal the exact figure and would raise a false "changed" on every change. Comparing after rounding the current figure the same way is refused: the importer does not know the unit (a proposal does not say what the AI saw, and a pasted value like `1200` is ambiguous between 10 and 100), the check would pass real changes (11950 and 12040 both round to 12000 at step 1000, and a change of 90 is missed), and a green check the figures do not support is worse than no check. The prompt says, verbatim:

  `If the snapshot says its amounts are rounded or shown as percentages, leave out every expect field that holds an amount. Keep the others.`

  Non-amount keys (`categoryId`, `targetDate`) stay exact in every mode and are the useful ones then.
- **PROP-4.5 Saying what was not checked.** Every change of an op that defines an amount key (`budget.set`, `budget.move`, `goal.update`, `transaction.categorize`) that carries no amount-valued `expect` shows `The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.` The exact before and after are visible on the card, which is the user's check.
- **PROP-4.6 Percent mode.** In percent mode the AI sees no amounts (SNAP-7.14), so an amount in a proposal comes from the user. Its `transaction.categorize` has no `amount` expect, and a `budget.*` change has no amount expect. `basedOn.asOf` is still sent.

## PROP-5 Large changes

- **PROP-5.1 The measure.** `budget.set`: the absolute change in `budgeted`. `budget.move`: `amount`. `goal.create`: `target`. `goal.update`: the absolute change in `target`. `transaction.categorize`: the absolute transaction amount. `rule.create` has no amount.
- **PROP-5.2 The threshold. Relative to the budget, decided for Ryan to confirm.** A change is large when its measure is at least 5% of the `budgetIncome` of `M` (the month of the card, or the transaction's month), tested without division: `100 * measure >= 5 * budgetIncome`, i128. A fixed dollar threshold is wrong because the same figure means different things in a yen budget and a dollar one. Goal ops use the `budgetIncome` of `C`.
- **PROP-5.3 No base.** When `budgetIncome` of the month is 0 or below, or the month has no income group, nothing can be compared, so every change with a measure above 0 is large, and the reason reads `We count this as a large change because the month has no income in its budget to compare it with.`
- **PROP-5.4 A second reason.** A `transaction.categorize` whose `kind` changes (CLS-7) is large regardless of size, with the reason `This changes how the transaction counts in your reports.`
- **PROP-5.5 What it does.** A large change carries a line that says why it stands out. It reads `This is a large change, worth at least 5% of the income in the month's budget.` (or the lines of PROP-5.3 and PROP-5.4). It needs no extra click and blocks nothing. It adds no number to the card, because a percent would be a new figure. The line sits under Details (PROP-9.5). What a large change can do to the budget is already visible (PROP-9.4).

## PROP-6 Worked examples (cents, made up)

Scenario: `today` 2027-02-14 so `C` is 2027-02. The budget's currency is USD, so card text writes amounts as `$30.00` (PROP-2.3). February: Fun money budgeted 20000, activity -8000, available 12000. Dining budgeted 15000, activity -18820, available -3820 (carry 0). `toBudget` 27000, `budgetIncome` 500000.

- **E-1 Cover overspending, category to category.** `budget.move` 2027-02, Fun money to Dining, `amount` "38.20". After: Fun budgeted 16180, available 8180; Dining budgeted 18820, available 0. To Budget 27000 before and after: `To Budget stays the same.` Measure 3820: 100 * 3820 = 382000 against 5 * 500000 = 2500000: not large. Expect `fromAvailable` "120.00" matches 12000.
- **E-2 From To Budget.** Move 5000 from To Budget to Dining. Dining budgeted 15000 to 20000, available -3820 to 1180. To Budget 27000 to 22000, effect -5000. Measure 5000: 500000 < 2500000, not large.
- **E-3 Overbudgeting.** Move 30000 from To Budget to Dining. To Budget 27000 to -3000. Card warns `This leaves To Budget $30.00 below zero in February 2027, so more is budgeted than you have.` Large: 100 * 30000 = 3000000 >= 2500000.
- **E-4 To To Budget.** Move 2000 from Fun money to To Budget. Fun budgeted 20000 to 18000, available 12000 to 10000. To Budget 27000 to 29000, effect +2000.
- **E-5 budget.set.** Groceries budgeted 40000, activity -41000, carry-in 3000, so available 2000. Set to 45000: available 7000. To Budget 27000 to 22000, effect -5000. Set to 38000 instead: available 0, To Budget 29000, effect +2000.
- **E-6 Large boundary.** `budgetIncome` 500000: a measure of 25000 is large (2500000 >= 2500000), a measure of 24999 is not (2499900 < 2500000).
- **E-7 Categorize across a month boundary, no rollover.** January Dining: budgeted 10000, activity -8000, available 2000, rollover off. February Dining: budgeted 15000, activity -5000, carry-in 2000, available 12000. A January 20 transaction of -6000 is uncategorized. Categorize it to Dining. January: activity -8000 to -14000, available 2000 to -4000. February `overspentLastMonth` 0 to -4000 and Dining carry-in 2000 to 0, so Dining available 12000 to 10000. To Budget for 2027-01 unchanged at 9000. To Budget for 2027-02 (this month) 27000 to 23000, effect -4000 (to-budget moves by `overspentLastMonth`, actual-format 5.6). The card shows To Budget for February only, because January's doesn't change (PROP-9.4). It also shows the January envelope figures, the warning that Dining is overspent by 4000 in January 2027, `This changes a month that's already over.` and `Later months build on this one, so their figures can change too.`
- **E-8 The same with rollover on.** January Dining available -4000 carries. February `overspentLastMonth` stays 0, February Dining available 12000 to 6000 (carry-in -4000), To Budget for 2027-02 stays 27000. Neither month's To Budget changes, so the card shows no To Budget figures and prints `To Budget stays the same.` once, with `Later months build on this one, so their figures can change too.` The card cannot show February's envelope (PROP-3.6), which is why that line exists.
- **E-9 Income.** An uncategorized deposit of +300000 in CHK on 2027-02-10 is categorized to Salary (income group). February To Budget 27000 to 327000, effect +300000. `kind` before `expense` (uncategorized positive row, CLS-4 row 15), after `income`: large for both reasons.
- **E-10 Split parent.** `transaction.categorize` on a split parent: refused, `This transaction is split, so the envelope has to go on one of its lines.`
- **E-11 Why not compare after rounding.** The AI saw nearest 10 (step 1000). Fun money available is exactly 11950, shown to the AI as 120. Its `expect` `fromAvailable` is "120". Exact comparison says 12000 is not 11950 and flags a change that did not happen. Rounding the current figure instead would say equal, and would also say equal after the figure became 12040. That is why the AI omits it (PROP-4.4), and the card says `The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.`
- **E-12 No income this month.** `budgetIncome` 0 on 2027-02-01: a move of 100 is large, reason `We count this as a large change because the month has no income in its budget to compare it with.`
- **E-13 A goal update.** Target 150000 to 180000, `available` 30000: `progressPercent` 20 before, and after whatever integer the core's goals read returns for 30000 of 180000 (the card never computes it, DEBT-8). `To Budget stays the same.` Measure 30000 against `budgetIncome` 500000 of `C`: large.

- **E-14 Both months go negative.** `today` 2027-02-14, `M` 2027-01. January To Budget 3000, February To Budget 27000 (January's 3000 carries into it). `budget.move` 30000 from To Budget to Dining in January. January To Budget 3000 to -27000, effect -30000. February To Budget 27000 to -3000, effect -30000 (it carries, PROP-2.6). Warnings, in this order: `This leaves To Budget $270.00 below zero in January 2027, so more is budgeted than you have.` then `This leaves To Budget $30.00 below zero in February 2027, so more is budgeted than you have.` Both figures are the reads' (PROP-0), the card derives neither from the other.
- **E-15 Income category.** `budget.set` on Salary (income group), amount "5000.00": refused, `Income envelopes don't have a budget, so there's nothing to set.`, approve disabled.
- **E-16 expect on a To Budget end.** `budget.move` from To Budget to Dining with `expect` `{ "fromAvailable": "270.00" }`: refused, and the card reads `To Budget isn't an envelope, so the AI app has to send this change again with the To Budget figure it saw.` while the AI app reads `To Budget isn't an envelope, so send this change again with toBudget instead of fromAvailable.` The same move with `expect` `{ "toBudget": "270.00" }` and To Budget 27000 is accepted. A move from Fun money to To Budget with `expect` `{ "toAvailable": "0.00" }`: refused, with the same card line, and the AI app reads `To Budget isn't an envelope, so send this change again with toBudget instead of toAvailable.`

- **E-17 Move into an income category.** `budget.move` 2027-02, Fun money to Salary (income group), `amount` "50.00": refused, `Income envelopes don't have a budget, so there's nothing to move.`, approve disabled, Dismiss works, no figures. A move from To Budget to Salary with `expect` `{ "fromAvailable": "270.00" }` is refused with the same message, not with the PROP-4.1.1 message: PROP-3.8 comes first. A move from Salary to Dining is refused the same way.
- **E-18 Categorize a value-update row.** BRK is an off-budget asset valued 1050000 on 2027-01-31 with a derived row of +30000 on that date (VAL-15, Master). `transaction.categorize` on that row to Dining: refused, `This row is a value update. Change the account's value instead.` Approve is disabled, Dismiss works. The helper's `propose` answers with the same sentence and records nothing.
- **E-19 Categorize a row in an account outside the budget.** A hand-typed row of +5000 in BRK on 2027-02-03, no category. `transaction.categorize` to Salary: refused, `This transaction is in an off-budget account, so it can't have an envelope.` Nothing is written and no decision is recorded as Approved. The helper's `propose` refuses it with the same sentence. The mirror leg of a CHK to BRK transfer is refused the same way, and the CHK leg of that transfer can be categorized (CLS-4 rows 7 to 9).
- **E-20 Order.** A split parent in BRK is refused with `This transaction is split, so the envelope has to go on one of its lines.` (the split parent comes before the account test). A value-update row is refused with the value-update message, never with the outside-the-budget one.

## PROP-9 The sentence, what stays visible and what goes under Details (D93)

This section decides the layout of every card. Where PROP-2 to PROP-5 say "the card shows", PROP-9.4 and PROP-9.5 say where. The strings quoted in PROP-2 to PROP-5 are the facts each line must carry. The content writer words them, and tests pin the final wording. The sentences quoted in this section's examples are the shipped ones.

- **PROP-9.1 One sentence, written by the core.** The card's read returns one plain sentence for the change. The core builds it from the resolved change and the PROP-2.1 reads. It never contains the AI's own words, and Swift never assembles it. It is rebuilt whenever the card is (PROP-2.5).
- **PROP-9.2 What every sentence obeys.**
  1. Envelope, goal, payee and account names are the budget's current names, in full. A name is never shortened or guessed.
  2. Amounts are exact and in the budget's format (PROP-2.3).
  3. A month is its English name. The year is added when it isn't the year of `today`. A day is written as month and day, with the year on the same condition. No ISO date appears on a card.
  4. It says what approving will do. It doesn't say whether that is wise, and it gives no reason.
  5. It never uses an op name, a field name, `kind`, `row`, `leg`, `internal transfer` or `reclassify`.
  6. If two different changes could produce the same sentence, the sentence is missing a fact (PROP-9.2.7 and PROP-9.2.8 say which). The one exception is a rule's counted conditions and actions, which Details shows whole (PROP-9.3).
  7. **Transactions that would read the same.** The facts below are added only when another live transaction has the same payee as shown, date and signed amount, and both are lines of a split or neither is. A split parent takes no envelope, so it never counts as the other one for a transaction that can take one. In this order, each only while some transaction still reads the same:
     1. The account.
     2. If another is in the same account: the note, or that there is none. Notes that differ only in spacing are the same note.
     3. If another still matches and is in a different envelope, or has none where this one has one: the envelope it's in now, or that it has none. A sentence that already names that envelope doesn't say it twice.
     4. If nothing above tells them apart: that it is one of N alike, counting itself.

     "One of N" is enough. What is left has the same account (but see PROP-8 item 7), date, amount, payee, note and envelope, so filing any one of them gives the same envelope figures, To Budget and reports. They can still differ in things that don't change the budget, such as cleared status or which split a line belongs to.
  8. **Names that are shared.** Goals with the same name are told apart by their envelope's group, as envelopes are. Accounts with the same name are told apart by type, by open or closed, or by both.
- **PROP-9.3 The facts per op.**

  | Op | The sentence must carry | Trap |
  |---|---|---|
  | `budget.set` | The envelope, the month, the old budgeted amount and the new one. | It sets the amount, it doesn't add to it. "Add $500.00 to Groceries" is wrong for a set to $500.00. When old equals new, it says the amount is already that. |
  | `budget.move` | The amount, where it comes from, where it goes and the month. To Budget is named like an envelope. | No bank money moves. Don't say "transfer" or "pay". |
  | `goal.create` | The goal's name, its target, and its date or that it has none. | A goal sets no money aside. The sentence may not say "save $1,500.00" as if approving did it. |
  | `goal.update` | The goal, and old and new for each field that changes. A removed date is said to be removed. | A field that stays the same is left out. |
  | `rule.create` | The conditions, whether all or any of them must match, what the rule then does, and that it acts on transactions added later. | When the list is too long to show whole, the sentence says how many more conditions or actions there are, and Details has the whole rule. It never leaves one out silently. |
  | `transaction.categorize` | The amount, whether money left or arrived, the payee (or the other account for a transfer), the date and the new envelope. The old envelope when there was one. That it is one line of a split, when it is. How it counts, when that changes (PROP-9.6). | The envelope changes. The payment itself doesn't, so the sentence may not say the money moves. |

- **PROP-9.4 Always visible, never under Details.** In this order:
  1. The sentence.
  2. A refusal (PROP-2.4, 3.7, 3.8, 3.9, 4.1.1). The sentence then only restates what was asked for and carries no before or after figure.
  3. Figures that moved: `These figures changed after you opened this card, so we haven't approved it yet. If they still look right, approve it again.` (PROP-2.5) and the mismatch line with both figures (PROP-4.3).
  4. Every PROP-3.4 warning, each with its name, amount and month.
  5. The before and after figures of the PROP-3 table, with To Budget for each month whose To Budget changes (PROP-2.6). Each change's figures are in its own row, and To Budget's lines come after every change. A month that doesn't change has no line here. This is how a change to an old month can't quietly lower this month's To Budget. `goal.create` has only after figures, and `rule.create` has none.
  6. The AI's `reason`, inside its own change and before To Budget: under the envelope's or goal's name, or across the card under the figures for a rule, a refused change, or a name column too narrow to hold it. It is in quotes and `text-secondary`, never in a figure column, and shown as we read it and up to 280 characters. Reading it removes invisible characters and turns line breaks and runs of spaces into one space. A longer reason is cut at 280 characters and ends with `…`. The words are never rewritten and never clipped by the layout. A card with any reason says once that the quoted line in each change is the AI app's. VoiceOver says "The AI says" before every reason. With no reason, nothing is shown for that change. A refused card keeps it.
- **PROP-9.5 Under Details.** In this order:
  1. For a categorize, the transaction itself (date, payee, account, amount), and how it counted before when that changes (PROP-9.6).
  2. `To Budget stays the same.` and its variants (PROP-2.8), `This changes a month that's already over.` (PROP-2.7) and `Later months build on this one, so their figures can change too.` (PROP-2.6).
  3. `The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.` (PROP-4.5).
  4. The large change line (PROP-5.5).
  5. For a rule: the whole rule, and how many existing transactions match it.

  Details starts closed for a new person and open for an experienced one. Closed, it shows nothing that changes what approving does: that is all in PROP-9.4.
- **PROP-9.6 How a transaction counts, in plain words.** The card never prints a classification kind. It uses these:

  | Classification (CLS-4) | Said as |
  |---|---|
  | `income` | income |
  | `expense` | spending |
  | `debt_principal` | debt paydown |
  | `savings_contribution` | savings |
  | `internal_transfer`, row 10 (a transfer out of the budget with no envelope) | not counted in spending, debt paydown or savings until it has an envelope |

  The card gives this only when a categorize changes it (PROP-5.4). It gives the new way the transaction counts, and Details gives the old one too. The other `internal_transfer` rows take no envelope or don't change kind when they get one, so no words are needed for them. If a card ever reaches one, it says "a transfer between your own accounts".
- **PROP-9.7 The AI's reason is the AI's.** A figure in `reason` isn't checked. That is why it is quoted, gray, attributed to the AI app, spoken as "The AI says", and kept out of the figure columns. The attribution names the quoted line in each change, not every quoted word on the card: our own lines also quote notes, rule text and names the AI app asked for. `docs/ai/veritas-proposal.md` should ask for one or two plain sentences, with no field names, no ISO dates, no ids and no accounting words the person hasn't used.

### PROP-9 examples (cents, scenario of PROP-6 unless said)

- **SC-1 `budget.move` (E-1).** Facts: 3820, Fun money, Dining, February. The sentence: "Move $38.20 from Fun money to Dining in the February budget." Visible below it: Fun money budgeted 20000 to 16180 and available 12000 to 8180, Dining budgeted 15000 to 18820 and available -3820 to 0, then the AI's reason. To Budget is 27000 before and after, so its line is under Details.
- **SC-2 `budget.move` from To Budget that overbudgets (E-3).** The sentence: "Move $300.00 from To Budget to Dining in the February budget." Visible below it: the warning with 3000 and February 2027, Dining budgeted 15000 to 45000 and available -3820 to 26180, To Budget 27000 to -3000, and the AI's reason. Under Details: the large change reason.
- **SC-3 `budget.set` (E-5).** The sentence: "Raise the February budget for Groceries from $400.00 to $450.00." Visible below it: budgeted 40000 to 45000, available 2000 to 7000, To Budget 27000 to 22000, and the AI's reason.
- **SC-4 `goal.create`.** Target 150000, date 2028-06-01. The sentence: "Add a goal called Japan trip, with a target of $1,500.00 by June 1, 2028." Visible below it: target 150000, 17 months left, and with nothing in the envelope yet a suggested 8824 a month (150000 / 17, rounded up, DEBT-8.1), then the AI's reason. No To Budget figures.
- **SC-5 `goal.update` (E-13).** Only the target changes. The sentence: "Raise the target for Japan trip from $1,500.00 to $1,800.00." The date isn't mentioned. Visible below it: target 150000 to 180000 and the other E-13 figures that exist, then the AI's reason.
- **SC-6 `rule.create`.** The sentence: "Add a rule that puts new transactions in the Groceries envelope when the payee is Corner Market." With 5 conditions where 2 fit, the sentence says there are 3 more. There are no figures, so the AI's reason comes next. Under Details: the whole rule.
- **SC-7 `transaction.categorize` that changes how it counts.** A transfer of -18250 from CHK to the off-budget account Boat Loan on 2027-02-03 has no envelope (CLS-4 row 10). The change puts it in Boat payment, an envelope of kind `debt_principal`. After: `debt_principal`. Facts: 18250 paid, Boat Loan, February 3, Boat payment, counts as debt paydown. The sentence: "Put the $182.50 payment to Boat Loan on February 3 in the Boat payment envelope, so it will count as debt paydown." It never says "Internal transfer to debt paydown". Visible below it: Boat payment's Spent in February, 18250 higher after, and its Available, 18250 lower, then the AI's reason. Under Details: that it wasn't counted before, and the large change reason (PROP-5.4).
- **SC-8 `transaction.categorize` that doesn't.** An uncategorized purchase of -4000 at Corner Market on 2027-02-10 goes in Groceries. It is spending before and after, so the sentence stops at the envelope. Visible below it: Groceries' Spent, 4000 higher after, and its Available, 4000 lower, then the AI's reason.
- **SC-9 A past month (E-7).** Visible: the sentence with January 20, the warning that Dining is overspent by 4000, January Dining's Spent 8000 to 14000 and Available 2000 to -4000, To Budget for February 27000 to 23000, and the AI's reason. January's To Budget stays at 9000, so it has no visible line. Under Details: `This changes a month that's already over.`
- **SC-10 Refused (E-15).** Visible: that the change asked to set Salary's budget to $5,000.00 in February, `Income envelopes don't have a budget, so there's nothing to set.`, and the AI's reason. No other figure.
- **SC-11 What doesn't count as alike.** CHK has two payments of -4000 to Corner Market on 2027-02-10, neither with a note. (a) One is uncategorized and the other is a split parent: the sentence for the first adds nothing. (b) Both are plain, one has been approved into Groceries and the other has no envelope: the approved card doesn't say it is one of 2 alike, and the other card says it has no envelope.
- **SC-12 Payments that would read the same.** A payment of -4000 to Corner Market on 2027-02-10 with no twin adds nothing. With the same payment on a second card account, each sentence names its account. With two on that card, one noted `birthday cake`, one sentence carries the note and the other says there is no note. With a third there, noted `birthday cake` and in Dining, the sentence for the noted one with no envelope says it has none, and the one in Dining is named by the change from Dining. With two there alike in every one of these, each says it is one of 2.
- **SC-13 Lines of a split.** A split of -5000 has two lines of -2500, one noted `milk` and one with no note: the sentences say which. A split of -6000 has two lines of -3000 with no notes, both uncategorized: each says it is one of 2.
- **SC-14 Shared names.** Two goals called Trip in different groups: each sentence, figure and choice names the group. An open and a closed account called Everyday, both checking, are told apart as open and closed. A savings account and a closed checking account called Everyday are told apart by type.

## PROP-10 What someone is told before connecting an AI app (D93)

- **PROP-10.1 When.** Before the connection is first turned on for a budget, from every place that can turn it on (Magic Money and Settings). Nothing can be read until the person agrees. Turning it off and on again asks again. Closing the sheet leaves it off.
- **PROP-10.2 What it can read.** With the default choices, all of this has to be said or be one click away on the same sheet, and the sheet itself has to name balances, transactions and payees:
  - every account's name and balance
  - this month's and last month's envelopes, and To Budget
  - goals, and every missed and upcoming scheduled item: bills, paychecks and other scheduled transactions
  - Net profit for up to six complete months and the current one
  - three months of transactions, with dates, amounts, payees and envelopes
  - amounts are exact, and payees are included. Notes are left out unless the person includes them.
- **PROP-10.3 Where it goes.** What the AI app reads may be sent to the company that runs it, off this Mac. That company's terms decide what happens to it, and Veritas can't take it back. Veritas itself sends nothing over the internet. Both halves are needed: only the second, on its own, would mislead.
- **PROP-10.4 What it can't do.** It can't change the budget. It can send suggestions, and each one waits for the person to approve it.
- **PROP-10.5 What the person controls.** They can hide payees, round amounts, and leave out accounts or envelopes before agreeing. Totals still include what is left out, so a left-out amount can sometimes be worked out from a total. Turning the connection off stops new reading. It doesn't recall what was already read.
- **PROP-10.6 What may not be claimed.** Not "private", "secure", "anonymous" or "stays on your Mac" about anything an AI app reads. Not that the AI's suggestions are advice, or are right. Not that only one named app can read the budget, unless the code enforces it. Not what any AI company does with data.
- **PROP-10.7 The sheet follows the code.** The lists in PROP-10.2 and PROP-10.5 describe `crates/veritas-mcp/src/tools.rs` and the snapshot defaults as of this revision. A change that lets an AI app read more changes this section and the sheet in the same pull request.

## PROP-11 Approving several changes at once (Fred, 2026-12-30; Ryan approved the screen)

Replaces "There is no approve all" in PROP-1.1. There is still no control that approves a whole inbox or a whole reply without the rows in front of the person.

1. **Who may be in a group.** Changes of one reply that are all `budget.set` or `budget.move`, for one month `M`, still waiting. A change joins only when its own card, computed alone against the budget as it is, has: no refusal, no name to choose, no PROP-3.4 warning, no moved figure (PROP-4.3), no large-change line (PROP-5) and can be approved.
2. **One change per envelope.** Taken in the reply's order, a change whose envelope is already in the group stays a card of its own. So each envelope row belongs to exactly one change, and its box, figures and reason go with it.
3. **Two or more.** A group has at least two members. Each month has its own group.
4. **What each row shows.** The envelope's Budgeted and Available, before and after, as that change makes them. A move's two rows share one box. Unticking does not alter any row's figures, because no other member touches that envelope.
5. **To Budget** is the core's read with the **ticked** changes applied, in the reply's order, to a scratch copy (PROP-2.1). The core computes it again for every change of the ticks. Swift never adds or subtracts. It is shown for `M`, and for this month too when `M` is earlier (PROP-2.6), only when it differs from before. When it does not, "To Budget stays the same." is under Details.
6. **Warnings for the set.** Members are clean alone, but together can take To Budget below zero. Then this line is shown above the buttons, once for each month it is true of: `The checked changes leave To Budget {amount} below zero in {month}, so more is budgeted than you have.` It does not block.
7. **Details** holds, once for the group: the past-month and later-months lines, and for each change without an amount `expect`, PROP-4.5's line with its envelopes named: `The AI app didn't say which amounts it saw for {names}, so we couldn't check whether they've changed since.` Each change's sentence comes first.
8. **Title.** "{n} budget changes for {month}", written by the core; `n` counts members. The button names the number ticked. A move counts as one.
9. **The reason** sits in its change's own row, shown as the AI app's words and not ours (PROP-9.4.6, 9.7), and never in a figure column.
10. **Approving.** The click sends the ticked change ids and the group's fingerprint. The core rebuilds the group first. If a ticked change is no longer a member, or any figure, warning or To Budget differs, **nothing is applied**, the group refreshes and says: `These figures changed after you opened this card, so we didn't approve any of them. If they still look right, approve them again.` There is no "Approve Anyway" for a group: a change whose figures moved leaves the group and becomes its own card.
11. **All or nothing.** The ticked changes run in order through the normal commands, each planned on the result of the one before, and are written in one transaction. If any fails, none is written and no decision is recorded.
12. **One undo step,** "Approve Suggestions", or "Approve Suggestion" when only one is ticked. Undo puts every figure back to what it was before the group and every change back to waiting. The D87 snapshot is taken before the first apply from the reply, as now.
13. **Unticked changes keep waiting,** with no decision recorded. Cards are recomputed afterwards (PROP-2.5). One left alone is a single card. One may now show a moved figure.
14. **Dismiss** on a group dismisses the ticked changes, in one undo step. With nothing ticked, both buttons are off.
15. **Ticks** start on, are not stored in the file, and survive a refresh while the screen stays open.

**What makes this consent (with PROP-10.4).** Every change the button applies is on screen with its envelope and its before and after, without opening anything. The button says how many. The title says the month. A move reads as one box over its two envelopes. PROP-9.1's sentence for each change is its row's accessibility description and is under Details. PROP-10.4 still holds: the AI app cannot change the budget, and nothing changes until the person approves.

### Examples (cents, `M` = this month, To Budget 31200, budgetIncome 500000, so large from 25000)

Changes: A set Groceries 40000 → 45000. B move 4000 Dining → Fun money. C set Gifts 5000 → 11000.

| # | Case | Expected |
|---|---|---|
| G-1 | all ticked | To Budget 31200 → **20200**, "Approve 3" |
| G-2 | C unticked | To Budget 31200 → **26200**. C's row still shows 5000 → 11000. After approving, C is a single card with To Budget 26200 → 20200 |
| G-3 | only B ticked | no To Budget row |
| G-4 | a fourth change sets Groceries to 47000 | it stays a card of its own |
| G-5 | a change of 25000 | own card (large) |
| G-6 | To Budget 10000, two sets that each add 6000 | each is clean alone and both join. Together To Budget 10000 → **-2000**, with rule 6's line, button on |
| G-7 | Gifts budgeted by hand before the click | nothing applied, group refreshed |
| G-8 | Undo after G-1 | the three cells are 40000, Dining and Fun as before, 5000; To Budget 31200; all three waiting |

## PROP-7 What the code owes

- Groups, the checked set's To Budget and the all-or-nothing approve of PROP-11, pinned by tests (G-1 to G-8).
- Schema and Rust types for the `expect` keys of PROP-4.1, and `{ "toBudget": true }` for a move end (PROP-3.3).
- The fixed strings of PROP-2 to PROP-5, pinned by tests, one per id.
- One sentence per change from the card read (PROP-9.1), pinned by SC-1 to SC-14, and the visible and Details parts returned as separate fields so Swift doesn't sort them.
- The consent step of PROP-10 in front of every control that turns the connection on.
- The prompt line of PROP-4.4, and the `reason` guidance of PROP-9.7, in `docs/ai/veritas-proposal.md` and the skill file.
- A bridge that treats a left-out id or name as unknown (SNAP-0.8.5).
- The refusals of PROP-3.7, PROP-3.8, PROP-3.9 and PROP-4.1.1, pinned by tests (E-15 to E-20), and the month-naming warning of PROP-3.4 with E-14. The card's planner makes the PROP-3.9 check that the bus makes at Approve, from one function, so the two cannot differ.

## PROP-8 Decisions

Items 1 to 4 were the most conservative reading the specs support. Ryan decided each of them on 2026-12-17, as written.

1. **Decided 2026-12-17 (Ryan). Large threshold (PROP-5.2):** 5% of the month's budget income, and every change when there is no income base. A UX call by nature. Tell me a different number and nothing else changes.
2. **Decided 2026-12-17 (Ryan). Warnings do not block (PROP-3.4):** a move that leaves an envelope overspent or To Budget negative is shown and allowed. The alternative is to refuse it.
3. **Decided 2026-12-17 (Ryan). Amount `expect` is omitted, never rounded (PROP-4.4).**
4. **Decided 2026-12-17 (Ryan). A card is recomputed at the click and a changed figure needs a second click (PROP-2.5).** This adds a click only when something moved under the user.
5. **Ruled 2026-12-17 (Fred, for Ryan to confirm). A categorize aimed at a row in an account outside the budget is refused on the card (PROP-3.9).** The alternative was to keep approving it with no effect, with the card printing the figures as read. That is honest only if the card says nothing happens, and a card that says nothing while a decision is recorded as Approved misleads. The result is unchanged either way: Actual clears the category and so does Veritas.
6. **Decided 2026-12-26 (Ryan). The sentence comes first, with the before and after figures and the AI's reason visible below it (PROP-9.4).** Everything else is under Details, the large change line included (PROP-9.5). Fred keeps refusals, stale figures and warnings visible too, because someone could regret not seeing them. D93 says the same.
7. **Open (for Ryan). Two accounts that share a name, a type and a state.** Closing and reopening can leave them that way. PROP-9.2.8 has nothing left to tell them apart, so two rules on the two accounts read the same. A categorize card moves the same envelope figures whichever of the two accounts holds the transaction. Options: (a) add the account's place among them in the sidebar, such as the second of 2; (b) leave it, and the person renames one. Fred recommends (a) if it is cheap, and (b) is acceptable because it moves no money.
