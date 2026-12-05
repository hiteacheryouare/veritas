# Debt, loans and goals (R-DEBT-1..3, R-XFER-4, R-GOAL-1/4, edge case 8)

Status: draft for Gate 0. Owner: Fred. Builds on classification.md (CLS-n) and statements.md (ST-n). Amounts are integer cents.

Envelope budget math (To Budget, carryover, overspending, hold) is Actual's and is not redefined here. Where this file moves budget money it calls Actual's own move (`reference/actual/packages/loot-core/src/server/budget/actions.ts:643-677`, `transferCategory`).

## DEBT-1 Definitions

| Term | Meaning |
|---|---|
| Loan account | An off-budget account that is a liability. Its balance is negative (-980000 means $9,800.00 owed). `veritas_account_meta.kind = liability`. |
| Loan metadata (R-DEBT-1, all optional) | `rate_bps` (annual rate in basis points, integer, 980 = 9.80%), `payment_cents`, `payment_day` (1-31), `lender` (payee). |
| Outstanding principal | `-balance` of the loan account as of the day before the payment date, counting every live row, in cents, never below 0 (a positive, overpaid balance gives 0). Another payment on the same date is not counted. When editing a payment, its own counterpart is dated that day, so it is excluded. The default is computed for the payment date shown, so for a new payment it is the day before today until the user changes the date. |
| Loan payment | One payment from an on-budget account to the lender, made of parts: principal, interest, escrow, fees. |
| Payment total | Money that left the paying account. Equals the sum of the parts. |

## DEBT-2 Meaning of each part

| Part | Kind (CLS-2) | Category kind | Where the money goes | Net worth effect |
|---|---|---|---|---|
| Principal | `debt_principal` | `debt_principal` | Transfer to the loan account, so the liability shrinks | 0 (cash down, debt down) |
| Interest | `expense` | `expense` (e.g. "Loan interest") | Lender, leaves the books | negative |
| Escrow | `expense` | `expense` (e.g. "Property tax and insurance") | Servicer holds it for bills it pays for you | negative |
| Fees (late, origination) | `expense` | `expense` (e.g. "Loan fees") | Lender | negative |

Rules:

- **DEBT-2.1** Principal, interest, escrow and fees are integers >= 0. The sum must equal the payment total exactly. The wizard computes principal as the remainder, so a leftover cent can never go missing: `principal = total - interest - escrow - fees`.
- **DEBT-2.1a** When a payment total is allocated to parts, as in a forecast (forecasting.md FC-2), it covers interest first, then escrow, then fees, then principal. Principal is what is left, floored at 0.
- **DEBT-2.2** Principal must not be negative. If a payment is smaller than its interest, escrow and fees together, the wizard blocks and says so, naming the shortfall in the budget's currency format (CLS-12.3). Example, in cents: total 5000, interest 3000, escrow 4000 and no fees leave 5000 - 7000 = -2000 for principal, so the wizard says "This payment is $20.00 less than its interest, escrow and fees." When the budget's number format hides fractions (`hideFraction`, as in every new 0-place budget, CLS-12.3), the shortfall is rounded **up** to the next whole major unit, never to nearest, so the message never understates what is missing. The rounding is for display only, and the block still tests the exact integers. Example, in cents: total 5000, interest 3000, escrow 4001 and no fees leave a shortfall of 2001, shown as "$20.01" with fractions and as "$21" with fractions hidden. A shortfall of exactly 2000 shows "$20.00" with fractions and "$20" with fractions hidden. A shortfall of 1 shows "$1", not "$0", so a blocked payment never says it is short by nothing. Unpaid interest added to the loan balance is recorded by the user as an `adjustment` on the loan account (a non-cash change), never as a negative principal.
- **DEBT-2.3** Principal larger than outstanding principal is a warning, not an error (a refund or escrow credit can explain it). The loan balance would turn positive and the account is listed as an asset that day by ST-2 (the side follows the sign of the balance, whatever the metadata says). The wizard shows "This pays off the loan and leaves a credit of $X".
- **DEBT-2.4** Net Profit sees interest, escrow and fees as expenses and principal as Debt paydown (ST-1). Escrow is its own category and never lands in principal or interest.
- **DEBT-2.5** Escrow is booked as an expense when paid to the servicer (simple, matches how a household budgets). It is not modeled as an off-budget escrow asset in v1. Resolved by Ryan at Gate 0 (FIN-3 in classification.md CLS-11). The alternative is an off-budget escrow asset account.
- **DEBT-2.6** Interest is booked when paid. Interest accrued but unpaid is not recorded. The loan balance the user sees moves only by principal, so it can differ from the lender's statement by accrued interest. This is a stated simplification of D7.

## DEBT-3 Pre-fill from the last payment (R-DEBT-2)

Order of sources for the wizard's defaults:

1. The most recent loan payment to this loan account (the last row of kind `debt_principal` in this loan account, grouped with its sibling parts), read as described below: `total`, `interest`, `escrow`. `fees` is never pre-filled.
2. If no earlier payment exists, `payment_cents` from the loan metadata as the total, with interest left blank and escrow 0. If `rate_bps` is set, DEBT-4's estimate is shown beside the interest field as a hint the user can accept, and is never pre-filled.
3. Otherwise nothing is pre-filled.

**Reading the last payment's parts.** Which expense line is interest, escrow or fees is recorded when the wizard writes the payment, in `veritas_loan_payment_part` (DEBT-6 A.7). It is never inferred from position, category or name (CLS-3.4). A mapping row counts only while its line is live, is an expense child of that payment, and the payment is live. `principal_last` is the `debt_principal` child in every case below.

