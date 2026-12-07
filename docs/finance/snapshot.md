# Snapshot export (D87 Decision 1, `veritas.snapshot/1`)

Status: decided. Ryan answered every question in SNAP-9 on 2026-12-06. Owner: Fred. Builds on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-8), forecasting.md (FC-n), assistant.md (AI-7, AI-9, AI-10.1) and valuations.md (VAL-5.3). Amounts are stored integers with 2 implied decimals in every currency, called cents here (CLS-12.15). Examples are made up and written in cents unless they say otherwise. Section numbers follow the order of D87's Phase 1 questions: SNAP-1 accounts, SNAP-2 budget months, SNAP-3 goals, SNAP-4 bills, SNAP-5 Net Profit, SNAP-6 transactions, SNAP-7 rounding, SNAP-8 the conventions block.

## SNAP-0 General rules

- **SNAP-0.1 One today.** The snapshot takes one civil date, `asOfDate` (the local date, as every other read takes `today`), and passes it to every read. The `asOf` timestamp in the header is for people and decides nothing. The current month `M`, the 60-day window, the six months and the default transaction range all come from `asOfDate`.
- **SNAP-0.2 No new figures.** Every amount is a figure a core read returned. The builder may only: choose which figures to show, carry ids and names, negate a figure where this file says so (SNAP-2.2), round for redaction (SNAP-7), and count rows. It adds, subtracts, averages and divides nothing. If a figure someone wants does not exist in a core read, the read gets the figure first and this file gets a section for it.
- **SNAP-0.3 Amount text.** In exact mode an amount is the stored integer divided by 100, written with 2 decimals in every currency, ASCII `-` for a negative, no currency symbol, no thousands separator, no parentheses (CLS-12.3's export rule: text exports show 2 decimals and never round). JSON and Markdown print the same string. The currency code is in the header. Rounded mode is SNAP-7.
- **SNAP-0.4 One sign per section.** The sign is the source read's, and each section names it. No section flips another section's sign.

  | Section | Sign |
  |---|---|
  | Accounts: `balance` | Actual's: money owed is negative (ST-9.6). `liabilities` is a positive magnitude (ST-10.6) |
  | Budget: envelope `activity`, group and month `activity` | Actual's: money out negative, refunds and money received positive (AI-7.2) |
  | Budget: `budgeted` (envelope, group, month) | Positive. The month's figure is the sheet's `total-budgeted` negated once (SNAP-2.2) |
  | Budget: `overspentLastMonth` | Zero or negative, as the sheet has it |
  | Bills | Actual's: a bill is negative, income is positive |
  | Net Profit lines | Positive magnitudes as CLS-6 defines them (SNAP-5.4) |
  | Transactions | Actual's: money out negative |

- **SNAP-0.5 Names.** A category, group or account name is carried raw, with its flags as fields (`hidden` on every group and envelope, `archived` and `closedGoal` on an envelope when true, `deleted` on an account; the budget read never returns a deleted category), so a proposal can match it (D87, AI-3.6). Markdown prints the ST-10.3 label built by the same function the reports use.
- **SNAP-0.6 Absent is not zero.** A figure the core does not return (a month before the budget began, a goal with no date, a bill with a varying amount) is absent or `null`, never `0`.
- **SNAP-0.7 Header.** The currency code, `asOf`, `asOfDate`, the redaction settings used, and the CLS-12.20 notice verbatim when `old_scale_notice` is set (amounts that may read 100 times too small would mislead any reader). Then the conventions block (SNAP-8).
- **SNAP-0.8 Leaving something out.** Phase 1 offers one leave-out: the whole transaction list. Leaving out accounts or categories is not in Phase 1, and the rest of this item is the rule for when that option ships. Leaving out an account, a category or the transaction list removes its lines and nothing else. Totals that the core computed still include it, and the header says so (SNAP-8, line X-4). A total is never recomputed without the item, because that would be a new figure (SNAP-0.2). Ryan decided on 2026-12-06 not to omit those totals (SNAP-9, D-1).
- **SNAP-0.9 Hide payees.** The pseudonym map covers every field that carries a payee: transactions, split lines and bills (a bill is then shown by its pseudonym and id, and its own name is dropped, because a schedule's name is usually the merchant). A transfer's counterpart is one of the user's accounts, not a payee, and keeps its account name.

## SNAP-1 Accounts

- **SNAP-1.1 Source.** `balanceSheet(asOf: asOfDate)` supplies every balance and the totals (ST-2, ST-3). `AccountList` and the ST-11 `accountType` supply names, group and type. The snapshot does not use `AccountDetail.cleared`, `uncleared` or `total`, for three reasons that each change a number: `accounts::balances` takes no date, so it counts rows dated after `asOfDate` where ST-9.6 says "as of today"; `AccountList` drops deleted accounts, which ST-2 keeps in net worth when they have live rows; and a D88 valuation row is a derived row that joins after the view (VAL-3), so it is in the sheet's balance and not in `accounts::balances`. `net_worth_by_month` is not the source either: its current-month point is the end of the month, so it includes rows dated after `asOfDate`.
- **SNAP-1.2 Which accounts.** As the balance sheet lists them (ST-2): every open account, on or off budget, including at zero; a closed or deleted account only when its balance on `asOfDate` is not zero (history is sacred, R-REP-3); a deleted account with live rows is listed and labelled `deleted`. A closed account with zero is omitted.
- **SNAP-1.3 Fields per account.** `id`, `name`, `type` (ST-11.1 code: `cash`, `credit`, `investmentOrOtherAsset`, `loan`), `label` when the user set one (ST-11.10, a name only), `balance`, `closed`, `deleted`, and, once the D88 valuation source exists, `valueUpdatedOn` for an account with valuations (the date VAL-5.3 prints as "Updated {date}", so a stated value is not read as a live balance). `valueUpdatedOn` is deferred: Phase 1 does not carry it and no test may require it. Until it ships, the snapshot cannot tell a reader that a balance is a stated value and not a live one. There is no separate on-budget field: the type already says it (ST-11.1), and two fields could disagree. There are no cleared and uncleared fields.
- **SNAP-1.4 Sign.** `balance` is signed as stored: a card or loan owing money is negative. The sheet returns what a liability owes as a positive number, so the builder negates it once, in one place, and a test pins it.
- **SNAP-1.5 Totals.** `assets`, `liabilities` (positive magnitude, ST-10.6) and `netWorth`, copied from the same sheet. Two checks hold in exact mode when nothing is left out: `assets - liabilities = netWorth`, and the sum of every listed `balance` = `netWorth` (ST-2: net worth is the sum of all balances). A failure is a defect, never a rounding gap, and nothing is added to close it.
- **SNAP-1.6 Not listed.** A deleted account's balance counts but the register does not list its rows (the register's scope drops deleted accounts). When such an account is listed, line X-9 says so.

Worked examples (master scenario, CLS-8, `asOfDate` 2027-01-31):

| Account | Type | `balance` |
|---|---|---|
| CHK | cash | 388800 |
| VISA | credit | -7500 |
| SAV | investmentOrOtherAsset | 520000 |
| LOAN | loan | -948000 |
| BRK | investmentOrOtherAsset | 1015000 |
| CAR | investmentOrOtherAsset | 50000 |
| CD | investmentOrOtherAsset | 100000 |

- **A-1** `assets` 2073800, `liabilities` 955500, `netWorth` 1118300. 2073800 - 955500 = 1118300 and the seven balances sum to 1118300 (ST-5).
- **A-2 Closed with a balance.** SAV closed with 20000 left is listed with `closed` true and counts (ST-7 S-1). A closed account at 0 is not listed.
- **A-3 Deleted with rows.** BRK deleted with 15000 live is listed with `deleted` true and counts (ST-7 S-13). `netWorth` still equals the sum.
- **A-4 Row dated after `asOfDate`.** CHK has a row of -3000 dated 2027-02-03. On 2027-01-31 it is not in CHK's `balance`, whereas `AccountDetail.total` would include it.
- **A-5 Overpaid card.** VISA at +2000 is type `credit` and `balance` 2000 (ST-9 G-3). The type does not change with the sign.

## SNAP-2 Budget months

- **SNAP-2.1 Source and months.** `budgetMonth(month, today: asOfDate)` for `M` (the month of `asOfDate`) and for `M - 1`. A section carries the `month` field the read returned, never the month asked for. `M - 1` is left out when it is before `firstMonth`, and the clamped sheet is never used for it (AI-10.1). A month the sheet clamps (a `M` beyond `lastMonth`) is carried under the month it really is.
- **SNAP-2.2 Month lines.** `toBudget`, `budgetIncome` (`BudgetMonth.income`), `fromLastMonth`, `overspentLastMonth`, `budgeted`, `forNextMonth`, `activity` (`BudgetMonth.spent`, expense groups only), `available`. `BudgetMonth.budgeted` is `-sum(expense group budgeted)` (`envelope/month.rs:118`, actual-format section 5.6), so the snapshot shows it negated once as a positive figure. The sheet's identity then reads, and a test asserts it for both months:

  `toBudget = budgetIncome + fromLastMonth + overspentLastMonth - budgeted - forNextMonth`

- **SNAP-2.3 Name.** The field is `activity`, never `spent` or `spending` (AI-7.3, as the assistant does). Envelope activity includes the principal child of a loan payment and categorized transfers to savings (CLS-9), which Net Profit does not call spending (CLS-2). D87's text "budgeted, spent, available" is superseded by this item.
- **SNAP-2.4 Groups and envelopes.** An expense group carries `budgeted`, `activity`, `available` and its envelopes. An envelope carries `id`, `name`, `kind` (CLS-3.1: `expense`, `debt_principal`, `savings`), `budgeted`, `activity`, `available`, `rollover` (`EnvelopeRow.carryover`) and its flags. Markdown shows a kind other than `expense` as "debt principal (not spending)" or "savings (not spending)".
- **SNAP-2.5 Income groups.** A group with `isIncome` carries `received` (its `spent` figure, positive) per envelope and for the group, and no `budgeted` or `available` (neither is a budget figure for income). Only the first income group feeds `budgetIncome` (CLS-9), so a second income group's `received` does not feed To Budget. Markdown heads these rows "Received (money in)".
- **SNAP-2.6 Which envelopes.** Every non-hidden envelope is listed, zeros included, because ids are the AI's only vocabulary for a proposal (D87). A hidden group or envelope is listed when any of its `budgeted`, `activity` or `available` is not zero in either listed month, and left out when all are zero in both. A hidden envelope with a balance is never dropped, because group totals must tie to the rows (CLS-9: hidden categories count fully) and history is sacred.
- **SNAP-2.7 Notes.** Envelope, group and month notes are not carried in Phase 1. If they are added, they are notes and are hidden when notes are hidden.

Worked examples (cents):

- **B-1 The identity.** `budgetIncome` 500000, `fromLastMonth` 0, `overspentLastMonth` -3000, `budgeted` 450000 (sheet: -450000), `forNextMonth` 20000. `toBudget` = 500000 + 0 - 3000 - 450000 - 20000 = **27000**.
- **B-2 Negative leftover, rollover off.** Dining available -2000 in `M - 1`, `rollover` false. It does not carry: `M`'s `overspentLastMonth` includes -2000 and Dining starts `M` from 0 (actual-format section 5.6). With `rollover` true it carries as -2000 and adds nothing to `overspentLastMonth`.
- **B-3 Loan principal envelope.** Loan principal budgeted 32000, `activity` -32000, `available` 0, `kind` `debt_principal`. In the same month Net Profit has `debtPaydown` 32000 and no Expenses from it (CLS-9). Neither figure is wrong, and `kind` is how the reader tells.
- **B-4 Budget income is not Net Profit income.** A new on-budget account with a categorized starting balance of 50000 plus a paycheck of 300000: `budgetIncome` 350000, Net Profit `income` 300000 (CLS-8 C-3). Both stand.
- **B-5 Hidden with a balance.** Old Gym is hidden, budgeted 0, `activity` -3000, `available` -3000 in `M`: listed with `hidden` true. Hidden and all zeros in both months: not listed.
- **B-6 Zero-history category.** A category created this month: listed in `M` with 0, 0, 0 if non-hidden. In `M - 1` it appears only if the sheet returns it. No figure is invented.
- **B-7 First month.** `asOfDate` in the budget's first month: `M - 1` is absent, not an all-zero month.

## SNAP-3 Goals

- **SNAP-3.1 Source.** The goals read (`GoalSummary`), one line per goal.
- **SNAP-3.2 Which goals.** Active, Reached, Reached → Spent and Closed. A closed goal is identity only: its category still appears in transactions and reports, labelled "closed goal" (ST-10.3, GOAL-5), and without its line a reader sees spending in a category it cannot explain. A closed goal carries `id`, `categoryId`, `name`, `target`, `state`, `reachedMonth` and `closedMonth`, and no balance, percent, suggestion or pace (DEBT-8: a closed goal shows no progress).
- **SNAP-3.3 Fields for the other states.** Always: `id`, `categoryId`, `name`, `target`, `state`. Then `available` (the envelope's balance this month, DEBT-8 "Available now", it can be negative), `targetDate` when set, and `progressPercent`. For an Active goal with a target date also `suggestedMonthly` (DEBT-8.1, in cents, not rounded), `monthsLeft` (this month counted, DEBT-8 "Months left") and `pace`. A Reached goal and a Reached → Spent goal carry no `suggestedMonthly`, `monthsLeft` or `pace` (DEBT-8.2, GOAL-10).
- **SNAP-3.4 Left out.** `progressAmount` (for Reached → Spent it is the target, not what the envelope holds, so a reader would think the money is still there), `spent` (a Net Profit figure under another name), `tone`, `icon`, `color`, `laterBudget`, `newActivity`, `neededMonthly` (equals `suggestedMonthly`).
- **SNAP-3.5 `progressPercent`.** The core's integer, never recomputed and never rounded by redaction (SNAP-7.4). It is 100 only for Reached and Reached → Spent, and held at 99 or less for Active (DEBT-8 Progress). A Reached → Spent goal therefore shows 100 with `available` below `target`: `state` decides what it means, and line C-19 says so.
- **SNAP-3.6 Pace is a projection.** `pace` carries `state` only: `onTrack`, `behind`, `noHistory`, `notAdding` (FC-6). The ETA month is left out until the core exposes FC-6's optimistic to pessimistic range, because one month with no range is false precision (forecasts show a range). Line C-20 states the method.
- **SNAP-3.7 State words.** Markdown prints Active, Reached, Reached → Spent, Closed (DEBT-8.2).

Worked examples (cents):

- **G-1 Active.** Target 150000, `available` 30000: `progressPercent` 20.
- **G-2 Suggestion.** Target 100000, `monthsLeft` 3, `available` 0: `suggestedMonthly` **33334** (DEBT-8.1 G-2, not rounded to a whole dollar).
- **G-3 Reached → Spent.** Target 85000, 40000 spent after reaching it, `available` 45000: `state` `reachedSpent`, `progressPercent` 100, `available` 45000, no suggestion, no months left, no pace.
- **G-4 Target met, not yet marked.** Target 85000, `available` 85000, still Active: `progressPercent` 99 (DEBT-8 Progress).
- **G-5 Closed.** "Old gym" closed 2027-03: `state` `closed`, `closedMonth` 2027-03, no `available`.
- **G-6 No target date.** Active, `targetDate` absent: no `suggestedMonthly`, `monthsLeft` or `pace`, and not `0` (SNAP-0.6).

## SNAP-4 Bills for the next 60 days

- **SNAP-4.1 Source.** `upcoming(days: 60, today: asOfDate)`. Dated occurrences from `asOfDate` through `asOfDate + 60` days, inclusive, are `due` (dated `asOfDate`) or `upcoming` (later). A test pins the last day: a bill on `asOfDate + 60` is in, one on `+ 61` is out.
- **SNAP-4.2 Missed are in, and collapsed.** An unpaid occurrence dated before `asOfDate` is real money still owed, so it is shown, in its own list headed "Missed (dated before today, not paid)". A schedule left active after the real bill ended can return one `missed` occurrence for every period since its stored date (a weekly bill, two years back, is about 104), so the list holds one line per bill: `billId`, its oldest missed date, `missedCount` and the amount of one occurrence. No total is printed, because count times amount is a new figure (SNAP-0.2).
- **SNAP-4.3 Sign.** Actual's: a bill is negative, income is positive. `isIncome` becomes a `direction` of `out` or `in`. A scheduled deposit is not Net Profit income (CLS-2: only classified rows are), and line C-21 says what a bill means once it posts.
- **SNAP-4.4 Amounts that vary.** `amountKind` (`exact`, `about`, `between`) is always carried. `amount` is what `scheduled_amount` returns and is `null` when it returns none. The builder never substitutes the forecast's median or midpoint (FC-2), because those are estimates that belong to the forecast.
- **SNAP-4.5 Moving money is not a bill.** A bill whose payee is a transfer to one of the user's accounts carries `transfersTo` with that account's id, name and ST-11 type (read from the payee's `transfer_acct`, so no new classification). A payment into a `credit` account is moving money (CLS-4 row 4). A payment into a `loan` account is interest, escrow and fees (expenses) plus principal (not spending) (DEBT-1, FIN-3), and the bill's single amount is the whole payment. Without this field an outside reader treats a 220000 mortgage payment as 220000 of spending.
- **SNAP-4.6 Fields.** `billId`, `name` (dropped when payees are hidden), `payee` (id plus name, or the pseudonym when payees are hidden), `date`, `status` (`missed`, `due`, `upcoming`), `amount`, `amountKind`, `direction`, `account` (id and name), `autoPost`, `transfersTo` when set. Hide payees: SNAP-0.9.

Worked examples (cents):

- **L-1 Window.** `asOfDate` 2027-02-14, a weekly bill of -2500 whose stored next date is 2027-01-03. Missed: one line, oldest 2027-01-03, `missedCount` 6 (Jan 3, 10, 17, 24, 31, Feb 7), amount -2500. Due: 2027-02-14. Upcoming: Feb 21, Feb 28, Mar 7, 14, 21, 28, Apr 4 and Apr 11, which is 8. Apr 18 is past `asOfDate + 60` (2027-04-15) and is out.
- **L-2 Card autopay.** -10000 to VISA, `transfersTo` type `credit`: moving money, not spending.
- **L-3 Mortgage.** -220000 to a `loan` account: the whole payment leaves the account, and only the interest, escrow and fees part is spending (FC-2: 150000 interest and 50000 escrow make 200000 of expense and 20000 of principal).
- **L-4 Varying amount.** A Between bill: `amountKind` `between`, `amount` `null`.
- **L-5 Income schedule.** +300000, `direction` `in`, `upcoming`.

## SNAP-5 Net Profit, last 6 months

- **SNAP-5.1 Source.** `net_profit_by_month` over the ST-1 report (CLS-6). The builder takes the six months before `M` as the six complete columns, and `M` itself as a seventh, marked `partial`.
- **SNAP-5.2 Which months.** The 6 complete calendar months before `M`, labelled with their month names, and the current month `M` as a separate column with `partial: true`, headed "{Month} (current month, not complete)". `M`'s column is the whole month as the Net Profit screen shows it, rows dated after `asOfDate` included (AI-6.3), so it is not "to date" and is never compared with a full month. A month before the budget's `firstMonth` is left out, never sent as zeros (AI-10.1).
- **SNAP-5.3 Lines.** All seven, in every column, zeros included: `income`, `expenses`, `netProfit`, `debtPaydown`, `savings`, `netCashFlow`, `unreviewed`. Markdown labels them with ST-10.1's names and AI-9's notes: "Debt paydown (not spending)", "Savings (not spending)", "Unreviewed transfers (not in Net cash flow)".
- **SNAP-5.4 Sign.** The report's, unflipped: every line is a positive magnitude (CLS-6). `expenses` below zero means refunds beat spending and stays negative (ST-1.2). `savings` below zero means more was withdrawn than saved, and `debtPaydown` below zero means more was borrowed than paid down (AI-5.3). `unreviewed` is positive when money left. `netProfit` and `netCashFlow` can be negative. Line C-2 says all of this.
- **SNAP-5.5 No totals or averages.** No six-month total, average or median, and no per-category breakdown. An average divides, so it would need a rounding rule and a place for the leftover cent (AI-10.5), and SNAP-0.2 forbids new figures. If it is wanted later, it is specified first.
- **SNAP-5.6 Nothing else.** Asset value updates, starting balances and reconciliation adjustments are in no column (CLS-2, VAL-5.1), and line C-4 says net worth can move without them.

Worked examples (cents):

| Column | income | expenses | netProfit | debtPaydown | savings | netCashFlow | unreviewed |
|---|---|---|---|---|---|---|---|
| 2027-01 (CLS-8) | 300000 | 65500 | 234500 | 32000 | 20000 | 182500 | 0 |
| 2027-02 (CLS-8) | 300000 | 2500 | 297500 | 0 | 0 | 297500 | 0 |

- **N-1 Window.** `asOfDate` 2027-03-15 and `firstMonth` 2027-01: two complete columns (January, February) and a partial March. Not six, and no zero months before January.
- **N-2 Refund across a boundary.** March purchase 10000, April refund of 10000, nothing else in April: April `expenses` **-10000**, `income` 0, `netProfit` 10000 (CLS-8 C-1). The refund is not income.
- **N-3 Unreviewed.** Income 100000, Groceries 20000, and CHK to BRK -10000 with no category: `income` 100000, `expenses` 20000, `netProfit` 80000, `netCashFlow` 80000, `unreviewed` 10000 (ST-7 S-7).
- **N-4 Off-budget revaluation.** BRK +15000 in January: no column changes (ST-7 S-2), and the Accounts section's `balance` for BRK does.
- **N-5 Check.** `netCashFlow` = `netProfit` - `debtPaydown` - `savings` in every column: January 234500 - 32000 - 20000 = 182500.

## SNAP-6 Transactions

- **SNAP-6.1 Source.** `register_page` over scope All, sorted by date newest first, then joined by id to the classification (CLS-7) for each row's `kind`, `leg` and flags. The builder decides no kind. A row listed without its `kind` would let the reader decide what counts as spending, which is the failure CLS-7 names.
- **SNAP-6.2 Range.** Default: the first day of the month two months before `M` through `asOfDate`. The range is a whole number of months from 1 to 24 (default 3, D-2), counting the current month as 1. A range the user picks is carried as picked. The header prints both dates. Rows dated after `to` are not in.
- **SNAP-6.3 The cap and which rows win.** At most 2000 register rows (a split is one row, its lines are not counted). The newest rows win: take the first 2000 in register order. When more rows match, the output carries `truncated: true`, `totalMatching` (the register page's `total` for the requested range), `included`, `requestedFrom` and `effectiveFrom`. A cut never leaves a day half in: if rows of the oldest included date were cut, every included row of that date is dropped too and `effectiveFrom` is the next day, so every date from `effectiveFrom` to `to` has all of its rows. If one day alone holds more than 2000 rows, keep the 2000 and set `partialDay` to that date. Markdown says so in line X-5.
- **SNAP-6.4 Fields per row.** `id`, `date`, `account` (id and name), `amount`, `payee` (id and name, or the pseudonym), `category` (id and name) or `null`, `kind`, `leg` (`primary` or `mirror`), `flags`, `notes` unless hidden. For an adjustment, its source (`reconciliation` or `offbudget_revaluation`) so a value update is not read as income or spending (VAL-3.9).
- **SNAP-6.5 Transfers.** Carried as stored, with `transferTo` (account id and name) and the row's `kind` (`internal_transfer`, `debt_principal`, `savings_contribution` and so on). Both legs are listed, each in its own account's rows. A mirror leg repeats the other side and is skipped by every flow total (CLS-1), so it is marked `leg: mirror`. Line C-11 tells the reader.
- **SNAP-6.6 Splits.** The parent is listed with its `amount` and `lines`, and has no `kind` (CLS-4 row 1). Each line carries `amount`, `category`, `kind`, `leg`, `flags` and `transferTo` when it is a transfer. The lines sum to the parent. A parent whose lines do not (`split_difference`) carries that figure. Line C-10 tells the reader to count the lines, never both.
- **SNAP-6.7 Unreviewed and uncategorized.** Carried as they are: `category` `null`, `kind` from the classification, flags verbatim (`needs_review`, `misfiled`, `kind_conflict`, `unpaired`). An uncategorized row on a budget account that is not a transfer is kind `expense` even when its amount is positive (CLS-4 row 15), and the builder never reads it as income. Nothing is hidden or sorted differently because it is unreviewed.
- **SNAP-6.8 Tags.** Left out, with notes: they are the user's free text.

Worked examples (cents):

- **T-1 Split loan payment** (CLS-8 T5). Parent CHK -40000, no kind. Lines: -32000 `debt_principal` (`transferTo` LOAN), -8000 `expense`. LOAN lists T5m +32000, `kind` `debt_principal`, `leg` `mirror`. Lines sum to -40000.
- **T-2 Card payment** (CLS-8 T13). CHK -10000 and VISA +10000, both `internal_transfer`, both primary. They net to zero, and neither is spending.
- **T-3 Uncategorized transfer.** CHK -10000 to BRK, no category: `kind` `internal_transfer`, flag `needs_review` (CLS-8 C-6).
- **T-4 Cap.** 2003 rows match. The 2000th is dated 2027-01-12, and 3 more rows of 2027-01-12 are cut. 4 included rows are of that date, so all 4 are dropped: `included` 1996, `totalMatching` 2003, `truncated` true, `effectiveFrom` 2027-01-13.
- **T-5 Uncategorized positive.** CHK +4000, no category, no transfer: `kind` `expense`, flag `needs_review`, `category` `null` (CLS-8 C-5).
- **T-6 Under the cap.** 1500 rows match: all listed, `truncated` false, `totalMatching` 1500, no `effectiveFrom` line.

## SNAP-7 Round amounts

- **SNAP-7.1 Modes.** Exact (default), nearest 10, nearest 100, in the budget's currency's whole units. The step in stored units is 1000 or 10000 (CLS-12.4: whole units are multiples of 100 stored units). "Percentages only" is not in Phase 1 (SNAP-9, D-3).
- **SNAP-7.2 Rule.** `rounded = sign(x) * ((|x| + step / 2) div step) * step`, integer arithmetic with an i128 intermediate, ties away from zero. This is the display rule of CLS-12.18 rule 2 and CLS-12.3, not rule 7 (which is about tones). A result of 0 has no sign: it prints `0`, never `-0` and never `-0.00` (CLS-12.18 rule 2). A result that does not fit in i64 is an error, never a clamp or a wrap (checked arithmetic, CLS-12.5).
- **SNAP-7.3 Each figure on its own.** Every amount is rounded once, from the exact figure the core returned, at render time. Nothing is computed from a rounded figure, so rounded parts may not add up to the rounded total and the identities of SNAP-1.5 and SNAP-2.2 hold only approximately. No leftover is placed anywhere, because nothing is allocated. The header says so once (line X-1), not on each number.
- **SNAP-7.4 What is rounded.** Every amount in every section: balances and totals, budget figures, goal `target`, `available` and `suggestedMonthly`, bill amounts, Net Profit lines, transaction and split-line amounts. Never rounded: dates, ids, counts, months, `monthsLeft`, `missedCount`, and `progressPercent` (a whole number of percent, not an amount).
- **SNAP-7.5 Text.** A rounded amount prints as whole units with no decimals (`-80`, `0`, `1200`), so it cannot be mistaken for an exact one. JSON uses the same string. The settings block records `{"rounding": "nearest", "unit": 10}` or `100`.
- **SNAP-7.6 Pointer.** CLS-12.18 gets item 9 pointing here, so every rounding rule is findable from one place.

Worked examples (cents). Step 1000 (nearest 10 units) unless noted:

| Exact | Nearest 10 (step 1000) | Nearest 100 (step 10000) |
|---|---|---|
| 499 | 0 (`0`) | 0 (`0`) |
| 500 | 1000 (`10`) | 0 (`0`) |
| 1500 | 2000 (`20`) | 0 (`0`) |
| -499 | 0 (`0`) | 0 (`0`) |
| -500 | -1000 (`-10`) | 0 (`0`) |
| -7500 | -8000 (`-80`) | -10000 (`-100`) |
| 4999 | 5000 (`50`) | 0 (`0`) |
| 5000 | 5000 (`50`) | 10000 (`100`) |
| -5000 | -5000 (`-50`) | -10000 (`-100`) |
| 388800 | 389000 (`3890`) | 390000 (`3900`) |

- **R-1 Parts and total.** Two balances of 1500 and 1500 total 3000. Rounded to 10: 2000 and 2000, total 3000, so the parts show `20` and `20` beside a total of `30`. That is expected, and X-1 says so.
- **R-2 Not recomputed.** `netWorth` is rounded from the sheet's exact 1118300 to 1118000, not computed as rounded assets minus rounded liabilities.
- **R-3 Percent.** `progressPercent` 20 stays 20 in every mode.

## SNAP-8 The conventions block

A fixed block at the top of the Markdown and in `conventions` in the JSON, as one array of strings. `{code}` is the currency code and `{asOf}` the header's timestamp. Lines are plain statements. Each line has the spec it must stay true to. A change to one of those specs is a change to its line, and a test pins each line against its id. The conditional lines (X) appear only when their setting is on.

| Id | Line | Must stay true to |
|---|---|---|
| C-1 | Amounts are in {code}. In accounts, bills, budget activity and transactions, a negative amount is money out and a positive amount is money in. | CLS conventions, SNAP-0.4 |
| C-2 | In Net Profit, Expenses, Debt paydown, Savings and Unreviewed transfers are shown as positive amounts when money went out. Net Profit and Net cash flow can be negative. A negative Expenses line means refunds were larger than spending. A negative Savings line means more was withdrawn than saved. A negative Debt paydown line means more was borrowed than paid down. | CLS-6, ST-1.2, SNAP-5.4 |
| C-3 | A negative account balance is money owed. Liabilities is shown as a positive number. Net worth is Assets minus Liabilities. | ST-2, ST-10.6, SNAP-1.5 |
| C-4 | Net worth can change without Net Profit changing: asset value updates, starting balances and reconciliation adjustments are not in Net Profit. | CLS-2, ST-4, VAL-5.1 |
| C-5 | Net Profit is Income minus Expenses. Expenses include interest, fees and escrow, and refunds reduce them. Debt paydown (loan principal) and Savings are not Expenses and are not spending. | CLS-2, CLS-6, ST-1 |
| C-6 | Net cash flow is Net Profit minus Debt paydown minus Savings. | CLS-6 |
| C-7 | Unreviewed transfers is money moved between a budget account and an account outside the budget with no category, or a transfer whose other side is missing. Positive means money left, negative means money came in. It is not in Net cash flow. | CLS-6, ST-10.2 |
| C-8 | Moving money between the user's own accounts is not spending. A card purchase is spending on the day it is made, and paying the card bill is moving money. | CLS-4 rows 4 and 5, CLS-8 |
| C-9 | Each transaction has a kind: income, expense, internal_transfer, debt_principal, savings_contribution, starting_balance or adjustment. Only income and expense count in Net Profit. Use the kind, not the category name, to decide what is spending. | CLS-2, ST-1.1 |
| C-10 | A split transaction shows its total and its lines. The lines carry the kind. Do not count the total and the lines both. | CLS-1, CLS-4 row 1 |
| C-11 | A row with leg mirror repeats the other side of a transfer. Do not count it as a second movement. | CLS-1, CLS-4 |
| C-12 | The flags needs_review, misfiled, kind_conflict and unpaired mark rows that may be wrong. The kind already says how the row is counted. | CLS-1 Flags |
| C-13 | Budgeted is what was assigned to the envelope this month. Activity is the money through its category this month, negative when money went out. Available is the envelope balance: carried in plus Budgeted plus Activity. | AI-7.2, actual-format section 5 |
| C-14 | A positive Available carries into next month. A negative Available carries only if Rollover is on. Otherwise it is taken from next month's To Budget. | actual-format section 5.6 |
| C-15 | Activity is not Net Profit spending. Debt principal and savings envelopes show activity, and refunds count as positive activity. | CLS-9, AI-7.3 |
| C-16 | To Budget is money not yet assigned to an envelope. Negative means more was assigned than was available. To Budget = Budget income + From last month + Overspent last month (zero or negative) - Budgeted - Held for next month. | actual-format section 5.6, TB-1.1, SNAP-2.2 |
| C-17 | Budget income is what feeds To Budget, from the first income group only. It can differ from the Income line of Net Profit. | CLS-9 |
| C-18 | Rows in an income group show Received. It is money in, not spending. | SNAP-2.5 |
| C-19 | Goals: Available is the goal envelope's balance this month. A goal marked Reached stays Reached after money is spent from it, shown as Reached → Spent. Suggested monthly is the amount to budget each month to reach the target by the target date. | DEBT-8, DEBT-8.1, DEBT-8.2 |
| C-20 | Pace uses the median of the last up to 3 complete months of budgeting for the goal. It is an estimate, not a promise. | FC-6 |
| C-21 | Bills are scheduled and not in any figure above until they post. A bill paid to a merchant is spending when it posts. A payment to a credit card is moving money. A payment to a loan is interest, escrow and fees (spending) plus principal (not spending). A scheduled deposit is not income until it posts. | CLS-4, DEBT-1, FIN-3, SNAP-4.5 |
| C-22 | Missed means dated before today and not paid. Due means dated today. Upcoming means dated after today. An amount of null varies. | SNAP-4 |
| C-23 | The current month column in Net Profit is incomplete. Do not compare it with a full month. | SNAP-5.2 |
| C-24 | Built from the user's own records as of {asOf}. Not audited. Not tax, legal or investment advice. | New wording, in the spirit of ST-3's footnote. Kept (SNAP-9, D-4) |
| X-1 | Amounts are rounded to the nearest {10 or 100} {code}, each on its own, so parts may not add up to totals and the formulas above hold only approximately. A figure shown as 0 may be a small amount. | SNAP-7 |
| X-2 | Payee names are replaced by Payee 1, Payee 2 and so on. The same payee has the same number throughout this document. | D87 |
| X-3 | Notes and memos are left out. | D87 |
| X-4 | Left out by the user: {list}. Totals still include them. Emitted only when the option to leave out accounts or categories ships (not in Phase 1). | SNAP-0.8, SNAP-9 D-1 |
| X-5 | Transactions: showing {included} of {totalMatching} in the range, newest first, from {effectiveFrom} to {to}. Earlier rows are not listed. | SNAP-6.3 |
| X-6 | The CLS-12.20 notice, verbatim. | CLS-12.20 |
| X-7 | For each account type present, "{type title}: {sentence}", with the ST-11.2 sentence verbatim. | ST-11.2 |
| X-8 | A snapshot of the budget as of {asOfDate}. | SNAP-0.1 |
| X-9 | Accounts marked deleted are counted in balances. Their transactions are not listed. | SNAP-1.6 |

Examples (tests): a snapshot with no settings on carries C-1 to C-24, X-7 and X-8 and none of X-1 to X-6 or X-9. A snapshot with rounding 10 and hidden payees adds X-1 and X-2. A truncated list adds X-5 with the numbers of T-4.

## SNAP-9 Decisions

Ryan decided all six on 2026-12-06. Each entry records the ruling and, where it helps someone reopen the question, the alternative that was not chosen.

- **D-1 Totals when something is left out. Decided 2026-12-06 (Ryan): the default.** Totals still include the left-out item, and X-4 says so. The alternative was to omit every total the item feeds (assets, liabilities, net worth, group totals, Net Profit lines). It protects the left-out item better, because a total minus the visible parts reveals it, and it costs the AI most of its summary figures.
- **D-2 Default transaction range. Decided 2026-12-06 (Ryan): the default.** The current month plus the two before it, through `asOfDate` (SNAP-6.2). The alternative was the 90 days ending `asOfDate`.
- **D-3 "Percentages only" redaction. Decided 2026-12-06 (Ryan): not in Phase 1.** It needs its own rules for the denominator and for what a share reveals (the R-WRAP-2 idea, FC-8 redaction mode), and a ratio of two figures can leak one of them when the other is shown.
- **D-4 Line C-24. Decided 2026-12-06 (Ryan): keep it.** The wording is new, not taken from a spec, and stays as written in SNAP-8.
- **D-5 Goal ETA. Decided 2026-12-06 (Ryan): no ETA, pace state only (SNAP-3.6).** To reopen: the core adds FC-6's optimistic and pessimistic months to `GoalPace` first, and this file shows the range.
- **D-6 Bills that pay a loan. Decided 2026-12-06 (Ryan): carry `transfersTo` with the account type and print C-21 (SNAP-4.5).** To reopen: the better figure is the split of the payment into interest, escrow, fees and principal, which FC-2 already computes for the forecast. Exposing it per occurrence is a core read to add, and it would replace the sentence.
