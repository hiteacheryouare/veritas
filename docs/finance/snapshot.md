# Snapshot export (D87 Decision 1, `veritas.snapshot/1`)

Status: decided. Ryan answered every question in SNAP-9 on 2026-12-06. Revised 2026-12-16 for D87 phases 2 and 3: percentages only (SNAP-7.8 to SNAP-7.15) and leaving out accounts and categories (SNAP-0.8) now ship, which closes D-3 and changes X-1, X-4, X-7 and X-9 and adds C-1P, X-10 to X-12 (SNAP-8). Ryan decided D-7 to D-10 on 2026-12-17. Revised 2026-12-17 (Fred, at Ryan's request): `valueUpdatedOn` ships (SNAP-1.3, X-14), a derived value-update row carries `valueUpdate` (SNAP-6.4, X-15), a left-out transaction list says so (SNAP-0.8.7, X-13), and the percentages-only caption is written (SNAP-7.8). Owner: Fred. Builds on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-8), forecasting.md (FC-n) and valuations.md (VAL-5.3). Amounts are stored integers with 2 implied decimals in every currency, called cents here (CLS-12.15). Examples are made up and written in cents unless they say otherwise. Section numbers follow the order of D87's Phase 1 questions: SNAP-1 accounts, SNAP-2 budget months, SNAP-3 goals, SNAP-4 bills, SNAP-5 Net profit, SNAP-6 transactions, SNAP-7 rounding, SNAP-8 the conventions block.

## SNAP-0 General rules

- **SNAP-0.1 One today.** The snapshot takes one civil date, `asOfDate` (the local date, as every other read takes `today`), and passes it to every read. The `asOf` timestamp in the header is for people and decides nothing. The current month `M`, the 60-day window, the six months and the default transaction range all come from `asOfDate`.
- **SNAP-0.2 No new figures.** Every amount is a figure a core read returned. The builder may only: choose which figures to show, carry ids and names, negate a figure where this file says so (SNAP-2.2), round for redaction (SNAP-7.1 to SNAP-7.7), state one core figure as a share of one other core figure when percentages only is on (SNAP-7.9), and count rows. It adds, subtracts and averages nothing, and divides only for a share. A share is a redaction, the same class of change as rounding: it shows a figure the core returned in a coarser form, from two figures the core returned, and it creates no figure that a core read did not already hold. The base of a share is always a figure a core read returned (SNAP-7.10), never a sum the builder made. If a figure someone wants does not exist in a core read, the read gets the figure first and this file gets a section for it.
- **SNAP-0.3 Amount text.** In exact mode an amount is the stored integer divided by 100, written with 2 decimals in every currency, ASCII `-` for a negative, no currency symbol, no thousands separator, no parentheses (CLS-12.3's export rule: text exports show 2 decimals and never round). JSON and Markdown print the same string. The currency code is in the header. Rounded mode is SNAP-7.
- **SNAP-0.4 One sign per section.** The sign is the source read's, and each section names it. No section flips another section's sign.

  | Section | Sign |
  |---|---|
  | Accounts: `balance` | Actual's: money owed is negative (ST-9.6). `liabilities` is a positive magnitude (ST-10.6) |
  | Budget: envelope `activity`, group and month `activity` | Actual's: money out negative, refunds and money received positive (SNAP-2.3) |
  | Budget: `budgeted` (envelope, group, month) | Positive. The month's figure is the sheet's `total-budgeted` negated once (SNAP-2.2) |
  | Budget: `overspentLastMonth` | Zero or negative, as the sheet has it |
  | Bills | Actual's: a bill is negative, income is positive |
  | Net profit lines | Positive magnitudes as CLS-6 defines them (SNAP-5.4) |
  | Transactions | Actual's: money out negative |

- **SNAP-0.5 Names.** A category, group or account name is carried raw, with its flags as fields (`hidden` on every group and envelope, `archived` and `closedGoal` on an envelope when true, `deleted` on an account; the budget read never returns a deleted category), so a proposal can match it (D87, CLS-13.1). Markdown prints the ST-10.3 label built by the same function the reports use.
- **SNAP-0.6 Absent is not zero.** A figure the core does not return (a month before the budget began, a goal with no date, a bill with a varying amount) is absent or `null`, never `0`.
- **SNAP-0.7 Header.** The currency code, `asOf`, `asOfDate`, the redaction settings used, and the CLS-12.20 notice verbatim when `old_scale_notice` is set (amounts that may read 100 times too small would mislead any reader). Then the conventions block (SNAP-8). Not built yet: `fiscalYearStartMonth`, 1 to 12 and always present (fiscal-year.md FY-3.6).
- **SNAP-0.8 Leaving something out.** Ships in D87 phases 2 and 3. The user may leave out accounts, categories and the whole transaction list, each chosen by id. Leaving something out removes its lines and the places that would name it, and nothing else. Every total the core computed still includes it, and the header says so (X-4). A total is never recomputed without the item, because that would be a new figure (SNAP-0.2). Ryan decided on 2026-12-06 not to omit those totals (SNAP-9, D-1). Selecting a group in the picker selects the categories it holds at that moment, and a category added to the group later is not left out. A left-out item that the sections would not list anyway (a closed account at zero, a hidden category with no figures) still counts as chosen.
  - **SNAP-0.8.1 A left-out account.** Its `interest` goes with it: no rate, date or estimate of a left-out account appears anywhere.
    - Its line in Accounts is removed. `totals` still carry the whole sheet, so SNAP-1.5's second check (listed balances sum to `netWorth`) holds only when no account is left out. The first check (`assets - liabilities = netWorth`) always holds.
    - Every transaction in it is removed, a split parent with all its lines, and its mirror legs.
    - A transaction row or split line in another account whose counterpart is the left-out account stays, with its own `amount`, `kind` and `leg`, and its `transferTo` is replaced by `{"leftOut": true}`. Neither the id nor the name nor the type of the left-out account appears. The row's `payee` is dropped as well, because the payee of a transfer is the other account's name. The row is kept because its own account's balance still includes it, and dropping it would leave a visible account that cannot be reconciled and a Net profit that still counts it. What this does not hide: a visible row still shows that money moved, how much and when. Leaving an account out hides the account, not the movement seen from the other side. Setup copy must say so (SNAP-9, D-8).
    - A bill whose `account` is the left-out account is removed, in both the `missed` and `upcoming` lists. A bill paid from a visible account to the left-out account stays, with `transfersTo` replaced by `{"leftOut": true, "type": "<ST-11 code>"}` and its payee dropped. The type stays because C-21 needs it to say whether the payment is moving money (credit) or interest, escrow, fees and principal (loan), and a reader who loses it would read a mortgage payment as spending.
    - X-7 prints a sentence only for the types of accounts that are listed. X-9 is printed only when a listed account is deleted. X-14 and X-15 are printed only for what is listed, so a left-out account's `valueUpdatedOn` and its value-update rows go with it and leave no line behind.
  - **SNAP-0.8.2 A left-out category.**
    - Its envelope rows are removed in both months, id and name and figures. Its group's `budgeted`, `activity` and `available`, and the month's lines, still include it (D-1). A group whose envelopes (those SNAP-2.6 would list) are all left out is removed as well, name and figures, because its figures would be the left-out figures. The month's lines still include it.
    - A goal on it is removed, a closed goal too, with its id, `categoryId` and name.
    - A transaction whose category (CLS-1 resolved) is left out is removed from the list. A split parent with any line in a left-out category is removed whole with all its lines, because the parent's amount minus the visible lines would be the left-out line. The row is removed and not shown with a blank category, because its amount, payee and date are the figure being left out. A row with no category is not affected.
    - Net profit has no per-category lines and is unchanged.
  - **SNAP-0.8.3 The cap counts what is left.** Leave-outs are applied before the 2000-row cap (SNAP-6.3). `totalMatching`, `included` and `truncated` count rows after the leave-outs, so no figure in the document reveals how many rows were removed.
  - **SNAP-0.8.4 Counts, not names.** The `redaction` object carries `leftOut`: `accounts` and `categories` as whole numbers (the number of items the user chose) and `transactions` as a boolean. The names are never listed anywhere, because listing them defeats the purpose. X-4 prints the counts.
  - **SNAP-0.8.5 Proposals.** A left-out id or name is unknown to the AI, and the bridge treats it as unknown: a proposal reference to a left-out account, category or goal is refused with the same message as a reference to something that does not exist, so a refusal never confirms that the item exists, and the closest-names suggestions of CLS-13.2 never name it. The bridge's read model is built with the same leave-outs. An import by paste cannot know what was left out at export time, so it resolves references against the real budget and shows the card to the user, who approves each change (proposals.md). That is not a leak, because the card is never sent to the AI.
  - **SNAP-0.8.7 A left-out transaction list says so.** A transaction list left out (`leftOut.transactions` true) is never shown as an empty list or as a count of 0, because a reader would take "no rows" for "nothing happened" and tell the user they spent nothing. Instead:
    - The snapshot JSON carries `transactions` as `{ "leftOut": true }`: no `rows`, `totalMatching`, `included`, `truncated`, `requestedFrom`, `effectiveFrom`, `partialDay` or range. The Markdown prints the Transactions heading with X-13 under it and no table.
    - The conventions carry X-13. X-5, X-12 and, for the transaction list, X-2 and X-3 are not printed, because they describe rows that are not there. X-2 and X-3 still print when the document carries a payee or a note somewhere else (a bill's payee, SNAP-0.9).
    - The MCP `transactions` tool (SNAP-0.10.5) answers the same way.
  - **SNAP-0.8.6 What leaving out cannot hide.** Totals and group figures that include the item, so a total minus the visible parts is the left-out figure (D-1). The movement seen from a visible counterpart (SNAP-0.8.1). With percentages only (SNAP-7.8), the same holds in percent. The setup copy says: "Items you leave out are removed from the lists, but totals still include them."
- **SNAP-0.9 Hide payees.** The pseudonym map covers every field that carries a payee: transactions, split lines and bills (a bill is then shown by its pseudonym and id, and its own name is dropped, because a schedule's name is usually the merchant). A transfer's counterpart is one of the user's accounts, not a payee, and keeps its account name.

- **SNAP-0.10 The bridge view carries the same notices.** Every answer from the MCP bridge (`veritas-mcp`) that carries figures (`budget_month`, `accounts`, `goals`, `bills`, `net_profit`, `transactions`) carries two things next to the figures: the snapshot's `redaction` object (SNAP-0.4's settings as used, including the `leftOut` counts of SNAP-0.8.4), and a `notices` array. The reason is the one the conventions block exists for: a reader who sees only a slice must still be told that figures are rounded or percents, that totals include left-out items, and that a payee is a pseudonym, or it will read an approximation as exact.
  - **SNAP-0.10.1 What `notices` holds.** The conventions lines of SNAP-8 that depend on the settings, as the same strings the snapshot prints (one source, not a copy), in the snapshot's order: C-1, or C-1P when percentages only is on; then X-1, X-10, X-11, X-4 and X-12 each when its own condition in SNAP-8 holds; then X-2 when payees are hidden and the answer carries a payee (`transactions`, `bills`); then X-3 when notes are left out and the answer carries notes; then X-14 for `accounts` when a listed account has `valueUpdatedOn`; then X-15 for `transactions` when a listed row has `valueUpdate` true; then X-16 for `accounts` when a listed account has `interest`; then X-17 for `transactions` when a listed row or split line has `estimate` true. So `accounts` carries X-14 then X-16, and `transactions` X-15 then X-17. Not built yet: X-18 comes last, for `net_profit` and `transactions`, when its condition in SNAP-8 holds, but never beside X-13 (fiscal-year.md FY-3.6). The condition of X-12 (the transaction list is present) is read as: the transaction list is not left out (it was read as "the answer is `transactions`, or the list is not left out" before 2026-12-17, which let a left-out list carry X-12). When the list is left out, the `transactions` answer is SNAP-0.10.5's and carries X-13 only. An empty array is never omitted, and a setting that adds no line adds none.
  - **SNAP-0.10.2 Lines that are not repeated.** C-2 to C-24 describe what the figures mean and do not depend on a setting, so a slice does not repeat them, except one: C-22 (bills) has a percent form (its last sentence is not printed), so the `bills` answer carries C-22 in the form SNAP-8 gives for the current settings. X-5 is carried by `transactions` only, with the numbers of T-4. X-14 is carried by `accounts` only and X-15 by `transactions` only, each only when its condition in SNAP-8 holds (they describe a field, so a slice that has no such field does not carry them). X-6 (the CLS-12.20 notice) is carried by every answer with amounts when `old_scale_notice` is set, because amounts that may read 100 times too small would mislead any reader (SNAP-0.7). The bridge's snapshot resource still carries the whole `conventions` block.
  - **SNAP-0.10.3 Where redaction applies.** The bridge view applies rounding or percents, the leave-outs and hidden payees to every figure it serves, with the code of SNAP-7 and SNAP-0.8, not a second implementation. A slice served exact when the settings say rounded is a blocker, and so is a slice that rounds but carries no X-1.
  - **SNAP-0.10.4 Examples (tests).** Rounding 10, nothing else: `budget_month` carries `redaction` with `rounding` `nearest` and step 10, and `notices` is [C-1, X-1]. Percentages only: `notices` is [C-1P, X-10, X-11], never C-1 or X-1, and `bills` carries C-22 without its last sentence. Two accounts and three categories left out, exact amounts: `accounts` carries `leftOut` `accounts` 2, `categories` 3, and [C-1, X-4 reading `Left out by the user: 2 accounts and 3 categories. Totals and group figures still include them, so the items shown may not add up to them.`]; `transactions` adds X-12 and `budget_month` does not. No settings: [C-1]. One listed account with a valuation: `accounts` is [C-1, X-14]. One listed value-update row: `transactions` is [C-1, X-15].
  - **SNAP-0.10.5 The `transactions` tool when the list is left out.** With `leftOut.transactions` true, the answer is `{ "leftOut": true, "redaction": ..., "notices": [X-13] }`. It has no `rows` key (an empty array would say "none"), no `totalMatching`, no `offset`, no `inView` and no range, and `notices` holds X-13 and nothing else: not C-1, not X-1, not X-2, X-3, X-5 or X-12, which describe figures or rows that are not in the answer (SNAP-0.10.1's rule is for answers that carry figures). X-6 is carried only when the answer carries amounts, so it is not carried here. The same is true for any paging or filter arguments the caller sent: they are ignored, and the answer is the same.

## SNAP-1 Accounts

- **SNAP-1.1 Source.** `balanceSheet(asOf: asOfDate)` supplies every balance and the totals (ST-2, ST-3). `AccountList` and the ST-11 `accountType` supply names, group and type. The snapshot does not use `AccountDetail.cleared`, `uncleared` or `total`, for three reasons that each change a number: `accounts::balances` takes no date, so it counts rows dated after `asOfDate` where ST-9.6 says "as of today"; `AccountList` drops deleted accounts, which ST-2 keeps in net worth when they have live rows; and a D88 valuation row is a derived row that joins after the view (VAL-3), so it is in the sheet's balance and not in `accounts::balances`. `net_worth_by_month` is not the source either: its current-month point is the end of the month, so it includes rows dated after `asOfDate`.
- **SNAP-1.2 Which accounts.** As the balance sheet lists them (ST-2): every open account, on or off budget, including at zero; a closed or deleted account only when its balance on `asOfDate` is not zero (history is sacred, R-REP-3); a deleted account with live rows is listed and labelled `deleted`. A closed account with zero is omitted.
- **SNAP-1.3 Fields per account.** `id`, `name`, `type` (ST-11.1 code: `cash`, `credit`, `investmentOrOtherAsset`, `loan`), `label` when the user set one (ST-11.10, a name only), `balance`, `closed`, `deleted`, and `valueUpdatedOn`. There is no separate on-budget field: the type already says it (ST-11.1), and two fields could disagree. There are no cleared and uncleared fields. A gift or transit card account also carries `cardKind`, and nothing else about the card (wallet.md WAL-6, WAL-7).
  - **`interest`** is on an account whose interest is kept track of (interest.md INT-1), and absent on every other. It comes from the same reads as the screens (INT-12). None of its amounts is in `balance` or in any total.

    | Key | Holds |
    |---|---|
    | `rate` | The rate in effect on `asOfDate`, percent a year as text (`"4.40"`, `"6.80"`). Absent when none is in effect |
    | `basis` | `apr`, the plain interest rate, or `apy`. Absent with `rate`. A loan is always `apr`, which here never includes fees (INT-2.10) |
    | `posting` | `ask` or `auto`. Savings only |
    | `paying` | Loan only. `false` while its interest is being added to it |
    | `estimatedOn` | `asOfDate` |
    | `unpaidEstimate` | Loan only. Unpaid interest as of `asOfDate` (INT-4.3), an amount owed written as a positive number. Omitted when 0 |
    | `waitingEstimates` | A list of `{date, amountEstimate}`, one for each waiting entry, oldest first, signed as its row would be: positive for savings, negative for a loan. Omitted when empty |

    Percentages only drops `unpaidEstimate` and every `amountEstimate`, keeping the dates, `rate` and `basis`. Rounding rounds both amounts (SNAP-7.2). A rate is never rounded. A left-out account has none of it (SNAP-0.8.1).
    Example (interest.md INT-10.6, `asOfDate` 2027-03-15): a savings account has `balance` `"10036.64"` and `interest` `{basis "apy", estimatedOn "2027-03-15", posting "ask", rate "4.40", waitingEstimates [{date "2027-02-28", amountEstimate "33.21"}]}`. A student loan not being paid has `balance` `"-12131.81"` and `{basis "apr", estimatedOn "2027-03-15", paying false, rate "6.80", unpaidEstimate "31.28"}`. Rounded to 10, the two estimates read `"30"` and the rates are unchanged.
  - **`valueUpdatedOn`** is the date of the account's latest valuation on or before `asOfDate` (the date VAL-5.3 prints as "Updated {date}"), and is absent for an account with no valuation on or before `asOfDate` (SNAP-0.6: never `null` and never a made-up date). It comes from the same function as VAL-5.3, not a second one. It is a date, so it is never rounded (SNAP-7.4) and is shown in every redaction mode, including percentages only, where `balance` becomes `balanceShare` and `valueUpdatedOn` stays. A valuation whose change is 0 (VAL-3.7) counts: the date is the valuation's, not that of a derived row. An opening valuation counts too (VAL-4.2). An account whose valuations were all deleted has none, and its opening value is an ordinary starting balance (VAL-3.4).
  - **What it tells the reader.** When `valueUpdatedOn` is present, `balance` is the last stated value plus the entries since, not a live figure, and conventions line X-14 says so in one line. Without that line a stated value reads as a current one.
  - **Left out.** A left-out account's line is removed whole, `valueUpdatedOn` with it (SNAP-0.8.1).
  - Markdown prints the date in a column "Value updated" (ISO date, an empty cell when absent), shown only when at least one listed account has a date.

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

- **SNAP-2.1 Source and months.** `budgetMonth(month, today: asOfDate)` for `M` (the month of `asOfDate`) and for `M - 1`. A section carries the `month` field the read returned, never the month asked for. `M - 1` is left out when it is before `firstMonth`, and the clamped sheet is never used for it (TB-15.2). A month the sheet clamps (a `M` beyond `lastMonth`) is carried under the month it really is.
- **SNAP-2.2 Month lines.** `toBudget`, `budgetIncome` (`BudgetMonth.income`), `fromLastMonth`, `overspentLastMonth`, `budgeted`, `forNextMonth`, `activity` (`BudgetMonth.spent`, expense groups only), `available`. `BudgetMonth.budgeted` is `-sum(expense group budgeted)` (`envelope/month.rs:118`, actual-format section 5.6), so the snapshot shows it negated once as a positive figure. The sheet's identity then reads, and a test asserts it for both months:

  `toBudget = budgetIncome + fromLastMonth + overspentLastMonth - budgeted - forNextMonth`

- **SNAP-2.3 Name.** The field is `activity`, never `spent` or `spending` (TB-15.1). Envelope activity includes the principal child of a loan payment and categorized transfers to savings (CLS-9), which Net profit does not call spending (CLS-2). D87's text "budgeted, spent, available" is superseded by this item.
- **SNAP-2.4 Groups and envelopes.** An expense group carries `budgeted`, `activity`, `available` and its envelopes. An envelope carries `id`, `name`, `kind` (CLS-3.1: `expense`, `debt_principal`, `savings`), `budgeted`, `activity`, `available`, `rollover` (`EnvelopeRow.carryover`) and its flags. Markdown shows a kind other than `expense` as "debt principal (not spending)" or "savings (not spending)".
- **SNAP-2.5 Income groups.** A group with `isIncome` carries `received` (its `spent` figure, positive) per envelope and for the group, and no `budgeted` or `available` (neither is a budget figure for income). Only the first income group feeds `budgetIncome` (CLS-9), so a second income group's `received` does not feed To Budget. Markdown heads these rows "Received (money in)".
- **SNAP-2.6 Which envelopes.** Every non-hidden envelope is listed, zeros included, because ids are the AI's only vocabulary for a proposal (D87). A hidden group or envelope is listed when any of its `budgeted`, `activity` or `available` is not zero in either listed month, and left out when all are zero in both. A hidden envelope with a balance is never dropped, because group totals must tie to the rows (CLS-9: hidden categories count fully) and history is sacred.
- **SNAP-2.7 Notes.** Envelope, group and month notes are not carried in Phase 1. If they are added, they are notes and are hidden when notes are hidden.

Worked examples (cents):

- **B-1 The identity.** `budgetIncome` 500000, `fromLastMonth` 0, `overspentLastMonth` -3000, `budgeted` 450000 (sheet: -450000), `forNextMonth` 20000. `toBudget` = 500000 + 0 - 3000 - 450000 - 20000 = **27000**.
- **B-2 Negative leftover, rollover off.** Dining available -2000 in `M - 1`, `rollover` false. It does not carry: `M`'s `overspentLastMonth` includes -2000 and Dining starts `M` from 0 (actual-format section 5.6). With `rollover` true it carries as -2000 and adds nothing to `overspentLastMonth`.
- **B-3 Loan principal envelope.** Loan principal budgeted 32000, `activity` -32000, `available` 0, `kind` `debt_principal`. In the same month Net profit has `debtPaydown` 32000 and no Expenses from it (CLS-9). Neither figure is wrong, and `kind` is how the reader tells.
- **B-4 Budget income is not Net profit income.** A new on-budget account with a categorized starting balance of 50000 plus a paycheck of 300000: `budgetIncome` 350000, Net profit `income` 300000 (CLS-8 C-3). Both stand.
- **B-5 Hidden with a balance.** Old Gym is hidden, budgeted 0, `activity` -3000, `available` -3000 in `M`: listed with `hidden` true. Hidden and all zeros in both months: not listed.
- **B-6 Zero-history category.** A category created this month: listed in `M` with 0, 0, 0 if non-hidden. In `M - 1` it appears only if the sheet returns it. No figure is invented.
- **B-7 First month.** `asOfDate` in the budget's first month: `M - 1` is absent, not an all-zero month.

## SNAP-3 Goals

- **SNAP-3.1 Source.** The goals read (`GoalSummary`), one line per goal.
- **SNAP-3.2 Which goals.** Active, Reached, Reached → Spent and Closed. A closed goal is identity only: its category still appears in transactions and reports, labelled "closed goal" (ST-10.3, GOAL-5), and without its line a reader sees spending in a category it cannot explain. A closed goal carries `id`, `categoryId`, `name`, `target`, `state`, `reachedMonth` and `closedMonth`, and no balance, percent, suggestion or pace (DEBT-8: a closed goal shows no progress).
- **SNAP-3.3 Fields for the other states.** Always: `id`, `categoryId`, `name`, `target`, `state`. Then `available` (the envelope's balance this month, DEBT-8 "Available now", it can be negative), `targetDate` when set, and `progressPercent`. For an Active goal with a target date also `suggestedMonthly` (DEBT-8.1, in cents, not rounded), `monthsLeft` (this month counted, DEBT-8 "Months left") and `pace`. A Reached goal and a Reached → Spent goal carry no `suggestedMonthly`, `monthsLeft` or `pace` (DEBT-8.2, GOAL-10).
- **SNAP-3.4 Left out.** `progressAmount` (for Reached → Spent it is the target, not what the envelope holds, so a reader would think the money is still there), `spent` (a Net profit figure under another name), `tone`, `icon`, `color`, `laterBudget`, `newActivity`, `neededMonthly` (equals `suggestedMonthly`).
- **SNAP-3.5 `progressPercent`.** The core's integer, never recomputed and never rounded by redaction (SNAP-7.4). It is 100 only for Reached and Reached → Spent, and held at 99 or less for Active (DEBT-8 Progress). A Reached → Spent goal therefore shows 100 with `available` below `target`: `state` decides what it means, and line C-19 says so.
- **SNAP-3.6 Pace is a projection.** `pace` carries `state` only: `onTrack`, `behind`, `noHistory`, `notAdding` (a median pace of 0 or less) or `tooSlow` (a median pace above 0 that needs more than 1200 months, FC-6 Cap, E-17). The ETA month is left out until the core exposes FC-6's optimistic to pessimistic range, because one month with no range is false precision (forecasts show a range). Line C-20 states the method.
- **SNAP-3.7 State words.** Markdown prints Active, Reached, Reached → Spent, Closed (DEBT-8.2).

Worked examples (cents):

- **G-1 Active.** Target 150000, `available` 30000: `progressPercent` 20.
- **G-2 Suggestion.** Target 100000, `monthsLeft` 3, `available` 0: `suggestedMonthly` **33334** (DEBT-8.1 G-2, not rounded to a whole dollar).
- **G-3 Reached → Spent.** Target 85000, 40000 spent after reaching it, `available` 45000: `state` `reachedSpent`, `progressPercent` 100, `available` 45000, no suggestion, no months left, no pace.
- **G-4 Target met, not yet marked.** Target 85000, `available` 85000, still Active: `progressPercent` 99 (DEBT-8 Progress).
- **G-5 Closed.** "Old gym" closed 2027-03: `state` `closed`, `closedMonth` 2027-03, no `available`.
- **G-6 No target date.** Active, `targetDate` absent: no `suggestedMonthly`, `monthsLeft` or `pace`, and not `0` (SNAP-0.6).

## SNAP-4 Bills, paychecks and scheduled transactions, next 60 days

- **SNAP-4.1 Source.** `upcoming(days: 60, today: asOfDate)`. Dated occurrences from `asOfDate` through `asOfDate + 60` days, inclusive, are `due` (dated `asOfDate`) or `upcoming` (later). A test pins the last day: a bill on `asOfDate + 60` is in, one on `+ 61` is out.
- **SNAP-4.2 Missed are in, and collapsed.** An unpaid occurrence dated before `asOfDate` is real money still owed, so it is shown, in its own list headed "Missed (dated before today, nothing recorded)". A schedule left active after the real bill ended can return one `missed` occurrence for every period since its stored date (a weekly bill, two years back, is about 104), so the list holds one line per bill: `billId`, its oldest missed date, `missedCount` and the amount of one occurrence. No total is printed, because count times amount is a new figure (SNAP-0.2).
- **SNAP-4.3 Sign and direction.** The amount's sign is Actual's, as the scheduled transaction is written. `direction` is the Bills page's (bills.md BL-6 rule 3): `out`, `in` or `move`. A card payment, a loan payment and a move to savings are `out` from either side, whatever the amount's sign. A scheduled deposit is not Net profit income (CLS-2: only classified rows are), and line C-21 says what a bill means once it posts.
- **SNAP-4.4 Amounts that vary.** `amountKind` (`exact`, `about`, `between`) is always carried. `amount` is what `scheduled_amount` returns and is `null` when it returns none. The builder never substitutes the forecast's median or midpoint (FC-2), because those are estimates that belong to the forecast.
- **SNAP-4.5 Moving money is not a bill.** A bill whose payee is a transfer to one of the user's accounts carries `transfersTo` with that account's id, name and ST-11 type (read from the payee's `transfer_acct`, so no new classification). A payment into a `credit` account is moving money (CLS-4 row 4). A payment into a `loan` account is interest, escrow and fees (expenses) plus principal (not spending) (DEBT-1, FIN-3), and the bill's single amount is the whole payment. Without this field an outside reader treats a 220000 mortgage payment as 220000 of spending. When the account paid to is left out, SNAP-0.8.1 applies and the type stays. On a bill written from the receiving account (a positive amount), `account` is the one paid and `transfersTo` is the payer.
- **SNAP-4.6 Fields.** `billId`, `name` (dropped when payees are hidden), `payee` (id plus name, or the pseudonym when payees are hidden), `date`, `status` (`missed`, `due`, `upcoming`), `amount`, `amountKind`, `direction`, `filedAs` (`bill`, `paycheck` or `scheduled`, bills.md BL-7: where the person lists it, which changes no figure), `account` (id and name), `autoPost`, `transfersTo` when set. Hide payees: SNAP-0.9.
- **SNAP-4.7 Markdown.** The two headings are "Missed (dated before today, nothing recorded)" and "Bills, paychecks and scheduled transactions, next 60 days". Both lists hold all three filings (BL-7), so the column that holds `name` is headed "Name", never "Bill". "Filed as" says which each row is. The JSON keys and the `bills` tool name do not change. "Nothing recorded" because missed means no linked payment or deposit, not that the money did not move (BL-6 rule 8).

Worked examples (cents):

- **L-1 Window.** `asOfDate` 2027-02-14, a weekly bill of -2500 whose stored next date is 2027-01-03. Missed: one line, oldest 2027-01-03, `missedCount` 6 (Jan 3, 10, 17, 24, 31, Feb 7), amount -2500. Due: 2027-02-14. Upcoming: Feb 21, Feb 28, Mar 7, 14, 21, 28, Apr 4 and Apr 11, which is 8. Apr 18 is past `asOfDate + 60` (2027-04-15) and is out.
- **L-2 Card autopay.** -10000 to VISA, `transfersTo` type `credit`: moving money, not spending.
- **L-3 Mortgage.** -220000 to a `loan` account: the whole payment leaves the account, and only the interest, escrow and fees part is spending (FC-2: 150000 interest and 50000 escrow make 200000 of expense and 20000 of principal).
- **L-4 Varying amount.** A Between bill: `amountKind` `between`, `amount` `null`.
- **L-5 Income schedule.** +300000, `direction` `in`, `upcoming`.
- **L-6 Written from the receiving account.** +50000 on Savings, `transfersTo` Checking: `amount` `500.00`, `direction` `out`.

## SNAP-5 Net profit, last 6 months

- **SNAP-5.1 Source.** `net_profit_by_month` over the ST-1 report (CLS-6). The builder takes the six months before `M` as the six complete columns, and `M` itself as a seventh, marked `partial`.
- **SNAP-5.2 Which months.** The 6 complete calendar months before `M`, labelled with their month names, and the current month `M` as a separate column with `partial: true`, headed "{Month} (current month, not complete)". `M`'s column is the whole month as the Net profit screen shows it, rows dated after `asOfDate` included, so it is not "to date" and is never compared with a full month. A month before the budget's `firstMonth` is left out, never sent as zeros (TB-15.2).
- **SNAP-5.3 Lines.** All seven, in every column, zeros included: `income`, `expenses`, `netProfit`, `debtPaydown`, `savings`, `netCashFlow`, `unreviewed`. A column that has interest added to loans (CLS-6 `noncash_interest`, from the Net profit read) also has `interestAdded`, omitted when 0: it is already inside `expenses`, and it is what `netCashFlow` adds back. The Markdown row is "Interest added to loans (in Expenses, no money moved)". With percentages only it is `interestAddedShare`, of that column's income. Markdown labels them with ST-10.1's names and these notes: "Debt paydown (not spending)", "Savings (not spending)", "Unreviewed transfers (not in Net cash flow)".
- **SNAP-5.4 Sign.** The report's, unflipped: every line is a positive magnitude (CLS-6). `expenses` below zero means refunds beat spending and stays negative (ST-1.2). `savings` below zero means more was withdrawn than saved, and `debtPaydown` below zero means more was borrowed than paid down. `unreviewed` is positive when money left. `netProfit` and `netCashFlow` can be negative. Line C-2 says all of this.
- **SNAP-5.5 No totals or averages.** No six-month total, average or median, and no per-category breakdown. An average divides, so it would need a rounding rule and a place for the leftover cent, and SNAP-0.2 forbids new figures. If it is wanted later, it is specified first.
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
- **N-5 Check.** `netCashFlow` = `netProfit` + `interestAdded` - `debtPaydown` - `savings` in every column: January 234500 + 0 - 32000 - 20000 = 182500. With interest added (interest.md INT-10.6, January): 324423 + 6926 - 32685 - 0 = 298664.

## SNAP-6 Transactions

- **SNAP-6.1 Source.** `register_page` over scope All, sorted by date newest first, then joined by id to the classification (CLS-7) for each row's `kind`, `leg` and flags. The builder decides no kind. A row listed without its `kind` would let the reader decide what counts as spending, which is the failure CLS-7 names.
- **SNAP-6.2 Range.** Default: the first day of the month two months before `M` through `asOfDate`. The range is a whole number of months from 1 to 24 (default 3, D-2), counting the current month as 1. A range the user picks is carried as picked. The header prints both dates. Rows dated after `to` are not in.
- **SNAP-6.3 The cap and which rows win.** At most 2000 register rows (a split is one row, its lines are not counted). The newest rows win: take the first 2000 in register order. When more rows match, the output carries `truncated: true`, `totalMatching` (the register page's `total` for the requested range), `included`, `requestedFrom` and `effectiveFrom`. A cut never leaves a day half in: if rows of the oldest included date were cut, every included row of that date is dropped too and `effectiveFrom` is the next day, so every date from `effectiveFrom` to `to` has all of its rows. If one day alone holds more than 2000 rows, keep the 2000 and set `partialDay` to that date. Markdown says so in line X-5.
- **SNAP-6.4 Fields per row.** `id`, `date`, `account` (id and name), `amount`, `payee` (id and name, or the pseudonym), `category` (id and name) or `null`, `kind`, `leg` (`primary` or `mirror`), `flags`, `notes` unless hidden. For an adjustment, its source (`reconciliation`, `offbudget_revaluation` or `offbudget_interest`) so a value update or interest earned off budget is not read as income or spending (VAL-3.9). And, for a derived value-update row, `valueUpdate`:
  - **`estimate`** is `true` on a row or split line whose amount is still our own interest figure (INT-3.3), and absent on every other, never `false`. It is carried in every mode, rounding and percentages included.
  - **`no_cash`** is one of the `flags` on a row of interest added to a loan (CLS-4 row 11a). Its `kind` is `expense`.
  - **`valueUpdate`** is `true` on a row that D88 derives from a valuation (`data.value_updates`, VAL-3.1, VAL-3.9), and absent on every other row, never `false`. CLS-4 row 11 gives the source `offbudget_revaluation` to every uncategorized non-transfer row in an account outside the budget, so `adjustment` alone cannot tell a derived row from a row the user typed (VAL-4.4). `valueUpdate` can.
  - **The classification is not touched.** `kind` and `adjustment` stay what CLS-7 returns (one classification, CLS-4 row 11 or, for an opening valuation, row 2: `kind` `starting_balance` and no `adjustment`). `valueUpdate` marks where the row came from and decides no kind. The row is a row of the account and is in the account's balance.
  - **Payee.** A derived row has no payee (VAL-4.1), so the JSON has no `payee` on it: no id, no name and no pseudonym. The words "Value update" are a label for people (VAL-3.9, VAL-5.4), and the Markdown prints them in the payee column of such a row, from the same constant the register uses. They are not a payee, so X-2 never renames them and they take no number in the pseudonym map (SNAP-0.9).
  - **Notes.** A derived row carries no `notes` in any mode. The fixed text `Veritas value update` (VAL-11.2) is a marker for the exported file and not the user's words, and the valuation's own note is the user's free text, which is not carried (SNAP-6.8). It never reaches the AI.
  - **What it means.** X-15 states it, and it prints only when a listed row has `valueUpdate` true.
  - **Left out.** The row is removed with its account (SNAP-0.8.1). It has no category, so no category leave-out touches it (SNAP-0.8.2).
  - **Percentages only.** `valueUpdate` is a boolean, so it stays. The row carries `direction` by the sign of its amount like every row (SNAP-7.10), and X-15 says no cash moved.
- **SNAP-6.5 Transfers.** Carried as stored, with `transferTo` (account id and name) and the row's `kind` (`internal_transfer`, `debt_principal`, `savings_contribution` and so on). Both legs are listed, each in its own account's rows. A mirror leg repeats the other side and is skipped by every flow total (CLS-1), so it is marked `leg: mirror`. Line C-11 tells the reader. A transfer whose other account is left out carries `transferTo` `{"leftOut": true}` (SNAP-0.8.1).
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
- **T-7 A value update and a typed row in the same account.** BRK (off budget) has a derived row of +30000 on 2027-01-31 (VAL-15, Master) and a typed row of +5000 on 2027-02-03 with no category. Both are `kind` `adjustment`, `adjustment` `offbudget_revaluation`. Only the first has `valueUpdate` true, no `payee` and no `notes`. The list carries X-15 once. With the typed row alone, X-15 is not printed.
- **T-8 Opening value.** A new House account valued 30000000 on 2027-03-01 with no earlier rows (V-5): the derived row is `kind` `starting_balance`, no `adjustment`, `valueUpdate` true.
- **T-9 Hidden payees.** Hide payees on, one card purchase at "Corner Store" and one value update: the purchase shows `Payee 1`, the value update shows no payee in JSON and "Value update" in Markdown, and the next purchase at another payee is `Payee 2`.
- **T-10 Transaction list left out.** `leftOut.transactions` true: the JSON `transactions` is `{ "leftOut": true }`, the Markdown has the heading and X-13, and no line says 0 rows.

## SNAP-7 Round amounts

- **SNAP-7.1 Modes.** Exact (default), nearest 10, nearest 100, in the budget's currency's whole units. The step in stored units is 1000 or 10000 (CLS-12.4: whole units are multiples of 100 stored units). A third mode, percentages only, replaces every amount with a share of a base (SNAP-7.8 to SNAP-7.15). The three modes are one setting, so they exclude each other.
- **SNAP-7.2 Rule.** `rounded = sign(x) * ((|x| + step / 2) div step) * step`, integer arithmetic with an i128 intermediate, ties away from zero. This is the display rule of CLS-12.18 rule 2 and CLS-12.3, not rule 7 (which is about tones). A result of 0 has no sign: it prints `0`, never `-0` and never `-0.00` (CLS-12.18 rule 2). A result that does not fit in i64 is an error, never a clamp or a wrap (checked arithmetic, CLS-12.5).
- **SNAP-7.3 Each figure on its own.** Every amount is rounded once, from the exact figure the core returned, at render time. Nothing is computed from a rounded figure, so rounded parts may not add up to the rounded total and the identities of SNAP-1.5 and SNAP-2.2 hold only approximately. No leftover is placed anywhere, because nothing is allocated. The header says so once (line X-1), not on each number.
- **SNAP-7.4 What is rounded.** Every amount in every section: balances and totals, budget figures, goal `target`, `available` and `suggestedMonthly`, bill amounts, Net profit lines, transaction and split-line amounts. Never rounded: dates, ids, counts, months, `monthsLeft`, `missedCount`, and `progressPercent` (a whole number of percent, not an amount).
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

### Percentages only (D87 Decision 1, closes SNAP-9 D-3)

- **SNAP-7.8 What it is.** The setting is `rounding: "percent"` in the `redaction` object, with no `unit`. No amount in the budget's currency is printed as an amount, and no base is printed, in the JSON or the Markdown. A test walks the JSON and fails on any key that would print as an amount. Free text is the exception, and the spec says so rather than promising what it cannot keep: names (accounts, categories, groups, goals, bills, payees, labels) and notes are shown as written, and a person can type an amount into any of them ("Save 5000 for car"). Hide payees replaces payee names (SNAP-0.9) and Hide notes removes notes, and percentages only turns neither on or off: **choosing percentages only leaves Hide notes as the person set it** (Ryan, 2026-12-17). Hide notes is on by default (D87 Decision 1). The text of the CLS-12.20 notice, when it is set, still prints (a ratio of two figures on one scale is not misread, but the notice is a fact about the file and stays).
  - **The caption.** In percentages-only mode, the setup sheet and the share sheet show one of these lines, verbatim, next to the setting. With Hide notes off:

    `Notes and names go in as written and may contain amounts. Turn on Hide notes to leave notes out.`

    With Hide notes on, notes are already gone, so only names are left to warn about:

    `Names go in as written and may contain amounts.`

    It is shown in no other mode. It is a line for the person choosing the setting and is not a conventions line: it is not in the snapshot, the bridge notices or SNAP-8, because the AI reading the document is not the one who can turn the setting on. It sits beside the SNAP-7.12 copy ("Percentages hide the amounts, not how your money is divided. ..."), which is about shares and stays.
- **SNAP-7.9 The share.** A share is the figure divided by its base, in tenths of a percent, each on its own, from the exact figures the core returned. For a figure `n` and a base `d` greater than 0: `tenths = sign(n) * ((2000 * |n| + d) div (2 * d))`, integer arithmetic with an i128 intermediate, ties away from zero (the R-WRAP-2 rule, FC-8: one decimal, half away from zero, base at or below 0 has no share). Nothing is allocated, so no largest-remainder step and no leftover: shares may not add up to 100 (X-10).
  - **Base at or below 0.** The share is absent in JSON, never `0` and never `null` (SNAP-0.6), and "n/a" in a Markdown table cell. The figure itself is never shown in its place.
  - **Sign.** A share has the sign of its figure, and every base is positive by construction (a base at or below 0 has no share). A result of 0 prints `0.0`, never `-0.0`.
  - **Overflow.** A result that does not fit in i64, or an i128 overflow, is an error, never a clamp.
  - **Text.** One decimal always, ASCII `-`, no `%` in JSON and a trailing `%` in Markdown: `-8.2`, `0.0`, `187.0`. JSON carries the string. The key is the amount key plus `Share` (`balanceShare`, `budgetedShare`), so a reader who knows the amount schema can never read a share as an amount. A share can exceed 100 or be negative: an envelope's `available` can be more than the month's income, and Expenses below zero shows a negative share (ST-1.2).
- **SNAP-7.10 Bases, section by section.** One base per figure, always a figure a core read returned, never a sum the builder made. The base is never printed.

  | Section | Becomes a share | Base | Dropped |
  |---|---|---|---|
  | Accounts | `balance` of each account | `assets` when the balance is above 0 (ST-2's side by sign), `liabilities` when it is below 0. A zero balance has share 0 when `assets` is above 0 | The `assets` total (it is the base) |
  | Totals | `liabilities`, `netWorth` | `assets` | `assets` |
  | Budget month | `toBudget`, `fromLastMonth`, `overspentLastMonth`, `budgeted`, `forNextMonth`, `activity`, `available`, and the same three figures of each group and envelope, and `received` of an income group or envelope | That month's `budgetIncome`, each month on its own | `budgetIncome` |
  | Net profit | `expenses`, `netProfit`, `debtPaydown`, `savings`, `netCashFlow`, `unreviewed` | That column's `income`, the partial month on its own column's `income` | `income` |
  | Goals | Nothing | | `target`, `available`, `suggestedMonthly`. `progressPercent` stays (the core's integer, SNAP-3.5), with `state`, `targetDate`, `monthsLeft`, `pace`, `reachedMonth`, `closedMonth` |
  | Bills | Nothing | | `amount`. `amountKind`, `direction`, `status`, `date`, `missedCount` stay |
  | Transactions | Nothing | | `amount` of rows and lines and `splitDifference`. Each row and line carries `direction`, `out` or `in` by the sign of its amount, and no `direction` when the amount is 0. `kind`, `leg`, `flags`, `category`, `payee` stay |

  The reason for the dropped rows: a goal's `available` over its `target` is `progressPercent` already, and `suggestedMonthly` over `target` is only a function of `monthsLeft`. A bill and a transaction have no stable base, and a base chosen for them (the month's income) would join two sections on one hidden figure. A month with `budgetIncome` at or below 0 keeps every id, name, flag and kind and has no shares (a month before the first paycheck reads "n/a"; the previous month still has them).
- **SNAP-7.11 SNAP-0.2 squared.** A share is the one division the builder makes (SNAP-0.2). It is allowed because both figures are core figures and the result carries less than either. Nothing derived from a share is computed: no sum, difference or average of shares, and the Markdown never adds a total row.
- **SNAP-7.12 The leak rule (what D-3 asked).** A ratio leaks its figure when the other figure is shown. So no base is shown, in any section, in any form: not as an amount, not as 100%, not rounded. Each section has its own base, and no figure is shown as a share of a base that is also a printed figure elsewhere. What a reader can still learn is the proportions inside one section, and anything the user tells the AI in the chat (one real amount scales every share in its section). The setup copy says exactly: "Percentages hide the amounts but not how your money is divided, so one real amount is enough for an AI app to work out the rest."
- **SNAP-7.13 Leave-outs.** Bases still include a left-out item (D-1), so the shares of the visible items add up to less than the base, and a base minus the visible shares is the left-out share (SNAP-0.8.6).
- **SNAP-7.14 Proposals.** In percent mode the AI cannot see any amount, so every amount in a proposal comes from the user's own words in the chat. The appended instructions say so, and `expect` carries no amount (proposals.md PROP-4.4).
- **SNAP-7.15 Pointer.** CLS-12.18 item 9 points here for amount rounding, and notes that percentages only is a different thing (shares, not rounded amounts).

Worked examples (master scenario, CLS-8, `asOfDate` 2027-01-31, assets 2073800, liabilities 955500, tenths as the formula gives):

| Figure | n | base | tenths | JSON string |
|---|---|---|---|---|
| CHK balance | 388800 | 2073800 | 187 | `"18.7"` |
| SAV balance | 520000 | 2073800 | 251 | `"25.1"` |
| VISA balance | -7500 | 955500 | -8 | `"-0.8"` |
| LOAN balance | -948000 | 955500 | -992 | `"-99.2"` |
| `liabilities` | 955500 | 2073800 | 461 | `"46.1"` |
| `netWorth` | 1118300 | 2073800 | 539 | `"53.9"` |
| January `expenses` | 65500 | 300000 | 218 | `"21.8"` |
| January `netProfit` | 234500 | 300000 | 782 | `"78.2"` |
| January `debtPaydown` | 32000 | 300000 | 107 | `"10.7"` |
| January `savings` | 20000 | 300000 | 67 | `"6.7"` |
| January `netCashFlow` | 182500 | 300000 | 608 | `"60.8"` |

- **P-1 Identities hold approximately.** `liabilities` 46.1 plus `netWorth` 53.9 is 100.0. January `netProfit` 78.2 minus `debtPaydown` 10.7 minus `savings` 6.7 is 60.8, the `netCashFlow` share. This happens to close; X-10 says they need not.
- **P-2 The month identity as shares.** B-1 with `budgetIncome` 500000 as the base: `toBudget` 27000 is `"5.4"`, `budgeted` 450000 is `"90.0"`, `forNextMonth` 20000 is `"4.0"`, `overspentLastMonth` -3000 is `"-0.6"`, `fromLastMonth` 0 is `"0.0"`. 100.0 + 0.0 - 0.6 - 90.0 - 4.0 = 5.4. `budgetIncome` is not printed.
- **P-3 Ties.** 1 of base 2000 is 0.05%, a tie, and rounds away from zero to tenths 1, `"0.1"`. -1 of base 2000 is `"-0.1"`. 1 of base 3000 is 0.033%, tenths 0, `"0.0"`. 5 of base 1000 is 0.5%, tenths 5, `"0.5"`.
- **P-4 Base at zero.** `budgetIncome` 0 in a month: every share of that month is absent in JSON and "n/a" in Markdown. Not `0`, not `null`, and no amount appears instead.
- **P-5 Negative base.** A Net profit column with `income` -10000 (income refunded) has no shares in that column. `expenses` 5000 is not shown as 0.0.
- **P-6 Negative expenses.** Expenses -10000 with `income` 300000: share `"-3.3"` (tenths -33, from 10000 / 300000 = 3.33%), refunds beat spending (N-2).
- **P-7 Zero balance.** An account at 0 with `assets` 2073800: `"0.0"`. With `assets` 0: absent.
- **P-8 Goal.** G-3: `state` `reachedSpent`, `progressPercent` 100, and no `target`, `available`, `suggestedMonthly` or `monthsLeft` in any form.
- **P-9 Transaction.** T-1's split loan payment: parent `direction` `out`, lines `out` and `out`, no amounts, `kind` on the lines as before. A positive uncategorized row (T-5) is `direction` `in` with `kind` `expense`.
- **P-10 With a left-out account.** CHK 388800 with SAV (520000) left out: CHK's share is still 388800 / 2073800 = `"18.7"`. The visible shares do not add up to 100, and X-4 and X-10 both print.

## SNAP-8 The conventions block

A fixed block at the top of the Markdown and in `conventions` in the JSON, as one array of strings. `{code}` is the currency code and `{asOf}` the header's timestamp. Lines are plain statements. Each line has the spec it must stay true to. A change to one of those specs is a change to its line, and a test pins each line against its id. The conditional lines (X) appear only when their setting is on.

| Id | Line | Must stay true to |
|---|---|---|
| C-1 | Amounts are in {code}. In accounts, bills, budget activity and transactions, a negative amount is money out and a positive amount is money in. Not printed when percentages only is on (C-1P replaces it). | CLS conventions, SNAP-0.4 |
| C-1P | Figures are percents, not amounts in {code}. In accounts and budget activity a negative percent is money out or owed and a positive percent is money in. A transaction or bill shows only out or in. Printed only when percentages only is on, in place of C-1. | SNAP-7.8, SNAP-7.10 |
| C-2 | In Net profit, Expenses, Debt paydown, Savings and Unreviewed transfers are shown as positive amounts when money went out. Net profit and Net cash flow can be negative. A negative Expenses line means refunds were larger than spending. A negative Savings line means more was withdrawn than saved. A negative Debt paydown line means more was borrowed than paid down. | CLS-6, ST-1.2, SNAP-5.4 |
| C-3 | A negative account balance is money owed. Liabilities is shown as a positive number. Net worth is Assets minus Liabilities. | ST-2, ST-10.6, SNAP-1.5 |
| C-4 | Net worth can change without Net profit changing: asset value updates, interest earned outside the budget, starting balances and reconciliation adjustments are not in Net profit. | CLS-2, ST-4, VAL-5.1, INT-10.3 |
| C-5 | Net profit is Income minus Expenses. Expenses include interest, fees and escrow, and refunds reduce them. Interest added to a loan is in Expenses although no money moved. Debt paydown (loan principal) and Savings are not Expenses and are not spending. | CLS-2, CLS-6, ST-1, INT-10.3 |
| C-6 | Net cash flow is Net profit, plus interest added to loans, minus Debt paydown, minus Savings. | CLS-6 |
| C-7 | Unreviewed transfers is money moved between a budget account and an account outside the budget with no category, or a transfer whose other side is missing. Positive means money left, negative means money came in. It is not in Net cash flow. | CLS-6, ST-10.2 |
| C-8 | Moving money between the user's own accounts is not spending. A card purchase is spending on the day it is made, and paying the card bill is moving money. | CLS-4 rows 4 and 5, CLS-8 |
| C-9 | Each transaction has a kind: income, expense, internal_transfer, debt_principal, savings_contribution, starting_balance or adjustment. Only income and expense count in Net profit. Use the kind, not the category name, to decide what is spending. | CLS-2, ST-1.1 |
| C-10 | A split transaction shows its total and its lines. The lines carry the kind. Do not count the total and the lines both. | CLS-1, CLS-4 row 1 |
| C-11 | A row with leg mirror repeats the other side of a transfer. Do not count it as a second movement. | CLS-1, CLS-4 |
| C-12 | The flags needs_review, misfiled, kind_conflict and unpaired mark rows that may be wrong. The flag no_cash marks interest added to a loan and is not a problem. The kind already says how the row is counted. | CLS-1 Flags, CLS-4 row 11a |
| C-13 | Budgeted is what was assigned to the envelope this month. Activity is the money through its category this month, negative when money went out. Available is the envelope balance: carried in plus Budgeted plus Activity. | actual-format section 5 |
| C-14 | A positive Available carries into next month. A negative Available carries only if Rollover is on. Otherwise it is taken from next month's To Budget. | actual-format section 5.6 |
| C-15 | Activity is not Net profit spending. Debt principal and savings envelopes show activity, and refunds count as positive activity. | CLS-9, TB-15.1 |
| C-16 | To Budget is money not yet assigned to an envelope. Negative means more was assigned than was available. To Budget = Budget income + From last month + Overspent last month (zero or negative) - Budgeted - Held for next month. | actual-format section 5.6, TB-1.1, SNAP-2.2 |
| C-17 | Budget income is what feeds To Budget, from the first income group only. It can differ from the Income line of Net profit. | CLS-9 |
| C-18 | Rows in an income group show Received. It is money in, not spending. | SNAP-2.5 |
| C-19 | Goals: Available is the goal envelope's balance this month. A goal marked Reached stays Reached after money is spent from it, shown as Reached → Spent. Suggested monthly is the amount to budget each month to reach the target by the target date. | DEBT-8, DEBT-8.1, DEBT-8.2 |
| C-20 | Pace uses the median of the last up to 3 complete months of budgeting for the goal. It is an estimate, not a promise. | FC-6 |
| C-21 | Bills, paychecks and scheduled transactions are not in any figure above until they post. A payment to a merchant is spending when it posts. A payment to a credit card or a transfer to savings is moving money. A payment to a loan is interest, escrow and fees (spending) plus principal (not spending). A scheduled deposit is not income until it posts. A bill's direction is out when a budget account pays it, even into the user's own card, loan or savings. It is in when money from outside the budget, or income, reaches a budget account. Anything else is move, such as money drawn back from savings outside the budget. Do not read direction from the amount's sign: a transfer written from the account that receives it has a positive amount, and its transfersTo is the account that pays. | CLS-4, DEBT-1, FIN-3, SNAP-4.3, SNAP-4.5 |
| C-22 | Missed means dated before today with no payment or deposit recorded. Due means dated today. Upcoming means dated after today. An amount of null varies. With percentages only on, the last sentence is not printed. | SNAP-4 |
| C-23 | The current month column in Net profit is incomplete. Do not compare it with a full month. | SNAP-5.2 |
| C-24 | Built from the user's own records as of {asOf}. Not audited. Not tax, legal or investment advice. | New wording, in the spirit of ST-3's footnote. Kept (SNAP-9, D-4) |
| X-1 | Amounts are rounded to the nearest {10 or 100} {code}, each on its own, so parts may not add up to totals and the formulas above hold only approximately. A figure shown as 0 may be a small amount. Printed only for rounding 10 or 100, never with percentages only. | SNAP-7.1 to SNAP-7.7 |
| X-2 | Payee names are replaced by Payee 1, Payee 2 and so on. The same payee has the same number throughout this document. | D87 |
| X-3 | Notes and memos are left out. | D87 |
| X-4 | Left out by the user: {list}. Totals and group figures still include them, so the items shown may not add up to them. | SNAP-0.8, SNAP-9 D-1 |
| X-5 | Transactions: showing {included} of {totalMatching} in the range, newest first, from {effectiveFrom} to {to}. Earlier rows are not listed. | SNAP-6.3 |
| X-6 | The CLS-12.20 notice, verbatim. | CLS-12.20 |
| X-7 | For each account type present among the listed accounts, "{type title}: {sentence}", with the ST-11.2 sentence verbatim. A type held only by left-out accounts is not printed. | ST-11.2, SNAP-0.8.1 |
| X-8 | A snapshot of the budget as of {asOfDate}. | SNAP-0.1 |
| X-9 | Accounts marked deleted are counted in balances. Their transactions are not listed. Printed only when a listed account is deleted. | SNAP-1.6 |
| X-10 | Amounts are not shown. Each figure is a percent of a base, to one decimal, each on its own, so percents may not add up to 100 and the formulas above hold only approximately. A figure shown as 0.0 may be a small amount. A percent has the sign of its figure. A percent shown as n/a, or left out, has a base of zero or less. | SNAP-7.8, SNAP-7.9 |
| X-11 | Bases: an account balance is a percent of total assets when positive and of total liabilities when negative. Liabilities and Net worth are a percent of total assets. Each budget month is a percent of that month's Budget income. Each Net profit column is a percent of that column's Income. Goals show progress only. Bills show no amounts. A transaction shows only whether money went out or came in. | SNAP-7.10 |
| X-12 | Transactions in a left-out account or category are not listed. A transfer to a left-out account shows no account name. | SNAP-0.8.1, SNAP-0.8.2 |
| X-13 | The user left out the transaction list. No transactions are listed, and that does not mean there were none. | SNAP-0.8.7 |
| X-14 | An account with a value-updated date has a balance equal to the value the user last stated on that date plus the entries since. It is not a live figure. | SNAP-1.3 |
| X-15 | A row with valueUpdate true is worked out from a value the user stated for an asset account: its change in value, or its starting balance when it is the first value. No cash moved. It cannot be edited or categorized. The user changes the account's value instead. | SNAP-6.4, VAL-3.9 |
| X-16 | An account with interest shows its rate in percent a year, where apr means the plain interest rate without fees. Balances do not include unpaid or waiting interest estimates. unpaidEstimate is money owed, shown as a positive number. | SNAP-1.3, INT-10 |
| X-17 | A row or line with estimate true holds our own estimate of interest and is already counted. The figure from the bank or lender may differ. | SNAP-6.4, INT-3.3 |
| X-18 | The user's fiscal year starts on {month} 1 and is named for the year it ends in: {name} is {first month} to {last month}. In this budget "this year" means the fiscal year. Veritas's tax summary and Wrapped use the calendar year. Printed only when the start month isn't January, for the fiscal year that holds `asOfDate`. It comes after X-17 and before X-6. Not built yet. | fiscal-year.md FY-3.6, FY-5.1 |

X-4 `{list}` is built from the counts of SNAP-0.8.4 and never from names: the accounts part, then the categories part, joined by " and ", each part left out when its count is 0, `1 account` or `n accounts`, `1 category` or `n categories`. X-4 is not printed when both counts are 0. X-12 is printed when the transaction list is present and at least one account or category is left out. X-10 and X-11 are printed together, only for percentages only. X-13 is printed when the transaction list is left out, and then X-5 and X-12 are not (SNAP-0.8.7). X-14 is printed when a listed account has `valueUpdatedOn`, and X-15 when a listed transaction row has `valueUpdate` true, so a snapshot without valuations carries neither and is unchanged. X-13 takes the place of X-12 in the snapshot's conventions. X-16 is printed when a listed account has `interest`, and X-17 when a listed row or split line has `estimate` true. X-14 to X-17, in that order, come after X-12 (or X-13) and before X-6, and in a bridge answer after X-3 (SNAP-0.10.1). They are data lines and not setting lines: no setting turns them off, because a stated value read as a live balance, or an estimate read as a recorded figure, is a defect in any mode.

Examples (tests): a snapshot with no settings on carries C-1 to C-24, X-7 and X-8 and none of X-1 to X-6 or X-9 to X-12. A snapshot with rounding 10 and hidden payees adds X-1 and X-2. A truncated list adds X-5 with the numbers of T-4. Two accounts and three categories left out add X-4 reading `Left out by the user: 2 accounts and 3 categories. Totals and group figures still include them, so the items shown may not add up to them.` and X-12. One category left out reads `Left out by the user: 1 category. ...`. Percentages only carries C-1P in place of C-1, X-10, X-11, and neither X-1 nor C-1. A snapshot with one valued account adds X-14, and one that lists a value-update row adds X-15. A listed account with interest adds X-16, and a listed row still estimated adds X-17. A snapshot with the transaction list left out adds X-13 and neither X-5 nor X-12.

## SNAP-9 Decisions

Ryan decided D-1 to D-6 on 2026-12-06 and D-7 to D-10 on 2026-12-17. D-11 and D-12 are Fred's rulings of 2026-12-17, made at Ryan's request. Each entry records the ruling and, where it helps someone reopen the question, the alternative that was not chosen.

- **D-1 Totals when something is left out. Decided 2026-12-06 (Ryan): the default.** Totals still include the left-out item, and X-4 says so. The alternative was to omit every total the item feeds (assets, liabilities, net worth, group totals, Net profit lines). It protects the left-out item better, because a total minus the visible parts reveals it, and it costs the AI most of its summary figures.
- **D-2 Default transaction range. Decided 2026-12-06 (Ryan): the default.** The current month plus the two before it, through `asOfDate` (SNAP-6.2). The alternative was the 90 days ending `asOfDate`.
- **D-3 "Percentages only" redaction. Decided 2026-12-06 (Ryan): not in Phase 1. Closed 2026-12-16: ships in D87 phases 2 and 3, as SNAP-7.8 to SNAP-7.15.** It needed its own rules for the denominator and for what a share reveals (the R-WRAP-2 idea, FC-8 redaction mode), and a ratio of two figures can leak one of them when the other is shown. The answer is one base per section, never printed (SNAP-7.10, SNAP-7.12).
- **D-4 Line C-24. Decided 2026-12-06 (Ryan): keep it.** The wording is new, not taken from a spec, and stays as written in SNAP-8.
- **D-5 Goal ETA. Decided 2026-12-06 (Ryan): no ETA, pace state only (SNAP-3.6).** To reopen: the core adds FC-6's optimistic and pessimistic months to `GoalPace` first, and this file shows the range.
- **D-6 Bills that pay a loan. Decided 2026-12-06 (Ryan): carry `transfersTo` with the account type and print C-21 (SNAP-4.5).** To reopen: the better figure is the split of the payment into interest, escrow, fees and principal, which FC-2 already computes for the forecast. Exposing it per occurrence is a core read to add, and it would replace the sentence.
- **D-7 Percentages only, scope. Decided 2026-12-17 (Ryan), ruled 2026-12-16.** Shares cover accounts, the budget and Net profit. Goals, bills and transactions show no amounts and no shares (SNAP-7.10). Alternatives: list no transactions at all in percent mode (more private, but the AI then cannot suggest categories), or share each transaction of the month's income (joins two sections on one hidden figure). Also, one decimal (tenths), as R-WRAP-2, not whole percent.
- **D-8 A left-out account's transfers. Decided 2026-12-17 (Ryan), ruled 2026-12-16.** Rows in visible accounts that move money to or from a left-out account stay, with the counterpart marked `leftOut` and nameless (SNAP-0.8.1). The alternative is to drop them, which hides more and leaves a visible account that does not reconcile and a Net profit that counts rows nobody can see.
- **D-9 A group with every envelope left out. Decided 2026-12-17 (Ryan), ruled 2026-12-16.** The group is removed whole (SNAP-0.8.2), because its figures would be the left-out figures.
- **D-10 Row removal for left-out categories. Decided 2026-12-17 (Ryan), ruled 2026-12-16.** A transaction in a left-out category is removed, and a split with any left-out line is removed whole (SNAP-0.8.2), not shown with a blank category. Net profit still counts it (D-1).
- **D-11 A derived value-update row. Ruled 2026-12-17 (Fred).** It carries `valueUpdate: true` and no payee, no pseudonym and no notes (SNAP-6.4), and the classification is not changed. Alternatives not chosen: a payee "Value update" (it is not a payee, and X-2 would have to decide whether to rename it), and a new `kind` (CLS-7 is the one classification, and a second source of kind would let a report disagree with it).
- **D-12 A left-out transaction list. Ruled 2026-12-17 (Fred).** The answer says so in X-13 and carries no `rows` key and no count (SNAP-0.8.7, SNAP-0.10.5). The alternative, `rows: []` with `leftOut: true`, was not chosen because an empty array is a statement that there are none (SNAP-0.6, absent is not zero), and a model that skips the flag draws the wrong conclusion.