- **With no expense lines** (a principal-only payment, however it was made). There is nothing to identify, so there is nothing to misread and no mapping is needed. The payment is read as it is: `total` is `principal_last`, `interest` is blank and `escrow` is 0, and `from` and the principal category come from the last payment. It does not fall back to the loan's `payment_cents`, because the user's last payment is the better suggestion.
- **With a usable mapping.** `interest` is the mapped interest line's amount, or blank when there is none. `escrow` is the mapped escrow line's amount, or 0. `fees` are never pre-filled. The pre-filled `total` is `principal_last + interest + escrow`, with a blank interest counting as 0, never the last payment's total, so a late fee is never carried into the next payment and principal can only pre-fill as `principal_last`. Each part's category is its mapped line's category.
- **With expense lines and no usable mapping** (the payment was made in Actual, imported, or written by an older Veritas, or its mapped lines are gone). No expense line is read. `total` is the loan's `payment_cents`, `interest` is blank and `escrow` is 0. With no `payment_cents`, nothing is pre-filled. `from` and the principal category still come from the last payment.
- **An unmapped expense line is ignored**, whatever its position in the split.

Examples L-5b, L-5c, L-5d and L-5e below.

Then `principal = total - interest - escrow - fees` (DEBT-2.1). If principal exceeds outstanding principal (DEBT-1, as of the day before the payment date shown), principal is capped at outstanding principal and the total is reduced by the same amount (a final, smaller payment). The user can overwrite every field.

The date defaults to today. The category fields default to the categories used by the last payment.

## DEBT-4 Interest estimate (a hint, never a default)

When `rate_bps` is set the wizard shows "About $X of this is probably interest". It is never written without the user accepting it.

`estimate = round_half_up(outstanding_principal * rate_bps / 120000)`

- `120000 = 10000 (basis points per 1.0) * 12 months`.
- Rounding: half up to the nearest cent. The estimate is only a hint, so there is no leftover to allocate. The stored split always comes from the user's entered interest, with principal as the remainder (DEBT-2.1).
- Real lenders use day counts and rate changes. The user's number wins and is stored as entered.

## DEBT-5 Worked examples

Standard payment: $400 = $320 principal + $80 interest. Loan balance -980000, `rate_bps` 980, payment from CHK.

| Case | Inputs | Expected |
|---|---|---|
| L-1 Standard split | total 40000, interest 8000 | principal 32000. Loan balance -980000 -> -948000. CHK -40000. Net Profit: expense 8000. Debt paydown 32000. Net worth change from the payment: -8000 |
| L-2 Estimate | outstanding 980000, rate 980 bps | 980000 * 980 = 960400000. 960400000 / 120000 = 8003.33. Estimate **8003**. Stored split uses the user's 8000 |
| L-3 Pre-fill from last payment | last: total 40000, interest 8000, escrow 0 | wizard shows total 40000, interest 8000, principal 32000. For the next payment the hint on balance -948000 is 948000 * 980 / 120000 = 7742 exactly (hint only) |
| L-4 Escrow | mortgage payment total 200000 = interest 100000 + escrow 40000, remainder principal 60000 | expense 140000. Debt paydown 60000. Loan balance moves by 60000. Net cash flow effect -200000 |
| L-5 Fee | total 40000 + late fee 2500 = 42500, interest 8000 | principal = 42500 - 8000 - 2500 = 32000. Expense 10500 |
| L-5b Pre-fill after a fee | last payment is L-5, written by the wizard: children principal 32000, interest 8000, fee 2500 (no escrow), mapped as interest and fees | pre-fill interest 8000, escrow 0, fees blank, total 32000 + 8000 + 0 = 40000, principal 32000. The fee is not carried and the last total 42500 is never used as principal's base |
| L-5c Pre-fill after escrow and a fee | last payment written by the wizard: children principal 32000, escrow 4000, fee 500, no interest (0 is omitted), mapped as escrow and fees | pre-fill interest blank, escrow 4000, fees blank, total 32000 + 0 + 4000 = 36000, principal 32000 |
| L-5d Pre-fill after a payment made in Actual | last payment made in Actual: principal 32000 and one expense child 8000, no mapping rows. Loan `payment_cents` 40000 | no expense line is read. Pre-fill total 40000, interest blank, escrow 0. `from` and the principal category come from the last payment. With no `payment_cents`, nothing is pre-filled |
| L-5e Pre-fill after a principal-only payment | last payment (the wizard's or Actual's): principal 32000 and no expense line. Loan `payment_cents` 40000 | no mapping is needed. Pre-fill total 32000 = `principal_last`, interest blank, escrow 0. The loan's 40000 is not used. `from` and the principal category come from the last payment |
| L-6 Extra principal | total 50000, interest 8000 | principal 42000. All of it is debt paydown. Expense 8000 |
| L-7 Final payment | outstanding 20000, pre-fill total 40000, interest 100 | principal capped at 20000, total becomes 20100, loan balance 0 |
| L-8 Overpay | principal 25000 on outstanding 20000 | warning. Loan balance +5000, moves to assets. Net worth unchanged by the payment |
| L-9 Payment below interest | total 5000, interest 8000 | blocked (principal would be -3000) |
| L-10 Zero-history loan | no loan metadata, no earlier payment | nothing pre-filled, wizard asks for total and interest |

## DEBT-6 Payment storage (verified in P0.4)

The wizard produces one `LoanPayment { account, date, payee, parts[] }`, stored as a split parent with a transfer child. Classification is CLS-4 rows 6 and 13.

Rows for L-1 (CHK paying 40000, parts principal 32000, interest 8000):

| Row | Account | Amount | Detail |
|---|---|---|---|
| Parent | CHK | -40000 | `isParent = 1`, payee = lender, no category |
| Child 1 | CHK | -32000 | payee = the loan account's transfer payee, category Loan principal (kind `debt_principal`), `parent_id` = Parent |
| Child 2 | CHK | -8000 | payee = lender, category Loan interest, `parent_id` = Parent |
| Counterpart | LOAN | +32000 | created by Actual's transfer logic for Child 1, `transferred_id` links to Child 1, no category |

With escrow (L-4) Child 3 is the escrow expense. Escrow and fees are children with expense categories, never transfers.

Rules:

- **A.1** Children sum to the parent: 32000 + 8000 = 40000 (audit rule, R-REL-2).
- **A.2** Editing the payment replaces the children and the counterpart in one SQLite transaction (R-REL-1, R-XFER-3). Deleting the parent tombstones the children and the counterpart.
- **A.3** Register shows one payment row "Loan payment -$400.00" expandable to its parts. The principal child renders `-> To Car Loan` (R-XFER-2). Any register row can also carry the "estimate" tag, a flag from the core (`RegisterRow.isUnconfirmedEstimate`) that the shell only draws, defined in forecasting.md FC-2 (Register estimate marker).
- **A.4** Confirmed in Actual: `addTransfer` refuses only split parents (`reference/actual/packages/loot-core/src/server/transactions/transfer.ts:48-54`); a child with `transferred_id` and a standalone counterpart is tested at `transfer.test.ts:172-219`.
- **A.6** Budget activity (Actual's math, kept as is): the principal child is on-budget with a category, so it is spending in that envelope (`reference/actual/packages/loot-core/src/server/budget/base.ts:133-149`). The "Loan principal" envelope must be funded each month or it shows overspent, while reports show Debt paydown, not an expense (classification.md CLS-9). The wizard offers to budget the payment's principal into that envelope, and the pre-fill principal (DEBT-3) is the suggestion for that envelope (forecasting.md FC-5). The offer is `fundPrincipal`, and it follows Actual's `transferAvailable` (`reference/actual/packages/loot-core/src/server/budget/actions.ts:578-593`):
  - **Clamp.** The amount funded is `max(0, min(amount, to_budget))`, with `to_budget` the month's To Budget at the moment of the call (`actions.ts:589`). The category's budgeted amount becomes its old budgeted amount plus the clamped amount (`actions.ts:591-592`). Example, in cents: principal 32000 and To Budget 20000 fund 20000. To Budget -5000 funds 0, so the cell is unchanged. A negative amount funds 0, never takes money out. The amount is the principal row's magnitude `P`, exactly, in every currency (D83, CLS-12.18 rule 5): nothing is converted or rounded before the clamp. Example, yen, in cents: `P` 3204950 (¥32,049.50) and To Budget 5000000 fund 3204950, and the envelope ends at 0.
  - **No movement note.** `transferAvailable` calls `setBudget` only and never `addMovementNotes` (`actions.ts:578-593`; the note is written by `transferCategory`, `actions.ts:643-677`). `fundPrincipal` writes no note on the envelope or the month. A fund of 0 changes nothing the user can see.
  - **Refused on an edited payment.** `fundPrincipal` is offered only when the payment is first created. Editing a payment (A.2) never offers it and never funds, because the replaced principal row may already have been funded, and nothing records what an earlier save funded, so "fund the difference" cannot be known and a second fund could double it. The user can still change the envelope on the Budget screen.
  - **Funds the row actually written.** The category funded is the category of the principal child that was written for this payment (Child 1), read back from that row. It is not the default "Loan principal" category. If the user picked another category for the principal row, that category is funded. With several loans in one payment, each principal row funds its own category, in order, and each call clamps against the To Budget left by the one before it.
  - **The payment flow is told the amount, and shows it when the fund was clamped.** `fundPrincipal` returns the amount actually funded, and the payment flow shows "Funded {funded} of {asked}" only when `funded` is less than `asked`. When nothing was clamped no line is shown. A clamped fund is therefore never silent.
    - **Both figures are on the one scale (D83).** `asked` is `P`, in every currency. `funded` is `max(0, min(asked, to_budget))`. Both are printed with the budget's places in its currency format (CLS-12.3), so a display rounds and the stored amounts do not. Example, yen, in cents: `P` 3200000 gives `asked` ¥32,000, and with To Budget at 2000000 the line reads "Funded ¥20,000 of ¥32,000". In USD, `P` 32000 and To Budget 20000 read "Funded $200.00 of $320.00". With To Budget of 40000 the fund is whole and no line is shown. A fund of 0 reads "Funded ¥0 of ¥32,000"/"Funded $0.00 of $320.00".
  - The funded month is the month of the payment's date.
- **A.5** Deleting the *loan-side* counterpart does not delete the child. Actual unlinks it (payee and `transferred_id` set to null, `transfer.ts:103-111`), leaving an ordinary categorized child. R-XFER-3 "deleting one side deletes both" therefore holds from the checking side only. Veritas, deleting the loan-side row, must either delete the whole payment (parent, children) after confirmation or accept the unlink. Recommendation: confirm, then delete the whole payment in one SQLite transaction. When a payment pays more than one loan, deleting any loan's side deletes the whole payment, and the confirm names every other line it will remove.
- **A.7** **Which line is which (DEBT-3).** The wizard writes one `veritas_loan_payment_part (id, payment, line, part, tombstone)` row for each interest, escrow or fees line, in the same SQLite transaction and the same undo step as the payment. `payment` is the split parent, `line` is the child's transaction id and `part` is `interest`, `escrow` or `fees`. Principal needs no row: it is the `debt_principal` child (CLS-4). An edit (A.2) tombstones the old rows and writes new ones for the new children. A mapping never changes classification: CLS-4 stays category-kind based, so a line's meaning in reports comes from its category, not from this table. Actual ignores the table, and a mapping row whose line is gone or no longer an expense child of a live payment simply stops counting (DEBT-3). Example, in cents: L-5 writes children principal 32000, interest 8000 and fee 2500, and two mapping rows: `interest` for the 8000 line and `fees` for the 2500 line.

## DEBT-7 Credit cards (R-DEBT-3)

Cards are on-budget liability accounts. Spending counts at swipe date.

| Event | Rows | Kind | Effect |
|---|---|---|---|
| $50 grocery swipe | VISA -5000, category Groceries | `expense` | Groceries expense 5000 in the month of the swipe |
| Pay the card | CHK -5000 and VISA +5000, transfer | `internal_transfer` both | No Net Profit effect. CHK down, VISA up |
| One payment covering two statements | CHK -10000 / VISA +10000 covers Jan statement 7500 + Feb swipe 2500 | `internal_transfer` | No spending. The two swipes counted once each, in their own months |
| Refund to the card | VISA +1500, category Clothing | `expense` | Reduces expenses (CLS-8 C-1) |
| Card interest or annual fee | VISA -2000, category "Card interest" | `expense` | Expense (interest is a cost) |
| Cash advance | VISA -10000 and CHK +10000, transfer | `internal_transfer` | Not income and not spending. Debt up |
| Pay card from off-budget savings | SAV -5000 / VISA +5000, transfer, category kind `savings` on the VISA row | `savings_contribution` (a withdrawal) | Savings contributions -5000, Net cash flow +5000, VISA balance up 5000. Never income, never spending |

## DEBT-8 Goals

These are the finance rules for goals (R-GOAL-1, R-GOAL-4, edge case 8). Envelope math is Actual's.

A goal may carry an optional icon, an SF Symbol name or one emoji, stored in `veritas_goal.icon`. It is a label only: setting or clearing it moves no money and changes no status, ETA, suggestion or report, and closing a goal keeps it.

### Definitions

| Term | Meaning |
|---|---|
| Goal | A category in a Goals group with `veritas_goal(target_cents, target_date?, status, reached_month?, closed_month?, released_to?, released?, activity_seen_through?, activity_seen_total?, close_month_dismissed_available?)`. The last three are GOAL-6's dismiss fields (D72). Category kind `expense` (CLS-3.3). Actual cannot express target dates. It can hold the target amount as a long-term goal (`goal_def` with `template_settings.source = "ui"`, or `zero_budgets.goal` with `long_goal = 1`), and shows progress only when its experimental goal-templates flag is on. Veritas never depends on that display. |
| Available | The goal category's available balance for a month from Actual's envelope sheet (`leftover-<category>`). Not recomputed by Veritas. |
| Status | Stored in `veritas_goal`: `active`, `reached` or `closed`. It moves forward, and the one way back is a re-target (see DEBT-8.2, D71). `reached_month` is stored with it and kept as history. "Spending to date" is the sum of the category's net spending (CLS-6 `expense_total`) through today, so a row dated after today is not counted until its date, shown once status is `reached` or `closed` and spending exists. It is a figure, not a state. The Goals screen must read it from CLS-6 `expense_total` for the goal's category, never from the envelope sheet's spent cells, so every report agrees. It is not clamped at 0: refunds can make it negative, ST-1.2 says a negative total is shown and never clamped, and it is shown with a true minus in a neutral tone. "Spending exists" means the net is not 0. The Reached → Spent state never reads this figure, only `available` (DEBT-8.2). The card text "Reached → Spent" is a state, defined only in DEBT-8.2. |
| Progress ("X of target") | The card's amount beside the target. For an `active` or `reached` goal, X is the goal's `available` this month, shown as it is (it can be negative). For a goal in the state Reached → Spent, X is the target, so the card reads "$850 of $850" and not the smaller figure left after spending. A `closed` goal shows no progress. The bar's fill is X divided by the target, held between 0 and 0.99 for an `active` goal, so 100% means reached and only a `reached` goal (including Reached → Spent) shows 100%. Example: target 85000 and `available` 85000 on an active goal that has not yet been marked reached shows 99%, and 100% once the status is `reached`. Example, in cents: target 85000, `available` 30000 reads "$300 of $850", `available` 85000 reads "$850 of $850", and after 40000 is spent from a reached goal it still reads "$850 of $850" with the state "Reached → Spent". |
| Carry | `available - budgeted(M)` for the goal in month `M`: money already in the envelope before this month's contribution. Because `available` already includes this month's spending in the goal, carry is net of it. |
| Months left | Number of budget months from the current month `M` through the target month, counting both, minimum 1. "Due in N months" means the target date falls in month `M + N - 1`, so the current month is month 1. The UI stores the target date, tests use any date in that month. No target date: no suggestion. |

### DEBT-8.1 Monthly suggestion (R-GOAL-1)

`remaining = max(0, target - carry)`. `monthly = ceil(remaining / months_left)`.

Carry excludes this month's own budgeted amount, so following the suggestion does not change it: after budgeting 25000 in January, carry is still 0 and the suggestion is still 25000.

- Rounding: ceiling, so the target is reached on time. The earlier months are rounded up, so the last month contributes less: `min(monthly, remaining after the earlier months)`. For month k, contribution = `min(monthly, remaining - (k-1) * monthly)` floored at 0. Goal suggestions stay in cents and are not rounded to whole dollars.
- Example G-1: target 150000, carry 0, current month 2027-01, target date 2027-06-15 ("due in 6 months": June is month 1 + 6 - 1). Months left 6. `monthly` **25000**. Total over six months 150000. The same goal with target date 2027-07-15 has 7 months left and suggests 21429.
- Example G-1b: January budgeted 25000, available 25000, so carry 0, still **25000**. In February, with 25000 carried and 25000 budgeted again, carry is 25000, `remaining` 125000, months left 5, monthly 25000.
- Example G-2: target 100000, months left 3, available 0: monthly **33334**, schedule 33334, 33334, 33332. Sum 100000.
- Example G-3: remaining 1, months left 3: monthly 1, schedule 1, 0, 0.
- Example G-4: carry >= target: remaining 0, suggestion 0.
- Example G-5: target date already passed, remaining 50000: months left 1, monthly 50000.

### DEBT-8.2 Lifecycle (R-GOAL-3)

`active` -> `reached` -> `closed`. The state is stored and moves forward. The only way back is a re-target, which returns a reached goal to `active` (D71, amending R-GOAL-3). Closing is never undone by a re-target: a closed goal is reopened first.

- **active to reached.** After every command that can change the goal's `available` (budget edit, move, transaction in or out of the category), Veritas checks `available >= target` for the current month and, if true, sets `reached` in the same SQLite transaction (R-REL-1), and sets `reached_month = M` only if it is not already set, so the first reached month stays as history across a re-target and a second reach. Imported goals with no stored state are backfilled once: `reached_month` is the first month-end where Actual's `available >= target`.
- **Spending never reverts it.** Buying the laptop for 148000 drops `available` to 2000, but status stays `reached` and the card reads "Reached → Spent" (PLAN section 10). **Spent** means status `reached` with `available < target`. A spent goal gets no refill suggestion and no ETA (D66, GOAL-10). With `available >= target` the card reads "Reached".
- **closed.** Set by Close goal (DEBT-8.3), from `active` or `reached`.
- **Reopen.** Unhides the category and sets the status from the money, with the same test as active to reached: `reached` if `available >= target` for the current month, else `active`. `reached_month` is not touched. Nothing else, except that a goal whose category was given a non-expense kind while it was closed cannot be reopened until the category is an expense category again (CLS-3.3). Closing releases the goal's money (DEBT-8.3), so a reopened goal normally has `available` near 0 and comes back `active`, with its suggestion and ETA. Why this rule and not "restore the status it had when closed": status then always follows what the envelope holds now, one test serves both transitions, no extra stored field is needed, and a goal cannot be left reading "Reached → Spent" and silently suppressed (GOAL-10) merely because it was once reached. Spending still never reverts `reached` by itself.
- **Re-target (D71).** The user sets a new target (and, optionally, a date) on the same goal. That updates the one `veritas_goal` row: the new target and date, and status `active`. `reached_month` is kept unchanged as history, so Wrapped counts the goal once, in the year it was first reached, and a later second reach does not change it or count again. The goal then gets suggestions and an ETA like any active goal (DEBT-8.1, FC-6). A closed goal is not re-targeted: reopen it first (DEBT-8.2, Reopen), then re-target.

Actual representation (Ryan's choice at Gate 0): Veritas writes a note line `#goal <amount>` on the category, in major units with at most two decimals and no thousands separator (for 150000 cents: `#goal 1500.00`, and in a yen budget 3000000 gives `#goal 30000.00`, the same rule on the one scale, CLS-12.15; Actual's grammar `goal-template.pegjs:29,90,96` per `docs/actual-format.md`), and writes `zero_budgets.goal` = target in cents with `long_goal` = 1 for the current month and each later month Veritas creates. Rules: only one `#goal` line per category; Actual's template apply nulls `goal_def` for categories whose notes lack the line, so Veritas keeps the line when it edits notes; Actual shows progress only behind its experimental goal-templates flag; target dates exist only in `veritas_goal`. Closing a goal leaves the note line and the existing rows untouched.

### DEBT-8.3 Close goal and release leftover (R-GOAL-4, edge case 8)

Let `M` be the current budget month and `L` the goal's **available** at the end of `M` as Actual's envelope math reports it (so carryover and spending are already included).

| Leftover | Action in month M | Result |
|---|---|---|
| `L > 0` | Move `L` from the goal to the envelope the user picks (or To Budget), using Actual's `transferCategory` semantics: goal budgeted amount `-= L`, destination budgeted amount `+= L` | Goal available 0 |
| `L = 0` | No move | Nothing changes |
| `L < 0` (overspent goal) | Move `|L|` from the user's chosen envelope to the goal: chosen budgeted amount `-= |L|`, goal budgeted amount `+= |L|` | Goal available 0. Chosen envelope's available falls by `|L|` |

Rules:

- **GOAL-1** Closing never writes, edits, deletes, re-categorizes or re-files a transaction. The only writes are budget amounts of month M (the two budget cells), the goal status and the category's `hidden` flag, plus the later months' budget cells only when the user checks GOAL-10's "Also move those". A diff of `transactions` before and after is empty.
- **GOAL-2** Budget amounts may go negative as a result (e.g. goal budgeted 0 in M and `L = 2000` makes it -2000). Actual's `setBudget` does not clamp (`actions.ts:126-153`). VERIFY in P0.4 against the oracle that no later step rejects negative budgeted amounts.
- **GOAL-3** A negative release can overspend the chosen envelope. Veritas does not block it. The sheet shows "Dining will be $X over" before confirmation and offers to pick a different envelope.
- **GOAL-4** Months before `M` keep their budget amounts. Months after `M` start from available 0 for the goal, so nothing carries.
- **GOAL-5** Past reports keep the goal's spending in its own category (R-GOAL-5, R-REP-3). Hiding changes nothing historical.
- **GOAL-6** (D72) If a transaction is categorized to a closed goal later, no release happens. The goal shows "Closed goal has new activity". The user may reopen the goal, move the budget by hand, or dismiss the notice. **Detection.** Veritas stores no entry time for a transaction, so the envelope is the evidence. A closed goal has new activity when (A) its envelope does not end the close month at 0 (the close leaves it at exactly 0, DEBT-8.3), or (B) any month after the close month in which the category's net activity is not 0. A month's net activity is the sum of the stored amounts of the live transaction rows in the category in on-budget accounts that month, split parents excluded, so a split's children count by their own category and the parent never does. A budget edit in the close month also moves its balance, so it shows as (A) until corrected, which is intended. Limit: spending dated before the close month is detected only if its effect is carried into the close month. Spending that is not carried into the close month (for example an earlier month that ended overspent with no carryover) is not detected. A purchase and an equal refund in the same month, in any month and dismissed or not, net to zero, so they raise no notice and leave the stored total unchanged. An exact test would need a stored snapshot of the category's spending at close, which v1 does not keep.
  - **Dismiss.** The notice has a Dismiss button. Dismissing never moves money and never changes the goal's status, its budget cells or any transaction. It writes three nullable fields on `veritas_goal`, all "not set" by default: `activity_seen_through`, a year-month, the latest month from the close month on whose net activity in the category is not 0 (the close month itself if there is none); `activity_seen_total`, an integer, the sum of the stored amounts of the category's activity rows from the close month through `activity_seen_through` at the moment of dismissing; and `close_month_dismissed_available`, an integer, the close month's ending available as stored at the moment of dismissing (set only when (A) was showing).
  - **What brings the notice back.** (B) shows when a month later than `activity_seen_through` has net activity that is not 0, or when the category's total activity from the close month through `activity_seen_through` no longer equals `activity_seen_total`. So a second purchase in an already dismissed month, or a transaction backdated into that range, brings the notice back. (A) shows when the close month's ending available is not 0 and is not equal to `close_month_dismissed_available`. Both sides are computed from the sheet and the stored value, so it does not matter who made the edit (Veritas, Actual, an import or a transaction dated in the close month). A change from one dismissed non-zero amount to a different non-zero amount brings the notice back directly, without passing through 0.
  - **What clears it.** Moving budget by hand clears (A) when the close month ends at 0. Dismiss clears (A) and (B) as above. Reopening the goal clears the notice, and resets `activity_seen_through`, `activity_seen_total` and `close_month_dismissed_available` to not set. Re-targeting is refused while the goal is closed (DEBT-8.2), so it never needs to.
- **GOAL-7** The move writes Actual's usual movement note, as `transferCategory` does (`addMovementNotes`, `actions.ts:669-675`), so Actual shows the same history. WS-ENGINE owns parity.
- **GOAL-8** Releasing an overspent goal against To Budget (`L < 0`, source To Budget) is allowed and unclamped: goal budgeted amount `+= |L|`, To Budget falls by `|L|` and may go negative (overbudgeted, which Actual carries forward). Actual's own helpers clamp to To Budget or write a junk row, so Veritas writes the budget cell directly and the movement note (GOAL-7). The sheet warns "To Budget will be $X over" before confirmation, as in GOAL-3. The goal always ends at available 0.
- **GOAL-9** The `reached_month` backfill for imported goals scans months up to and including the current month only: the first month whose available is at least the target (the current month counts as soon as it is). Budget amounts planned for future months never mark a goal reached.
- **GOAL-10** (D66) **A spent goal is not nagged, and closing shows later budget.**
  - A goal with status `reached` and `available < target` reads "Reached → Spent" (the only definition of that state; see DEBT-8.2). It has no refill suggestion (FC-5 reads "{Goal}: reached, keeping ${current budgeted}") and no ETA (FC-6). It gets them again after a re-target (DEBT-8.2).
  - Before the user confirms Close goal, the sheet lists the goal category's budgeted amounts in months after `M`: "{Goal} has {total} budgeted in {n} later months. It stays in the hidden envelope unless you move it." Months whose budgeted amount is 0 are not counted.
  - An unchecked option, "Also move those to {destination}", makes one budget move per later month with a non-zero amount, in the same command and SQLite transaction as the close, using the same destination and Actual's `transferCategory` semantics (GOAL-7 movement note per move): for each later month `m` with budgeted amount `b`, goal budgeted `-= b` and destination budgeted `+= b`. To Budget as destination only lowers the goal's cell. A negative `b` moves the other way. No transaction is touched (GOAL-1 still holds: these are budget cells).
  - Left unchecked, only month `M` is written (GOAL-1), and each later month with a non-zero amount in the closed goal's envelope shows the flag "Closed goal has budget". The flag goes away when the amount is 0. Nothing else changes.
- **GOAL-11** **Turn an envelope into a goal (Ryan, 2026-12-05).** The Budget screen's right-click item **Turn into Goal**, on every envelope that has no `veritas_goal` row. It is one command, one SQLite transaction and one undo step, "Turn into Goal". The upgrade wizard's conversion (b) (MIG-4) is the same operation for the items it lists. No budget amount changes, no money moves and no transaction is touched: a diff of `transactions` before and after is empty (GOAL-1).
  - **GOAL-11.1 Refusals.** Nothing is written, and an alert gives one sentence. The command never changes any category's kind (CLS-3.3).

    | Envelope | Text |
    |---|---|
    | An income category (`is_income`, or in an income group) | "An income category can't be a goal." |
    | Effective kind `debt_principal` or `savings` (an open goal's category must be `expense`, CLS-3.3) | "A goal's envelope has to be an expense envelope. {name} is set to {kind}." with {kind} `debt principal` or `savings` |
    | Hidden or archived (an open goal's category is never hidden, because only Close goal hides one, GOAL-1) | "Show {name} before turning it into a goal." |
    | The Goals group holds a live category of the same name by MIG-4.1's predicate, and this envelope would have to move | "Rename one of them first." |

    An envelope that already has a `veritas_goal` row, of any status, is not offered the item. A closed goal is reopened first (DEBT-8.2). An envelope already in the Goals group has no name clash with itself.
  - **GOAL-11.2 The sheet.** The New goal sheet, titled "Turn {name} into a Goal", with the name fixed, and these differences.
    - **Target and date come from S1 (MIG-4.2)**, the same function and not a second parser: the first source in its order, which is Actual's goal settings (`goal_def`, source `ui`), else the note's `#goal` line or `#template … by` or `spend` line with no `repeat`, else the latest `long_goal` figure. The date is the last day of the `by` or `spend` month, and a `#goal` line or `long_goal` gives none. A repeating `by` template and the monthly budgeting templates (`simple`, `periodic`, `schedule`, `remainder`, `average`, `copy`, `percentage`, `limit`) give nothing, because they say how Actual budgets the envelope and not a target. When other sources disagree, the first is prefilled and the others are listed under the field with their sources and figures.
    - **With no S1** the target is empty and required, no date is proposed, and the button stays disabled until the target is above 0 (MIG-4.4).
    - **Progress so far** is not a field. Beside the target the sheet shows "Holds {available} now.", the envelope's `available` for the current month as DEBT-8's Progress defines it, negative if it is.
    - **Money already moved off budget.** When the envelope has primary on-to-off transfers in the last 12 months (CLS-4 row 8), the sheet adds "Money moved from this envelope to off-budget accounts ({amount} in the last 12 months) counts as Expenses while it is a Goal." The wizard does not offer such an envelope (MIG-5.5), because its category should be a debt principal or savings category. Here the user chose it, so the fact is shown, and the command does not stop.
    - **The suggestion line** is DEBT-8.1's monthly amount and months left, or "Reached" when the status will be `reached`.
    - **Group lines** are MIG-4.5's: a new "Goals" group is made after the others, or the hidden group's consent question.
    - **The box** "Also show this target in Actual", unticked, appears only when the target did not come from a `#goal` line or `long_goal` (Actual already holds it then).
  - **GOAL-11.3 What is written.**
    1. **The Goals group** as MIG-4.5 step 1 finds, creates or shows it.
    2. **The move** to the top of the Goals group, as MIG-4.5 step 2, unless the envelope is already in it, in which case it stays where it is.
    3. **The goal row**: the target and date, the icon and colour the user picked, and status by DEBT-8.2's test (`reached` if `available >= target` this month, with `reached_month` backfilled by GOAL-9, else `active`).
    4. **Actual's representation.** Nothing, unless the box is ticked: then the `#goal` line and the `goal` and `long_goal` cells as DEBT-8.2 writes them. A goal made with New goal still always writes them (DEBT-8.2), because that envelope is new. Here the envelope and its note are the user's own, so the choice is theirs. **Re-target follows the box:** DEBT-8.2's re-target writes the `#goal` line and cells only when the category already has Actual's goal representation (a `#goal` line or `long_goal` cells), so an unticked box stays off. (The code today, `retarget_goal`, writes them unconditionally and must change.)
    5. **The record** `veritas_migration_applied` row `goal:<category id>` with the prior group, next neighbour, sort order, created or unhidden group and the text and cells written (MIG-7.1), so the item can be turned back (GOAL-12). The wizard writes the same record.
  - **GOAL-11.4 Reports.** The category stays `expense`. Net Profit, the Sankey, the statements and every grand total are unchanged. A figure grouped by category group moves with the category (MIG-4.5a). The Goals screen lists it, the suggestion and ETA appear (DEBT-8.1, FC-6), and Wrapped counts it in the year of its backfilled `reached_month` (MIG-2.4).
- **GOAL-12** **Turn a goal back into an envelope (Ryan, 2026-12-05).** The goal's right-click item **Turn into Envelope**. One command, one SQLite transaction and one undo step, "Turn into Envelope". MIG-4.7's Revert is this command for a goal the wizard made.
  - **GOAL-12.1 Offered for** `active` and `reached` goals, including Reached → Spent. **Not for a closed goal.** Its closing, its released leftover and its archive are history (R-GOAL-5, GOAL-5): reopen it first (DEBT-8.2), then turn it back.
  - **GOAL-12.2 What is written.**
    1. The `veritas_goal` row is deleted, with its target, date, icon, colour, status and `reached_month`.
    2. **The group.** A goal with a `veritas_migration_applied` record (made by the wizard or by Turn into Goal) returns to its recorded group, directly before its recorded neighbour or last, from wherever it is now, as MIG-4.7 says, including the question when that group no longer exists. A goal with no record (made with New goal) stays in the Goals group: there is no earlier group, and the user can move it like any envelope.
    3. **Actual's note.** Only what the record shows the conversion wrote is removed, and only while it is still exactly as written (MIG-4.7). A `#goal` line that was Actual's own, or that New goal wrote, stays, and so do the `goal` and `long_goal` cells.
    4. The record is deleted in the same transaction.
    5. **Not written:** any transaction, any budget amount, any other line of a note, the category's kind, its hidden flag.
  - **GOAL-12.3 Reports.** The category's past spending and activity stay in every report under its own name and group (R-GOAL-5, GOAL-5). The Goals screen, the goal's suggestion and ETA and FC-5's goal line go. A goal that had a `reached_month` is no longer counted by Wrapped for that year (FC-8), and the confirm says so (Q-MIG-4).
  - **GOAL-12.4 The confirm.** "Turn {name} into an Envelope" with only the lines that apply: "{name} stops being a Goal. Its target of {target} and its monthly suggestion are removed." "It moves back to {group}." "Wrapped no longer counts it as reached in {year}." "The #goal line is removed from its note." or, when a line stays, "The #goal line stays in its note." Buttons: "Turn into Envelope" and "Cancel".

Worked examples (all in month M, one goal "New laptop", target 150000):

| Case | Setup | Expected |
|---|---|---|
| R-1 Positive leftover | Budgeted 150000 over the months, laptop bought 148000, available 2000. Destination "General Savings" budgeted 30000 in M | Goal budgeted in M -2000, General Savings 32000, goal available 0, category hidden, no transaction touched |
| R-2 Negative leftover | Budgeted 150000, bought 152000, available -2000. Chosen "Dining" budgeted 10000 | Dining 8000, goal +2000, goal available 0. Dining available falls 2000 |
| R-3 Zero leftover | available 0 | No budget move. Status `closed`, category hidden |
| R-4 Nothing budgeted in M | Goal budgeted 0 in M, available 2000 | Goal budgeted -2000, destination +2000 |
| R-5 Release to To Budget | `L = 2000`, destination "To Budget" | Goal budgeted -2000, nothing else. To Budget rises 2000 by Actual's math |
| R-6 Last year's report | Goal spending 148000 in 2027, closed 2027-03 | 2027 Net Profit still shows the 148000 expense in the goal's category, labeled closed |
| R-7 Over-saved | Budgeted 160000, bought 148000, available 12000 | Release 12000 |
| R-8 Late activity | After closing, -1000 categorized to the goal | No new move. Goal shows the notice (GOAL-6) |
| R-9 Later months, left unchecked | Close in March 2027. Vacation (target 150000) has leftover 2000, released to "General Savings" (30000 in March). April, May and June each have 25000 budgeted in Vacation | March: Vacation -2000, General Savings 32000. April to June stay at 25000 each, 75000 in three later months, and each shows "Closed goal has budget". To Budget in those months is 25000 lower each than if Vacation were empty |
| R-10 Later months, "Also move those" checked | Same as R-9, checked | April, May and June: Vacation 25000 -> 0, General Savings +25000 each (75000 in total across the three months), one movement note per move, goal flags gone. March is as in R-9. No transaction is touched |
| R-11 Later months to To Budget | Same as R-9, destination To Budget, checked | April to June: Vacation 25000 -> 0. To Budget in each month rises 25000 by Actual's math. No other envelope changes |
| R-12 Reached then spent, then re-targeted | Target 150000. Reached in February (`reached_month` = 2027-02), then 148000 is spent, `available` 2000. In May the user re-targets to 80000 | February to May: the card reads "Reached → Spent", no suggestion, no ETA. After the re-target: the same goal, target 80000, status `active`, `reached_month` still 2027-02. `remaining` = max(0, 80000 - 2000) = 78000, and the suggestion is `ceil((80000 - carry) / months_left)` as usual. Wrapped for 2027 counts the goal once. If it is reached again in 2028 it is not counted again |
| R-13 Closed, then reopened after a re-target | The goal in R-12 was reached in February 2027 (`reached_month` = 2027-02), then re-targeted in May to 80000 (active). In July it is closed with leftover 3000 released, so `available` is 0. In September it is reopened | Reopen tests `available >= target`: 0 < 80000, so the status is **`active`**, not `reached`. The card shows progress and the suggestion and ETA resume (`remaining` 80000). `reached_month` is still 2027-02. If the user then budgets 80000 into it, the active to reached test passes and the status becomes `reached`, but `reached_month` stays 2027-02, so Wrapped counts the goal once, in 2027. Under the old rule ("reached if `reached_month` is set") it would have reopened as `reached` and stayed silent |
| R-14 Late activity in the close month | Closed in March 2027 with the envelope at 0. On 2027-03-20 a purchase of -1000 is categorized to the goal | March's available is -1000, not 0, so "Closed goal has new activity" shows. The user moves 1000 from Dining to the goal by hand: available is 0 again and the notice clears |
| R-15 Late activity in a later month | Same close. A purchase of -1000 is dated 2027-05-10 and categorized to the goal | May has activity in the category, so the notice shows. Moving budget does not clear it. Dismiss or reopening does (R-16) |
| R-16 Dismiss, then new activity | Closed in March 2027 with the envelope at 0, and no transaction in the category dated in or before March. A purchase of -1000 dated 2027-04-05 is categorized to the goal. On 2027-04-20 the user dismisses. On 2027-05-03 another purchase of -500 is dated in May | After the April purchase the notice shows (B). Dismiss writes `activity_seen_through` = 2027-04 and `activity_seen_total` = -1000, and no money moves. The notice is gone. A second purchase of -200 dated in April makes April's total -1200, which is not -1000, so the notice returns (and dismissing again stores -1200). The May purchase is in a month later than 2027-04, so the notice returns. Dismissing again sets `activity_seen_through` = 2027-05. If the user later edits March's budget so March ends at +300, (A) shows, because 300 is not 0 and no value is stored. Dismissing stores `close_month_dismissed_available` = 300 and the notice is gone. Bringing March back to 0 shows nothing. A later edit anywhere (Veritas, Actual or an import), including a direct change from +300 to -200, leaves March at -200, which is not 0 and not 300, so the notice returns |
| R-17 A purchase and its refund | Closed in March 2027 with the envelope at 0. In May 2027 a purchase of -1000 and a refund of +1000 are both categorized to the goal | May's net activity is 0, so no "Closed goal has new activity" notice shows, dismissed or not. If instead the refund were +400, May's net would be -600 and the notice would show |
| R-18 Turn into Goal, with a template | November 2026. "Vacation" in Everyday, note `#template 3000 by 2027-06`, `available` 120000, November budgeted 0 | The sheet reads "Turn Vacation into a Goal", target 300000, date 2027-06-30, "Holds $1,200.00 now." Status `active` (120000 < 300000). Months left 8, carry 120000, `remaining` 180000, `monthly` ceil(180000 / 8) = 22500. The box "Also show this target in Actual" is shown, because the source is a `#template` line and not a `#goal` line, and it is unticked. Written: the group move and the goal row, no note, no budget cell, no transaction |
| R-19 Turn into Goal, no template | "Car repairs", no note, no `goal_def`, no `long_goal`, `available` 25000 | Target empty and required, no date, "Holds $250.00 now.", the button disabled. The user types 20000: 25000 >= 20000, so the status is `reached`, with `reached_month` the first month-end whose `available` is at least 20000 (GOAL-9). The sheet shows "Reached" and no suggestion |
| R-20 Refusals | "Paycheck" in the Income group. "Loan principal" with kind `debt_principal`. "Old gym" hidden. "vacation" in Goals and "Vacation" in Everyday. "Gift fund" a plain envelope already in Goals | "An income category can't be a goal." "A goal's envelope has to be an expense envelope. Loan principal is set to debt principal." "Show Old gym before turning it into a goal." "Rename one of them first." for Vacation, nothing written. "Gift fund" is accepted and stays where it is in Goals, with no clash against itself |
| R-21 Money moved off budget | "Vacation" has 3 transfers of -25000 to Savings (off budget) in the last 12 months, category kind `expense` | Accepted, with "Money moved from this envelope to off-budget accounts (750.00 in the last 12 months) counts as Expenses while it is a Goal." Those 75000 stay in Expenses (CLS-4 row 8), as before |
| R-22 Turn back, a wizard goal | "Vacation" was adopted from Everyday between Groceries and Gas (MIG-8 example 18), target 300000, status `active` | "Turn Vacation into an Envelope": "Vacation stops being a Goal. Its target of $3,000.00 and its monthly suggestion are removed." "It moves back to Everyday." Vacation returns to Everyday directly before Gas. The goal row and the record are gone. Its budget cells, notes and transactions are the same before and after |
| R-23 Turn back, a reached goal made with New goal | "New laptop" reached in 2027-02, target 150000, no record, note `#goal 1500.00` written by New goal | Offered. The confirm reads "New laptop stops being a Goal. Its target of $1,500.00 and its monthly suggestion are removed." "Wrapped no longer counts it as reached in 2027." "The #goal line stays in its note." It stays in the Goals group. 2027's Wrapped count falls by one |
| R-24 Turn back, a closed goal | "Old gym" closed 2027-03, hidden | Not offered. After Reopen (status by DEBT-8.2, category shown again) it is offered |
