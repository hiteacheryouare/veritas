# Classification (R-REP-1)

Status: draft for Gate 0. Owner: Fred. Every report, screen and export cites this file for what a transaction *means*.

Conventions used in all finance specs:

- Amounts are stored integers with 2 implied decimals in every currency (CLS-12.15), called cents in these specs: hundredths of the major unit. Examples write `-5000` for -$50.00, and in a yen budget `-5000` is -¥50.00, shown as -¥50. The currency's decimal places decide only how a number is shown and how typed digits are read (CLS-12.3, CLS-12.17). Examples use USD unless they say yen.
- Sign is Actual's: positive = money into the account, negative = money out of it (`transactions.amount`).
- A "period" is a set of civil dates. A row belongs to the period containing its `date`. No time zones.
- Report magnitudes are positive numbers defined by the formulas in CLS-6. Raw row amounts keep Actual's sign.

## CLS-1 Definitions

| Term | Meaning |
|---|---|
| Row | One row of Actual's `v_transactions_internal_alive` with `is_parent = 0`. That view drops tombstoned rows and children whose parent is tombstoned or missing (`docs/actual-format.md` §4, `reference/actual/packages/loot-core/src/server/aql/schema/index.ts:404-412`). A split parent is never classified; its children are. Children sum to the parent, so nothing is lost or doubled. Balances use the same rows. Derived valuation rows (valuations.md VAL-3) join these rows after the view and go through the same classification (VAL-4). |
| Category of a row | The row's `category` resolved through `category_mapping`, as `v_transactions_internal` does. A merged or deleted category's history therefore classifies under its target's kind, as Actual's budget sums do (`budget/base.ts:138-143`). No resolvable category means uncategorized. A category deleted with no transfer target maps to itself and is tombstoned: the row still counts as categorized, classified by the tombstoned row's kind, and is labeled `(deleted) <name>` (edge case 3). This follows Actual's budget sums, and differs from `v_transactions`, which shows such rows as uncategorized. |
| Transfer row | A row whose payee (resolved through `payee_mapping`) has `transfer_acct` set. The counterpart account is `payees.transfer_acct`, never inferred from the counterpart row. |
| Pair | The two rows of one transfer, linked by `transferred_id`. Two rows are **paired** only if the link is reciprocal: A's `transferred_id` is B, B's `transferred_id` is A, both are live rows (see Row), each is in the other's `transfer_acct` account, and the amounts net to zero (`a + b = 0`). A pair whose amounts do not net to zero is not a transfer: both rows are unpaired. Dates need not match: Actual does not sync transfer dates by default, so legs on different dates are normal and are paired. Each leg belongs to the period of its own date (ST-4 line E7, ST-6). A split parent never counts as a partner. If the link is one-way, **both** rows are unpaired, so E6 (ST-4) adds the two amounts together and nets to zero like a pair does. The audit (R-REL-2) reports every unpaired row. Any other transfer row is **unpaired** (edge case 4): partner missing, link not reciprocal, or amounts not netting to zero. An unpaired row is still classified by the table below using `transfer_acct`, and carries flag `unpaired`. |
| On-budget / off-budget | The account's current `accounts.offbudget` flag, applied to all of history. Actual does the same (`reference/actual/packages/loot-core/src/server/budget/base.ts:81,142`). |
| Orphaned row | A row whose own account has no `accounts` row at all. A tombstoned (deleted) account that still has live rows is not orphaned: its rows count everywhere and the account is labeled `deleted` (history is sacred, R-REP-3), with `needs_review` on the account in the audit. No account holds it, so it is **excluded from every total**: balances, net worth, flow totals and every equity and cash flow line. It is not classified (like a split parent), carries `needs_review`, and is listed by the audit. If only the row's `transfer_acct` account is missing, the row is not orphaned: its own account holds it and balances include it. It is an unpaired transfer, and the missing counterpart account is treated as off-budget for rows 4-10. |
| Hidden and archived | Hidden means the category or its group is hidden. Archived means any `archived_on` value, regardless of the report period. Both are labels on historical reports, never filters. |
| Primary leg | For an on-budget <-> off-budget pair, the on-budget row. It carries the category and the kind. |
| Mirror leg | The other row of an on<->off pair. **A pair is classified once, from the on-budget row's category.** The mirror never has a category (Actual never gives the off-budget side one, `docs/actual-format.md` §4.2), so it is never evaluated against rows 6-10. It copies the primary leg's kind, is marked `leg = mirror`, and is skipped by every flow total. It still counts in balances and net worth. An off-budget row whose on-budget partner is missing, not reciprocal, or whose amount does not net to zero against it (an unpaired row, see Pair) has no primary to copy from: it is classified as `internal_transfer`, `leg = primary`, flags `unpaired` and `needs_review`. |
| Kind | Exactly one of the seven values in CLS-2. Decided once, in the classification function, never re-derived by a report. |
| Flags | Zero or more of `needs_review`, `misfiled`, `kind_conflict`, `unpaired`. Flags never change a kind, they only surface a problem. Flags live on the primary leg. A mirror carries none of its own (a row 10 primary's `needs_review` is not repeated on its mirror). `kind_conflict` is set only when the category's kind decided the row (rows 6-9 and 12-14). |

## CLS-2 Transaction kinds

| Kind | Meaning | Counts in Net profit? | Changes net worth? |
|---|---|---|---|
| `income` | Money earned (pay, interest, gifts received into an income category) | Yes, adds | Yes |
| `expense` | Money spent, including interest, fees, escrow, refunds (negative expense) | Yes, subtracts | Yes |
| `internal_transfer` | Money moved between your own accounts with no financial meaning (card payment, checking to checking) | No | No (pair nets to 0) |
| `debt_principal` | Principal portion of a loan payment | No (own line: Debt paydown) | No (cash down, liability down) |
| `savings_contribution` | Money moved to a savings or investment account | No (own line: Savings) | No |
| `starting_balance` | An account's opening balance | No | Yes (own reconciling line) |
| `adjustment` | A non-cash or unexplained balance change: reconciliation adjustment, off-budget revaluation, interest earned off budget | No | Yes (own reconciling lines) |

## CLS-3 Category kinds

A category has a kind. It is stored in `veritas_category_meta.kind`. Kinds describe categories, kinds in CLS-2 describe rows.

| Category kind | Used for | Default when no Veritas metadata exists |
|---|---|---|
| `income` | Actual income categories | `categories.is_income = 1` |
| `expense` | Everything you budget for, including goal categories | Every other category |
| `debt_principal` | The envelope that holds the principal part of loan payments | Never defaulted. Set by the loan wizard or by the user. |
| `savings` | The envelope that holds money moved to savings or investing | Never defaulted. Set by the user or the R-XFER-4 prompt. |

Rules:

- **CLS-3.1** Actual wins on the income/expense axis. If `is_income = 1`, the effective kind is `income` whatever the metadata says. If `is_income = 0` and metadata says `income`, the effective kind is `expense`. Both cases set `kind_conflict` (the envelope math in Actual does not change).
- **CLS-3.2** Hidden or archived categories keep their kind. Hiding never reclassifies history (R-REP-3).
- **CLS-3.3** A goal category is an `expense` category. Spending on a goal is spending. Contributions to a goal are budget moves, not transactions, so they never appear here. While a goal is open (`active` or `reached`) its category's kind cannot be changed to anything but `expense`. A closed goal's category may be given another kind, because closing ends the goal's hold on it.
  - **A kind change reclassifies every row of the category, past and future.** The classification always uses the category's current kind (CLS-4 rows 7 to 9 and 14), so changing a kind changes past Net profit, Money flow and every report that reads the classification. CLS-3.2 is about hiding and archiving and does not apply here. Veritas does not freeze history: the CLS-4.2 wizard exists precisely to reclassify past on-to-off transfers. A kind can never cross Actual's income flag (CLS-3.1).
  - **Confirm before saving.** Before a kind change is saved, the person sees how many rows will change classification and what that does to the reports, and agrees. In the upgrade, the row's line (MIG-5.4) and the button are that agreement. Everywhere else, and for a Revert, a confirm step shows it and nothing is written until the person confirms.
  - **Example, in cents.** Vacation is a closed goal's category with two rows: a transfer of -20000 from CHK to SAV (off-budget) in January 2027, which is row 8 (`expense`) while the category is `expense`, and a card purchase of -5000 in February, which is row 13 (`expense`). The user sets Vacation to `savings`. The confirm step reads "1 move of 200.00 between accounts will count as savings instead of spending, and 1 purchase will be flagged as misfiled." After the change: the transfer is row 7 (`savings_contribution`), so January `expense_total` falls by 20000, `savings_total` rises by 20000 and `net_profit` rises by 20000. `net_cash_flow` is unchanged, because it is `net_profit - debt_paydown - savings_total`. Money flow moves 20000 from Vacation's group to Savings. The purchase becomes row 14 (`expense`, flagged `misfiled`), so February `expense_total` is unchanged at 5000 and the row is flagged.
  - **Reopen after a kind change.** Reopening a goal whose category is no longer `expense` is refused with "This envelope is now set to {kind}. Set it back to spending to reopen this goal." Veritas never flips the kind itself on reopen, because the kind decides how every row of that category is classified. Re-targeting a closed goal is refused because it needs a reopen first (DEBT-8.2).
- **CLS-3.4** No guessing from names. Existing Actual data with no metadata gets the defaults above and nothing else.
- **CLS-3.5** An account's type (ST-11) never decides a category's kind or any row's kind. Only the budget flag of its two accounts and the category's kind do (CLS-4). A payment into a loan is Debt paydown only when its category's kind is `debt_principal` (CLS-4 row 6), and the wizard (MIG-5) is where a category gets that kind. Moving an account on or off budget reclassifies all of its history (CLS-1) and asks for confirmation first (ST-11.6), as a kind change does (CLS-3.3).

## CLS-4 Decision table

Evaluate top to bottom. The first matching row decides the kind. Inputs: split parent, starting-balance flag, reconciliation marker, transfer or not, the account(s) on/off budget, the category's effective kind.

| # | Condition | Kind | Leg | Flags |
|---|---|---|---|---|
| 1 | Split parent | not classified | - | - |
| 2 | `starting_balance_flag = 1`, and the row is not a paired transfer | `starting_balance` | primary | `needs_review` if the row is an unpaired transfer |
| 3 | Reconciliation marker (CLS-5), any account, any category, and the row is not a paired transfer | `adjustment` (source `reconciliation`) | primary | `needs_review` if the row is an unpaired transfer |
| 4 | Transfer, both accounts on-budget | `internal_transfer` | both primary | `needs_review` if a category is present; also `needs_review` on both rows if the starting-balance flag or a reconciliation marker was set |
| 5 | Transfer, both accounts off-budget | `internal_transfer` | both primary | `needs_review` if a category is present; also `needs_review` on both rows if the starting-balance flag or a reconciliation marker was set |
| 6 | Transfer on<->off, category kind `debt_principal` | `debt_principal` | on-budget row primary, other mirror | `needs_review` on the primary leg if the starting-balance flag or a reconciliation marker was set |
| 7 | Transfer on<->off, category kind `savings` | `savings_contribution` | on-budget row primary, other mirror | `needs_review` on the primary leg if the starting-balance flag or a reconciliation marker was set |
| 8 | Transfer on<->off, category kind `expense` | `expense` | on-budget row primary, other mirror | `needs_review` on the primary leg if the starting-balance flag or a reconciliation marker was set |
| 9 | Transfer on<->off, category kind `income` | `income` | on-budget row primary, other mirror | `needs_review` on the primary leg if the starting-balance flag or a reconciliation marker was set |
| 10 | Transfer on<->off, no category | `internal_transfer` | on-budget row primary, other mirror | `needs_review` on the primary leg |
| 11a | Not a transfer, account off-budget, the row holds a loan's added interest (an interest record, interest.md INT-11) | `expense` | primary | `no_cash` |
| 11b | Not a transfer, account off-budget, the row holds a savings account's interest (an interest record) | `adjustment` (source `offbudget_interest`) | primary | - |
| 11 | Not a transfer, account off-budget, no interest record | `adjustment` (source `offbudget_revaluation`) | primary | - |
| 12 | Not a transfer, on-budget, category kind `income` | `income` | primary | - |
| 13 | Not a transfer, on-budget, category kind `expense` | `expense` | primary | - |
| 14 | Not a transfer, on-budget, category kind `debt_principal` or `savings` | `expense` | primary | `misfiled` |
| 15 | Not a transfer, on-budget, no category | `expense` | primary | `needs_review` |

A record, and only a record, makes row 11a or 11b: never a payee, a note or a name. Rows 2 and 3 come first. `no_cash` is not a problem to surface: it says the expense moved no money, so ST-6 adds it back.

Why the unusual rows:

- **Rows 2 and 3 yield to pairs.** A paired transfer is net-worth neutral, so it can never be an opening balance or an adjustment. If a flagged row is a paired transfer, rows 4-10 decide it and it gets `needs_review`. A flagged row with no partner (unpaired) moves net worth, so rows 2 and 3 apply to it.

- **Row 8 and 9 (capitalized transfers).** Moving money on->off with an ordinary expense category (say, a $500 car purchase into an off-budget Car asset) is `expense`, the same as Actual's envelope treats it. The asset shows up on the balance sheet, so statements add one named reconciling line (ST-4, "capitalized transfers"). It is explicit, never a plug.
- **Row 14.** A principal or savings category only makes sense when money actually lands in another account. Without a transfer partner the balance sheet would drop with no matching asset or liability. We book it as `expense` (conservative) and flag it. Never silently treat it as paydown.
- **Row 15.** An uncategorized row is `expense` regardless of sign. A positive amount reduces expense. We never book unknown money as income. Net profit is identical either way. Only the gross income and expense totals differ.
- **Row 10.** An uncategorized on<->off transfer stays out of Net profit and flows to its own line in the cash flow statement (ST-6) and Money flow (ST-8, "Unreviewed transfers"). It keeps every identity closed until the user decides what it was.
- **Row 11.** Off-budget accounts have no categories in Actual. A non-transfer row there (a house revalued, a brokerage balance updated) is a non-cash change, not income. Interest earned inside an off-budget account is therefore an `adjustment` unless the user records it in an on-budget account. A value update (valuations.md VAL-3) is a derived row of this kind, and its first one on an account with no rows is row 2.
- **Row 4.** Actual clears the category on same-side transfers (`reference/actual/packages/loot-core/src/server/transactions/transfer.ts:25-45`), so a present category on rows 4 and 5 means odd imported data.

### CLS-4.1 Kind assignment for on<->off prompts (R-XFER-4)

| User answer | Category used | Resulting kind |
|---|---|---|
| Loan/debt payment | the one visible `debt_principal` category (if none exists, created in a live, non-income group named "Savings and Debt" if there is one, else in a group named "Debt", reusing or creating it (a hidden group of that name is reused and unhidden, see below); names match case-insensitively; if several, ask) | `debt_principal` |
| Saving/investing | a visible `savings` category (if none exists, created in the same "Savings and Debt" group if there is one, else in a group named "Savings", same matching) | `savings_contribution` |
| Other | a category the user picks | kind of that category (row 8 or 9) |

"Visible" means the category is live, not hidden, not archived, and not in a hidden group. A hidden or archived category keeps its kind (CLS-3.2) and its history, but it is not offered for new money. Visible matches always win: if any visible category has the kind, only visible ones count (one is used, several are asked about) and hidden or archived ones are never offered. Only when there is no visible match do the rules below apply. If the only matching category is hidden, Veritas offers to show it again and use it, with a confirm step, and does not create a second one: 'Show "{category}" again and use it?' (If a hidden group holds it, the confirm shows the group too, as below.) Reusing the revived category keeps the lookup to exactly one result afterwards, so the user is never asked to choose between an old and a new category. If no matching category exists at all, Veritas creates one.

**Archived-only and several hidden matches.** With no visible match:
- **One archived match:** Veritas offers to restore it and use it, with a confirm step: 'Restore "{category}" and use it?' Restoring clears the archive date and shows the category again. It is not silently revived, and creating a replacement is refused when the name clashes, because Actual refuses two categories with the same name in a group. The user may instead choose "Create a new category" and give it a name that is free. Example: "Loan Principal" was archived. The prompt reads 'Restore "Loan Principal" and use it?', or the user types "Car Loan Principal" to create a new one.
- **Several hidden or archived matches:** Veritas asks the user to pick one, listing each with its group and "(hidden)" or "(archived)", plus "Create a new category". Picking one shows it again (and restores it if archived) after the confirm step. Example: hidden "Old Car Loan" and archived "Student Loan Principal" both have the kind. The prompt lists both and the user picks "Old Car Loan", which is shown again.
- **A mix of visible and hidden matches** is the visible-wins rule above: the hidden ones are not offered.

If the group Veritas would create the category in already exists but is hidden, Veritas reuses that group and unhides it, after a confirm step: 'Your group "{name}" is hidden. Show it again and add "{category}" to it?' The categories already in the group keep their own hidden flags. If the user cancels, nothing is written and the prompt stays open so they can pick another category. Veritas never creates a group under a second name, because Actual refuses duplicate group names, ignoring case (`db/index.ts:364-379`). Example: a hidden group "Debt" and no matching category. The user answers "Loan/debt payment", the confirm shows, and on yes "Debt" is unhidden with a new "Loan Principal" category inside it. Example 2: the hidden group "Debt" already holds a hidden `debt_principal` category "Old Loan". The confirm reads 'Show "Old Loan" again and use it?', and on yes both are shown and no category is created.

Resolved in P0.4: Actual keeps the category on mixed pairs and clears it on same-side pairs (`transfer.ts:24-45`). No server check requires a category on on->off transfers. Only the Close Account modal does (`desktop-client/src/components/modals/CloseAccountModal.tsx:33-40`, `docs/actual-format.md` §4.2). Uncategorized on->off transfers exist in real files, which is why row 10 exists. PLAN R-XFER-4's "which Actual requires to carry a category" is wrong and needs correcting.

The question is asked in both directions, money out of the budget and money into it. What is offered for money coming in, and why borrowed money is never income, is loans.md LN-17.

### CLS-4.2 Existing Actual data with no metadata

On import, every on<->off transfer whose category has no Veritas kind lands on row 8 (`expense`), because that is what Actual's own reports do. Loan payments and savings moves therefore overstate expenses until the user answers once per category. Veritas must show a review count ("12 transfers to off-budget accounts are counted as spending") and a one-time wizard that assigns kinds to categories, never to individual rows. Net profit stays reproducible and equal to Actual-style numbers until the user acts. Decided by Ryan at Gate 0 (FIN-1 in CLS-11): keep this default. The Veritas report cards show the amount that is still unsorted and let the person sort it from the card (report-cards.md RC-4 and RC-5).

## CLS-5 Reconciliation marker

A row is a reconciliation adjustment if either:

1. Veritas created it through its reconcile flow. Recorded in `veritas_transaction_meta.adjustment = 1`. This is authoritative.
2. Actual created it: row is cleared, has no payee, no category, and `notes` equals exactly `Reconciliation balance adjustment` (`reference/actual/packages/desktop-client/src/accounts/reconciliation.ts:108`). Best effort only. The text is localized in Actual and rules may rewrite it. A miss falls to row 15 (`expense`, `needs_review`) and the user can mark it as an adjustment. A value-update row that Veritas exports carries a different note (VAL-11.2) and never matches item 2, so it is never `reconciliation`.

## CLS-6 Report magnitudes

For a period, summing over rows with `leg != mirror`:

| Name | Formula |
|---|---|
| `income_total` | sum of `amount` for kind `income` |
| `expense_total` | minus the sum of `amount` for kind `expense` (refunds reduce it; it can be negative) |
| `net_profit` | `income_total - expense_total` |
| `debt_paydown` | minus the sum of `amount` for kind `debt_principal` |
| `savings_total` | minus the sum of `amount` for kind `savings_contribution` |
| `noncash_interest` | minus the sum of `amount` for rows flagged `no_cash` (row 11a). It is inside `expense_total` |
| `net_cash_flow` | `net_profit + noncash_interest - debt_paydown - savings_total` (R-REP-2) |
| `unreviewed_total` | minus the sum of `amount` of on-budget rows of kind `internal_transfer` that carry flag `needs_review` from row 10, or flag `unpaired` (an uncategorized on<->off transfer, or a transfer whose partner is missing). Positive = money out. Not part of `net_cash_flow` |

`income_total` is net of reversals: a negative amount in an income category reduces it. Withdrawals from savings (positive amount on kind `savings_contribution`) make `savings_total` negative and raise net cash flow. `net_cash_flow` is always exactly the formula above, on every screen and statement. Example: a month with `income_total` 403664, `expense_total` 79241 of which `noncash_interest` 6926, and `debt_paydown` 32685 has `net_profit` 324423 and `net_cash_flow` 324423 + 6926 - 32685 = **298664**. `unreviewed_total` is reported next to it, never inside it. Statement and Money flow rules build on these definitions (statements.md).

## CLS-7 Where it lives

One function in `veritas-reports`: `classify(row, context) -> { kind, leg, source?, flags }`. `context` carries account budget flags, category effective kinds, the pair lookup and the reconciliation markers. Reports, Money flow, statements, tax buckets, forecasts and Wrapped call it and never read `is_income` or `offbudget` themselves. A report that decides for itself what counts as spending is a blocker in review.

## CLS-8 Worked examples

Master scenario (used again in statements.md). Accounts: CHK Checking (on), VISA Visa (on, liability), SAV Savings (off), LOAN Car Loan (off, liability), BRK Brokerage (off), CAR Car asset (off), CD Emergency CD (off, opened Jan 15). Opening balances at 2026-12-31: CHK 200000, VISA 0, SAV 500000, LOAN -980000, BRK 1000000, CAR 0, CD does not exist yet.

January 2027 rows (loan payment stored as in debt.md DEBT-6):

| Id | Date | Account | Amount | Detail | Row | Kind | Leg |
|---|---|---|---|---|---|---|---|
| T1 | 01-01 | CHK | 300000 | Paycheck, category Paycheck (income) | 12 | `income` | primary |
| T2 | 01-03 | VISA | -5000 | Groceries swipe | 13 | `expense` | primary |
| T3 | 01-05 | VISA | -4000 | Clothing swipe | 13 | `expense` | primary |
| T4 | 01-09 | VISA | 1500 | Clothing refund, category Clothing | 13 | `expense` | primary |
| T5 | 01-10 | CHK | -40000 | Loan payment, split parent | 1 | not classified | - |
| T5a | 01-10 | CHK | -32000 | Child, transfer to LOAN, category Loan principal | 6 | `debt_principal` | primary |
| T5b | 01-10 | CHK | -8000 | Child, category Loan interest | 13 | `expense` | primary |
| T5m | 01-10 | LOAN | 32000 | Counterpart of T5a | 6 | `debt_principal` | mirror |
| T6 | 01-12 | CHK | -20000 | Transfer to SAV, category Savings | 7 | `savings_contribution` | primary |
| T6m | 01-12 | SAV | 20000 | Counterpart of T6 | 7 | `savings_contribution` | mirror |
| T7 | 01-15 | CD | 100000 | Starting balance flag | 2 | `starting_balance` | primary |
| T8 | 01-20 | CHK | -50000 | Transfer to CAR, category Car purchase (expense) | 8 | `expense` | primary |
| T8m | 01-20 | CAR | 50000 | Counterpart of T8 | 8 | `expense` | mirror |
| T9 | 01-25 | BRK | 15000 | Balance updated, no category | 11 | `adjustment` | primary |
| T10 | 01-31 | CHK | -1200 | Reconciliation adjustment | 3 | `adjustment` | primary |

Expected January magnitudes (CLS-6): `income_total` 300000. `expense_total` = 5000 + (4000 - 1500) + 8000 + 50000 = **65500**. `net_profit` = **234500**. `debt_paydown` 32000. `savings_total` 20000. `net_cash_flow` = 234500 - 32000 - 20000 = **182500**.

February 2027 rows:

| Id | Date | Account | Amount | Detail | Row | Kind |
|---|---|---|---|---|---|---|
| T11 | 02-01 | CHK | 300000 | Paycheck | 12 | `income` |
| T12 | 02-01 | VISA | -2500 | Groceries swipe | 13 | `expense` |
| T13 | 02-03 | CHK | -10000 | Pay Visa (covers Jan statement 7500 + Feb swipe 2500) | 4 | `internal_transfer` |
| T13m | 02-03 | VISA | 10000 | Counterpart | 4 | `internal_transfer` |

Expected February: `expense_total` **2500** (the swipe counts once, in the month swiped, the card payment never counts), `net_profit` 297500, `net_cash_flow` 297500.

Nasty cases, each a test:

| Case | Rows | Expected |
|---|---|---|
| C-1 Refund crosses a period boundary | 2027-03-28 VISA -10000 Clothing. 2027-04-05 VISA +10000 Clothing refund. No other April spending. | March `expense_total` 10000. April `expense_total` **-10000** (negative expense). April `income_total` 0 (refund is never income). |
| C-2 Refund larger than the month's spending | April as above plus 2027-04-10 VISA -2000 Clothing | April `expense_total` -8000 |
| C-3 Starting balance never report income (intentional divergence from the budget sheet) | New on-budget account, balance 50000. Actual files it under an income category named "Starting Balances", or else the first income category (`reference/actual/packages/loot-core/src/server/accounts/payees.ts:19-29`, `app.ts:580-590`) | Row 2 wins: `starting_balance`, `income_total` unchanged. Actual's envelope sheet still counts a categorized starting balance as budget income, so To Budget rises by 50000 in the budget screen while report income does not. Reports differ from the budget sheet on purpose (PLAN edge case 16). Veritas does not change the budget math (R-BUD-1) |
| C-4 Principal on a non-transfer row | CHK -32000, category Loan principal, no transfer | Row 14: `expense`, flag `misfiled` |
| C-5 Uncategorized positive | CHK +4000, no category, no transfer | Row 15: `expense` (-4000 contribution to `expense_total`), flag `needs_review` |
| C-6 On->off transfer, no category | CHK -10000 to BRK, no category | Row 10: `internal_transfer`, `needs_review`. Does not touch `net_profit` or `net_cash_flow`. `unreviewed_total` = 10000 (ST-6) |
| C-12 Mirror leg has no category | T5m (LOAN +32000, no category) paired with T5a | Classified once from T5a (row 6). T5m copies kind `debt_principal`, `leg = mirror`, no flag. It is never sent to row 10 |
| C-13 Unpaired transfer | CHK -10000, payee = BRK transfer payee, `transferred_id` null, category Savings | Row 7 using `transfer_acct`: `savings_contribution`, flag `unpaired`. Net worth falls 10000 with no matching asset, so equity line E6 (ST-4) = -10000 |
| C-14 Merged category | Rows filed under deleted category "Dining Old", `category_mapping` points to "Dining" (expense) | Classified by "Dining". Same as Actual's budget sums |
| C-15 Child of a tombstoned parent | Parent tombstoned, child live | Not a row. Excluded from balances and every report, as in Actual |
| C-7 Unmarked category on an on->off transfer | Existing Actual file, CHK -32000 to LOAN, category "Car Loan" with no metadata | Row 8: `expense` until the user assigns kind `debt_principal` (CLS-4.2) |
| C-8 Same-side transfer | CHK to Visa | Row 4 on both rows. No flow totals change |
| C-9 Hidden category with activity | Category "Old Gym" hidden, 2027-01-04 CHK -3000 | Row 13: `expense`, included, labeled hidden (R-REP-3) |
| C-10 Kind conflict | `is_income = 0`, metadata kind `income`, row +5000 | effective kind `expense`, `kind_conflict`, row is row 13 |
| C-11 Split with mixed kinds | Parent CHK -10000: child -7000 Groceries, child -3000 Dining | Two `expense` rows. Parent not classified. Sum of kinds' amounts = -10000 |

## CLS-9 Reports vs the budget sheet (intentional divergence)

Facts about Actual's envelope sheet (`reference/actual/packages/loot-core/src/server/budget/base.ts:133-149`, `docs/actual-format.md` §5):

- A categorized starting balance is budget income. It feeds To Budget.
- Hidden categories count fully in spent.
- Spent sums live split children (not parents) in on-budget accounts only, by mapped category.
- Only the first income group feeds To Budget.
- Any on-budget row with a category is activity in that envelope, including the principal child of a loan payment (`transfer.ts` keeps the category on on->off children).

Veritas reports follow this file, not the sheet. Where they differ, the budget screen keeps Actual's number (R-BUD-1) and reports keep ours, on purpose.

| Case | Budget screen (Actual's math) | Reports (this spec) |
|---|---|---|
| New on-budget account, starting balance 50000, categorized to "Starting Balances" | To Budget +50000 | `income_total` 0, row 2 `starting_balance` |
| Loan payment, principal child -32000 in "Loan principal" | "Loan principal" envelope spent 32000. It must be funded or it shows overspent | Debt paydown 32000, not an expense |
| Hidden category with -3000 | spent 3000 | expense 3000 (labeled hidden) |

The loan wizard therefore treats the debt-principal envelope as something to fund each month (debt.md DEBT-6 A.6).

## CLS-10 Paychecks recorded gross, with splits

Decided by Ryan at Gate 0 (FIN-4): paychecks are recorded as gross pay with withholding children, so the deposit is the split parent. To Budget rises by the gross wages when such a paycheck is saved, so the flow offers Assign withholding (to-budget.md TB-12). TB-12 reads no paycheck plan (TB-12.8).

| Child | Category kind | Row | Kind | Tax bucket (tax-buckets.md) |
|---|---|---|---|---|
| Gross wages (positive) | `income` | 12 | `income` | `w2_income` |
| Income tax and payroll tax withheld (negative), e.g. federal, state, Social Security and Medicare | `expense` | 13 | `expense` | `taxes_withheld` |
| Pre-tax retirement contribution (negative), as a transfer to an off-budget retirement account | `savings` | 7 | `savings_contribution` | `retirement_contribution` |
| Pre-tax HSA contribution (negative), as a transfer to an off-budget HSA account | `savings` | 7 | `savings_contribution` | `hsa` |
| Insurance premium or other deduction (negative), no account | `expense` | 13 | `expense` | none |

Rules:

- Withholding is an expense, so Net profit is gross pay minus taxes and other deductions. This is how Ryan's tax-adjusted income reads on the Income Statement.
- Retirement and HSA deductions are real money moved to an account the user owns, so they are savings contributions, not expenses. That needs an off-budget account to receive them. Without one, the child is on-budget, non-transfer, in a `savings` category: row 14 (`expense`, `misfiled`). The wizard tells the user to add the account.
- The parent amount is the net deposit and equals the sum of the children.
- Employer contributions are not cash on the paycheck and are not recorded unless the user records them as an off-budget revaluation (row 11), or lets the account's next value update carry them (valuations.md VAL-8).

Worked example C-16 (made-up numbers, checking CHK, 401k and HSA are off-budget accounts):

| Row | Amount | Kind |
|---|---|---|
| Parent, net deposit | +234400 | not classified |
| Gross wages | +400000 | `income` |
| Federal income tax withheld | -50000 | `expense` |
| State income tax withheld | -20000 | `expense` |
| Social Security and Medicare withheld | -30600 | `expense` |
| 401k, transfer to 401k account | -40000 | `savings_contribution` (mirror +40000 in the 401k account) |
| HSA, transfer to HSA account | -10000 | `savings_contribution` (mirror +10000) |
| Health premium | -15000 | `expense` |

Check: 400000 - 50000 - 20000 - 30600 - 40000 - 10000 - 15000 = 234400. `income_total` 400000. `expense_total` 50000 + 20000 + 30600 + 15000 = 115600. `net_profit` 284400. `savings_total` 50000. `net_cash_flow` 284400 - 50000 = **234400** = the net deposit.

## CLS-11 Decision log for the finance specs

| Id | Question | Status |
|---|---|---|
| FIN-1 | Unmarked on->off transfers in existing data: count as expense with a review count and a one-time per-category wizard | Resolved by Ryan (Gate 0, 2026-11-09): yes (CLS-4.2) |
| FIN-2 | Off-budget purchases booked with an ordinary expense category (rows 8 and 9) are expense, with equity line E2. Alternative: a new excluded kind | Resolved by Ryan (Gate 0, 2026-11-09): default accepted |
| FIN-3 | Escrow is an expense when paid to the servicer. Alternative: an off-budget escrow asset account | Resolved by Ryan (Gate 0, 2026-11-09): default accepted |
| FIN-4 | Paychecks recorded gross with splits (CLS-10; the Assign withholding offer is to-budget.md TB-12) | Resolved by Ryan (Gate 0, 2026-11-09) |
| FIN-5 | No-spend days ignore bill-linked rows and loan-payment parts (FC-8) | Resolved by Ryan (Gate 0, 2026-11-09): default accepted |
| FIN-6 | Budgets that hold amounts saved at the old scale (CLS-12.20): do nothing but show the notice and the audit finding, as Actual does. Alternative: an opt-in one-time "multiply old amounts by 100" fix-up with a per-cell preview | Resolved by Ryan (2026-12-01): notice and audit finding only, no fix-up (CLS-12.20) |
| FIN-7 | Typed text that is not a clean number or a formula that evaluates, such as `1/0`, `(5` or `5+` (PAR-8): reject it and keep the old value (D37), as Veritas does today. Alternative: match Actual 26.12 in its `fromEdit` fields, where such text falls through to its digits (`1/0` reads 10.00, `(5` reads 5.00) | Resolved by Ryan (2026-12-01): reject all unreadable input, `1/0` and `(5` alike, keep the old value, never fall back to the digits. A deliberate difference from Actual, scoped by PAR-8 |

## CLS-12 Currency and decimal places

Actual's currency table gives each currency its `decimalPlaces` (`reference/actual/packages/loot-core/src/shared/currencies.ts`). `getDecimalPlaces` falls back to 2 for a code that is not in the table (`currencies.ts:85`). Most currencies have 2 places. IRR, JPY and KRW have 0.

**What Actual does with 0 places.** Through 26.11 it was not consistent. Code that went through `useFormat` converted with the currency's places (`toAmount`, `fromAmount`), so a budget cell typed as 5000 yen was stored as `5000`, while the register entered and showed amounts at 2 places, so 5000 yen typed there was stored as `500000`. One file held two scales 100 times apart. Veritas followed that in D63, D74 and D77. **Actual 26.12 ended it** (release note `store-every-currency-at-two-decimals`): every currency is stored at 2 implied decimals, `useFormat` lost `toAmount` and `fromAmount`, `integerToCurrency` lost its `decimalPlaces` divisor, and nothing rescales an old file. Ryan replaced D63, D74 and D77 with D83 on 2026-12-01. CLS-12.15 onward is the one-scale rule. CLS-12.8 to CLS-12.14 are retired.

- **CLS-12.1** "Cents" in these specs means hundredths of the major unit, in every currency, including yen (D83, CLS-12.15). "Two places" is the storage scale and is exact for every currency. "Whole dollars" means a whole major unit, a multiple of 100 stored units. Code reads the currency's places from the table for display and for digits-only entry only, and never hard-codes 2 there. Stored arithmetic has no places.
- **CLS-12.2** The stored integer is never rescaled. Veritas reads and writes exactly the integer Actual stores, so a file round-trips unchanged.
- **CLS-12.3** **One display rule, with three named exceptions (DEBT-2.2, ST-4, reconciling).** A stored number is shown divided by 100, with the currency's decimal places, or with 0 places when the number format hides fractions (`hideFraction`), rounded half away from zero (Actual's `Intl.NumberFormat`, `useFormat.ts:161-211`), so 50000 is `¥500` in a 0-place budget and `$500.00` in a 2-place one. Two exceptions are the DEBT-2.2 shortfall message and the ST-4 notice on a statement that does not close. Each rounds **up** to the next whole major unit when the budget's number format hides fractions (`hideFraction`) or the currency has 0 places, so it never understates what is missing; the checks behind them test the exact integers. The third: in a currency with fewer than 2 places, the reconcile bar shows **both decimals** for Cleared and Difference when the stored value is not a multiple of 100, so a yen account 36 short of its statement reads `0.36` and not `0`. In a CSV or other text export it is shown with 2 decimal places, so 50000 is `500.00` and an export never rounds. Integer columns such as `total_cents` always hold the stored integer. Display rounding is presentation only: no stored integer, total, identity or export column uses a rounded value, and CSV exports never round. For a 2-place currency every rule above gives the same text (USD: `-5000` is `-50.00`). This covers the tax summary `total` (TAX-5), the `#goal` note line (DEBT-8.2) and every report. Copy shows the currency's symbol, placed and spaced by the budget's `currencySymbolPosition` (`before` or `after`) and `currencySpaceBetweenAmountAndSymbol` (`true` puts a narrow no-break space between the symbol and the amount, otherwise there is none) preferences. When a preference is unset it follows Actual's default (`useFormat`: symbol before, no space), so Veritas reads exactly as Actual does. A new Veritas budget writes what Actual's currency picker writes (`Currency.tsx:115-122`): the number style from the currency table, `hideFraction` true for a 0-place currency and false otherwise, the position (`before` when the currency's symbol goes first, else `after`), and the space preference `true` when the symbol goes after the amount or the symbol is the currency code itself (as with CHF), otherwise `false`. Examples: a new EUR budget reads `1.234,56 €`, a new USD budget reads `$1,234.56`, a new CHF budget reads `CHF 1'234.56`, and a new JPY budget hides the fraction. A `$` in a copy template in these specs stands for that symbol, so FC-3 notes print `¥`, `€` or no symbol as the budget's currency says.
- **CLS-12.4** Rounding to whole major units (FC-3 notes) rounds to a multiple of 100 stored units in every currency (D83, CLS-12.18 rule 4).
- **CLS-12.5** Integer arithmetic, rounding rules and identities do not depend on the number of places. Nothing stored, summed or compared goes through a float. The one float step is the reading of typed text, which reproduces Actual's own (CLS-12.17).
- **CLS-12.6** Example, USD, made-up amounts: `12345` shows `123.45` and rounds to `12300` to the nearest whole dollar. An FC-3 note of 7089 rounds to 7100.
- **CLS-12.7** A budget whose `defaultCurrencyCode` is not in Actual's table uses 2 places, as Actual does (`?? 2`, D62). The audit lists it (R-REL-2). This is a rule, not a question.
- **CLS-12.8** to **CLS-12.14** are retired. They described a register scale (R) and a budget scale (B), the mixed numbers between them, the CLS-12.11 conversions and the 0-place goals screen. Actual 26.12 stores every currency at 2 implied decimals and no longer has a budget scale (`store-every-currency-at-two-decimals`), so Ryan replaced D63, D74 and D77 with D83 on 2026-12-01. The ids stay so old citations resolve. What each one said now lives here:
  - CLS-12.8 (follow Actual path by path, D63): the principle stands, and its target moved. See CLS-12.15.
  - CLS-12.9 (the two scales) and CLS-12.10 (mixed numbers, the fixed "budgets at {places}" line): gone. There is one scale (CLS-12.15), so no number mixes two, and no screen, answer or card carries the line.
  - CLS-12.10's dashboard paragraph (D74, cards moved to the register scale): gone. Cards read the stored integers as Actual's cards do, with no rescaling, so Veritas equals Actual on every card in every currency.
  - CLS-12.11 (conversions Veritas makes itself, funded-principal rounding): gone. Nothing is converted. Loan funding writes the principal exactly (CLS-12.18 rule 5).
  - CLS-12.12 (the 0-place worked example): replaced by CLS-12.21.
  - CLS-12.13 (the oracle gate): replaced by CLS-12.22.
  - CLS-12.14 (goals screen without 2 places, D77): gone. A goal in a yen budget is a goal in any budget (DEBT-8, FC-6). The neutral tone, the "spending recorded" lines and the fifth pace-line state are removed.
- **CLS-12.15** **One scale (D83, Ryan, 2026-12-01).** Every stored money integer, in every currency, has 2 implied decimals: hundredths of the major unit. `150000` is ¥1,500.00 in a yen budget and $1,500.00 in a dollar budget. Actual 26.12 states it in `IntegerAmount`'s own comment, "Always two implied decimals, whatever the currency: ¥1,500 is 150000" (`reference/actual/packages/loot-core/src/shared/util.ts:416`), and removed the `decimalPlaces` divisor from `integerToCurrency` (`util.ts:448-453`). Register rows, balances, budget cells, holds, goals, loan funding, rule and schedule amounts, Monte Carlo settings and every report figure share this scale. Nothing is stored at "the currency's places". The currency's places decide only how a number is shown (CLS-12.3), how typed digits are read in a digits-only field (CLS-12.17) and what a movement note prints (CLS-12.19).
- **CLS-12.16** **What Veritas reads and writes, by item.** All integers below are on the one scale.

  | Item | Where | What Veritas writes |
  |---|---|---|
  | Transaction amount, balance, every report figure | `transactions.amount`, derived | typed text read by CLS-12.17 |
  | Budget cell (budgeted) | `zero_budgets.amount` | typed text read by CLS-12.17, exactly as typed, never converted |
  | A month's hold | `zero_budget_months.buffered` | the clamped hold of TB-5.2, in stored units |
  | Stored goal | `zero_budgets.goal`, `long_goal` | Veritas's own goal (D36, DEBT-8.2) writes its target; Veritas never writes a goal figure for any other reason. Read by TB-3.3 |
  | Veritas goal target and contribution, scenario goal contribution | `veritas_goal.target_cents`, scenario events | typed text read by CLS-12.17 |
  | Loan funding | the principal category's `zero_budgets.amount` | the principal row's magnitude `P`, exactly, then clamped to To Budget (DEBT-6 A.6) |
  | Rule and schedule amounts | `rules`, `schedules` JSON | typed text read by CLS-12.17. Veritas has always written these at 2 places |
  | `#goal` note line (DEBT-8.2) | `notes` text | the target divided by 100 as text with 2 decimals and no separators, in every currency: 3000000 is `#goal 30000.00` in a yen budget |
  | Goal templates (`goal_def`, `#template` lines) | written by Actual only | major units as the user typed them. Actual 26.12 turns them into 2-place integers when it runs them (`category-template-context.ts` `runGoal`, `amountToInteger(amount)`). Veritas never runs templates (D15) |
  | Movement note | `notes.note` text | CLS-12.19 |
  | Monte Carlo and balance forecast settings | widget `meta` JSON | amounts in these settings are minor units on the one scale (`monteCarloSimulation.ts` `createMonteCarloLumpSum`: `1_000_000` is 10,000.00) |

- **CLS-12.17** **Display and entry (D83).**
  - **Show.** A stored number is shown by CLS-12.3: divided by 100, with the currency's places, rounded half away from zero, or with 0 places when fractions are hidden. This is Actual's `useFormat` `format` (`desktop-client/src/hooks/useFormat.ts:161-211`). A stored fraction is kept and not shown: ¥1,500.50 (150050) reads `¥1,501`.
  - **Read typed text.** Text becomes an integer exactly as Actual's `fromEdit` does: arithmetic, else a plain amount (`useFormat.ts:234-265`), then `Math.round(amount * 100)` (`amountToInteger`, `util.ts:533-540`), in every currency. Veritas keeps its existing step that reproduces this (`evaluate_amount`, `js_round`) and confines it to turning text into an integer. Nothing after that step touches a float. `Math.round` sends a tie toward positive infinity, and the multiplication is done in floating point as Actual does it, so `1.005` yen reads `100`, not `101` (1.005 * 100 is 100.49999999999999 in IEEE arithmetic). Yen `1500` reads 150000, `1500.5` reads 150050 and `0.004` reads 0.
  - **Edit text.** The text offered for editing is the stored value divided by 100 with the currency's places, except that a stored fraction shows both decimals (`value % 100 != 0` shows 2 places) unless fractions are hidden, which always shows 0 places (`forEdit`, `useFormat.ts:214-232`).
  - **An unedited field commits the stored integer.** When the field shows rounded text (fractions hidden), saving without typing writes back the integer the field was opened with, never the integer parsed from the rounded text. Actual does this (`AmountInput.tsx:86-90,109`, `exactAmount`), so ¥1,500.50 (150050) with fractions hidden stays 150050 when saved unedited, and becomes 150100 only if the user types `1501`.
  - **Digits-only fields.** A field that reads digits only (Actual's `autoDecimals`, `AmountInput.tsx:141-162`) reads the digits as the currency's smallest displayed unit: in a yen budget `5000` is ¥5,000 and is stored 500000, and in a dollar budget `5000` is $50.00 and is stored 5000.
  - **Where a field names a scale.** No Veritas field, command or read takes a `decimalPlaces` argument for a budget amount any more. Places belong to display only.
- **CLS-12.18** **Rounding rules (D83).** Each one names where the leftover goes.
  1. **Stored integers never round.** Nothing in storage, a total or an identity uses a rounded value.
  2. **Display** rounds half away from zero on the exact decimal `x / 100` (CLS-12.3). The DEBT-2.2 and ST-4 exceptions in CLS-12.3 round up, and its reconcile exception does not round. A negative that rounds to 0 prints without a minus: -20 in a yen budget reads `¥0`, as Actual's formatter does (`util.ts` `formatter.format`, which turns `-0` into `0`).
  3. **Typed text** rounds once, by CLS-12.17 (`Math.round`, ties toward +infinity). That is the only place a typed fraction below 0.01 is lost.
  4. **Whole major units** (FC-3 notes) round to a multiple of 100 stored units in every currency, in the direction the rule that asks for it gives (FC-3: half up).
  5. **Funding a loan's principal** writes `P` exactly: no division, no rounding, no leftover. The principal envelope then ends at 0 to the cent. Display may round `P` (¥32,049.50 shows `¥32,050`), the stored cell does not.
  6. **Movement note** text follows CLS-12.19.
  7. **Tones.** Where Veritas draws a tone Actual draws (a negative balance, a funded or underfunded goal on the Budget screen), the comparison is done on the numbers as displayed, the way Actual does it (`desktop-client/src/components/budget/util.ts:77-152`, `getGoalDifference`), so a balance of -49 in a yen budget, which reads `¥0`, is not drawn as overspent. Veritas's own states compare exact stored integers: a goal is `reached` when `available >= target` (DEBT-8.2), and nothing in this rule changes that. This is a deliberate difference from Actual's goal ring and colours only where the two disagree by less than one displayed unit.
  8. **No new division.** D83 adds none and deletes CLS-12.11's `P / 10^(2 - places)`. Every existing division keeps the rounding rule its own section states.
  9. **Redaction rounding** in the snapshot export (D87, snapshot.md SNAP-7) rounds each exported amount to the nearest 10 or 100 whole units, half away from zero, from the exact figure and for the exported text only. Nothing stored, summed or compared uses it, and no leftover is placed anywhere: rounded parts may not add up to a rounded total, and the export's header says so. Percentages only (SNAP-7.8 to SNAP-7.15) is not rounding: it replaces amounts with shares of a base and prints no amount.
- **CLS-12.19** **The movement note (D83).** When a budget move writes a month note, the amount in "Reassigned {amount} from {from} → {to} on {Month dd}" is `integerToCurrencyWithDecimal(amount, currencyCode)` (`loot-core/src/server/budget/actions.ts:784-830`, `util.ts:456-480`): the stored amount divided by 100, printed with the budget currency's places (2 for a code that is not in the table, CLS-12.7), rounded half away from zero, comma for thousands and dot for the decimal point, no currency symbol. The server never applies the budget's number format, `hideFraction` or symbol settings, because only the client sets them (`setNumberFormat` is called from `useFormat.ts` only). Examples, in stored units: USD 123456 reads `1,234.56`. JPY 2000000 reads `20,000`, JPY 50049 reads `500`, JPY 50050 reads `501`, JPY -50050 reads `-501`, JPY -20 reads `0`. Veritas's old rule, which multiplied by `10^(2 - places)` to imitate Actual 26.11's divisor, is deleted, so a yen move of ¥20,000, stored as 2000000, now reads `20,000`, not `20,000.00`.
- **CLS-12.20** **Data saved at the old scale (D83).** Actual 26.12 migrates nothing: its one migration adds a dashboard column and rescales no amount. A budget last written by Actual 26.11 or earlier, or by a Veritas build before D83, in a currency whose places are not 2, can hold amounts on the old budget scale, where ¥30,000 was stored as `30000`. Under CLS-12.15 that cell reads ¥300. Actual 26.12 reads and shows it the same way, and its release note tells users to enter the amounts again.
  - **Which values can be old.** `zero_budgets.amount`, `zero_budgets.goal`, `zero_budget_months.buffered`, and Veritas's `veritas_goal.target_cents`. Rule and schedule amounts typed in Actual 26.11's screens can be old too, but Veritas cannot find them, and Veritas's own bill editor always wrote them at 2 places. Goal templates and `#goal` text are in major units and are not affected (release note: "goal templates are unaffected").
  - **Veritas never guesses and never rewrites.** It does not decide which cell is old, it does not multiply anything, and it shows every stored integer as CLS-12.17 says (CLS-12.2). A cell of 30000 reads ¥300.
  - **The marker's home.** The marker is a Veritas-owned meta row, key `amount_scale`, in a `veritas_*` table. It is never written to an Actual table or to `__meta__`, so the Actual file still round-trips unchanged (CLS-12.2). Its states are absent and `2dp`.
  - **The notice.** Veritas stamps `2dp` when it creates a budget. A budget whose currency does not have 2 places, with no marker and at least one non-zero value of the four kinds above, shows a notice on the Budget screen, the Goals screen and the Import review screen (MIG-4.6): "Some budget amounts, holds or goals in this budget may show 100 times too small, because Actual 26.11 or an older Veritas saved them at {currency}'s own scale. If any look wrong, enter them again. If they're right, dismiss this." Dismissing it, from the notice or from the audit, stamps `2dp`. The audit (R-REL-2) lists an informational finding with the counts above 0, each singular or plural, joined as "3 budget amounts, 1 hold and 2 goal targets" (the kinds are "budget amount", "hold", "goal figure from Actual" for a `zero_budgets.goal` cell and "goal target" for a Veritas goal), until the marker is stamped, and then it is gone. It does not make the budget read-only (D51).
  - **A known false positive, accepted.** A yen budget created and filled in Actual 26.12 has no marker either, and nothing in the file tells it from an old-scale one, because Actual 26.12 writes no mark and rescales nothing. It gets the notice once. The user dismisses it and it does not return. Veritas does not guess to avoid this. Choosing a currency without 2 places in Settings on a budget with no marker shows the notice too, for the same reason, and the setting never writes the marker (CLS-12.23).
  - **Where the amounts are risky: the To Budget actions.** See TB-2.7.
  - **No special state handling.** A goal whose target is old and reads 100 times too small can reach `available >= target` early and become `reached`. Re-targeting returns it to `active` (DEBT-8.2, D71), and that is the fix. Veritas adds no rule for it.
  - **A fix-up that multiplies old values by 100 is not part of this decision.** Ryan ruled on 2026-12-01 that there is no fix-up (FIN-6), which is what Actual does.
  - **The interim guard.** Until the code for CLS-12.15 to CLS-12.19 lands, a budget whose currency does not have 2 places opens read-only (Ryan, 2026-12-01). The change that lands the code removes the guard in the same change.
- **CLS-12.21** **Worked examples, yen (made-up amounts, stored units).**
  1. **One scale, nothing mixes.** The user types a 500 yen coffee in the register: `-50000`. The user types 30000 yen for Food in a budget cell: `3000000`. Income of ¥50,000 is `5000000`. The envelope has budgeted 3000000, spent -50000, balance 3000000 + (-50000) = **2950000**, shown ¥29,500 (budgeted ¥30,000, spent printed as ¥500 by the Budget screen, D78). To Budget is 5000000 - 3000000 = **2000000**, shown ¥20,000, a true figure. No fixed line appears anywhere.
  2. **The same budget with an old cell.** Food's cell was saved by Actual 26.11 as `30000`. Budgeted 30000, spent -50000, balance **-20000**, shown -¥200. Actual 26.12 shows exactly this, and so does Veritas, with the CLS-12.20 notice. No number is changed.
  3. **Typed text.** `1500` reads 150000. `1500.5` reads 150050. `0.004` reads 0. `1.005` reads 100. `-0.005` reads 0 (Math.round of -0.5 is -0, stored as 0).
  4. **Display.** 150050 shows `¥1,501`. -150050 shows `-¥1,501`. 150049 shows `¥1,500`. -20 shows `¥0`. With a 2-place currency, 150050 shows `$1,500.50`.
  5. **Fractions hidden, unedited save.** Stored 150050, fractions hidden. The field shows `1,501`. Saving without typing writes 150050. Typing `1501` writes 150100.
  6. **Movement note.** On December 1, moving 2000000 from Food to Transit in budget month 2026-12 appends the line `- Reassigned 20,000 from Food → Transit on December 01` to that month's note (note id `budget-2026-12`).
  7. **Loan funding.** A payment's principal row is -3204950 (¥32,049.50). `P` is 3204950, and the principal category's cell rises by 3204950 if To Budget holds that much. The envelope's available is 0 after the payment's own row posts, to the unit. With To Budget of 2000000 the cell rises by 2000000 and the payment flow shows "Funded ¥20,000 of ¥32,050".
  8. **Whole-unit note.** An FC-3 note of 5004950 rounds half up to a multiple of 100: 5004950 / 100 = 50049.5, which rounds to 50050, so the note's figure is 5005000, shown ¥50,050. For USD, 7089 rounds to 7100 (CLS-12.6).
  9. **A goal in a yen budget.** Target 15000000 (¥150,000), a ¥500 purchase -50000 in its category. Spending to date is 50000, shown ¥500. Its suggestion, ETA and pace line follow DEBT-8.1 and FC-6 as for any currency. There is no "spending recorded" line.
  10. **Tax summary.** An expense row of -50000 (¥500) in an outflow bucket, for example medical, counts 50000 (TAX-4: outflow counts `-amount`): `total_cents` 50000, CSV `total` `500.00` (2 decimals, never rounded, TAX-5), screen `¥500`.
- **CLS-12.22** **The oracle gate (D83).** No screen or export for a budget without 2 places ships until the oracle has reproduced one JPY budget at the pinned Actual tag (26.12.0 or later): the register rows, the budget cells, the envelope sheet, a movement note and the tax summary of CLS-12.21 items 1, 3, 4, 5, 6 and 10. Text-to-integer, integer-to-text and note vectors come from Actual's own `useFormat` and `util.ts` functions and the server's `addMovementNotes` run at the pinned tag, never from hand-written expectations. The JPY fixture built for 26.11 is regenerated and its budget-cell expectations are rewritten on the one scale. Actual's currency table still has only 0-place (IRR, JPY, KRW) and 2-place currencies (`currencies.ts`), so a 3-place budget cannot be reproduced. For a currency with places other than 0 or 2 the rules above are Veritas's own extension of one scale: stored at 2 decimals, shown with the currency's places (a 3-place amount shows a trailing 0 that is never stored), ruled by Fred on 2026-12-01 with no oracle.
- **CLS-12.23** **Choosing the budget's currency (#202).** The budget's currency is the synced preference `defaultCurrencyCode`, and an empty or missing value means no currency. Settings, Currency lists Actual's currencies (`currencies()`) and shows the budget's as `code - name (symbol)`, as Actual does, or "None" when it has none.
  - **What a choice writes.** A currency with a code writes `defaultCurrencyCode`, `numberFormat` (the currency's), `hideFraction` (the text `true` for a currency with 0 places and `false` otherwise, written either way), `currencySymbolPosition` (`before` if the symbol comes first, else `after`) and `currencySpaceBetweenAmountAndSymbol` (`true` if the symbol comes after the amount or is the code itself, as in `CHF 100`), exactly as Actual's Settings, Currency does (`Currency.tsx:112-124`). Choosing None writes `defaultCurrencyCode = ''` and nothing else, so JPY and then None leaves `hideFraction` at `true`, as Actual does. Undo puts every one of the five back exactly as it was, whether it was absent, `false` or `true`.
  - **Nothing else changes.** No stored integer, no `veritas_*` row and no `amount_scale` marker is written, because the setting never guesses which amounts are old (CLS-12.20) and the marker is not an undo step. It is one undo step, "Change Currency", that restores all five preferences. Choosing the budget's own code when all five preferences already hold what that currency writes is not a change and makes no undo step. If any holds something else, for example the symbol was moved after the amount in Actual, choosing the same code rewrites them and is one undo step, as Actual's picker does. A code `currencies()` doesn't list is refused as `Invalid`, and a read-only budget is refused. A budget that already has a currency may change it, including back to None, as Actual allows: nothing is converted, only how amounts are shown.
  - **Example (cents).** A budget with no currency stores `150050`. Choosing USD shows $1,500.50. Choosing JPY instead shows ¥1,501, `150050` stays as it is, and an OFX export writes `1500.50` with `CURDEF` JPY (XPR-1.5). Choosing None afterwards leaves `hideFraction` at `true`, so the same `150050` shows as `1,501` with no symbol and the cents hidden. That is Actual's behavior, not a fault, and it can only happen under None: choosing any currency rewrites `hideFraction`.
  - **Choosing the same currency again does nothing visible in Veritas's Settings.** Ryan checked this in the running app (2026-12-13): picking the currency that is already selected changes nothing on screen and adds no undo step, so in practice the shell does not send the budget's own code. The rewrite described above is reachable from Actual's picker, not from Veritas's. A budget whose preferences drifted from its currency (a symbol moved by hand in Actual, an absent `hideFraction`) is put right with the controls of CLS-12.24, one preference at a time, or by choosing another currency and then this one.
- **CLS-12.24** **Number format, decimal places and symbol, apart from the currency.** Settings, Budget has four controls under Currency that change one preference each, exactly as Actual's Settings does (`Format.tsx`, `Currency.tsx:124-190`). Choosing a currency (CLS-12.23) still writes all of them at once; these change one without touching the currency or the other three.
  - **The controls.** Labels are Actual's.
    | Control | Shown | Writes | Values |
    |---|---|---|---|
    | Number format | always | `numberFormat` | `comma-dot` `1,000.33`, `dot-comma` `1.000,33`, `space-comma` `1 000,33` (a narrow no-break space), `apostrophe-dot` `1'000.33`, `comma-dot-in` `1,00,000.33`. While decimal places are hidden the examples drop the fraction: `1,000`, `1.000`, `1 000`, `1'000`, `1,00,000` |
    | Hide decimal places | always | `hideFraction` | the text `true` (on) or `false` (off), written either way |
    | Symbol position | only when the budget has a currency | `currencySymbolPosition` | `before`, shown as `Before amount (e.g. $100)`, or `after`, shown as `After amount (e.g. 100 $)`. The symbol in the examples is the budget currency's, `$` when it has none listed, and a space shows in them while "Add space" is on |
    | Add space between amount and symbol | only when the budget has a currency | `currencySpaceBetweenAmountAndSymbol` | the text `true` (on) or `false` (off), written either way |
  - **One preference, one undo step.** A change writes only its own preference and leaves the other four, the currency code included, as they were. Each is one undo step: "Change Number Format", "Change Decimal Places", "Change Symbol Position" and "Change Symbol Spacing". Undo puts the preference back exactly as it was, an absent row, a `false` or a `true` alike.
  - **The value already stored is not a change.** When the preference already holds the text the control would write, nothing is written and there is no undo step. An absent row is not the same text as `false` or `before`, so writing it is a change. Re-picking the value a picker already shows does nothing visible in the running app (CLS-12.23), so in the shell this rule guards the core, not the user.
  - **A later currency choice overwrites them.** Choosing a currency writes `numberFormat`, `hideFraction`, `currencySymbolPosition` and `currencySpaceBetweenAmountAndSymbol` again as CLS-12.23 says, and the settings made here are gone. Choosing None leaves them as they are.
  - **Display only.** No stored integer, no `veritas_*` row and no `amount_scale` marker changes (CLS-12.15, CLS-12.20). Every figure the app formats from the budget's preferences is formatted again with the new ones.
  - **Places and rounding.** The places shown are 0 when `hideFraction` is `true`, else the currency's own, as Actual's `formatDisplay` does (`useFormat.ts:168-176`). With decimals hidden, CLS-12.3 rounds half away from zero, and a negative that rounds to zero has no minus. A currency with 0 places (JPY, KRW, IRR) shows 0 places whether Hide decimal places is on or off, so turning it off never shows fractions in yen: `150050` reads `¥1,501` either way. A budget with no currency has the table's None row, 2 places, so JPY, then None, then Hide decimal places off reads `150050` as `1,500.50`, with no symbol. Before that last step JPY then None left `hideFraction` at `true` (CLS-12.23), and it reads `1,501`.
  - **Round-up exceptions still round up.** The DEBT-2.2 shortfall and the ST-4 notice round **up** to the next whole unit whenever decimals are hidden, on a 2-place currency as on a 0-place one (CLS-12.3). With decimals hidden on a USD budget: a shortfall of `2001` reads `$21`, `2000` reads `$20` and `1` reads `$1`. An ST-4 gap of `101` reads `$2` ("The lines above are $2 short of closing equity."), where rounding to nearest would read `$1`. With decimals shown they read `$20.01`, `$20.00`, `$0.01` and `$1.01`. The checks behind them still test the exact integers.
  - **Exports and notes do not follow these controls.** The CSV files, the OFX file and the JSON file write every amount as a decimal with 2 places, a dot, no thousands separator and no currency symbol, whatever the four controls hold (CLS-12.3, XPR-1.5): `150050` is `1500.50`. The `#goal` note line the same way (`#goal 1500.00`, DEBT-8.2). The JSON file's `format` object records the preferences themselves (docs/schemas/export-1.md), so it is the one place a changed control shows, and none of its amounts change. A CSV export made before and after changing all four controls is byte for byte the same file.
  - **Refusals.** A read-only budget is refused. The core reads `numberFormat` and `currencySymbolPosition` as text, and a value that is not one of the five formats or not `before`/`after` is refused as `Invalid` and writes nothing. The shell can send only the listed values.
  - **Example (USD, stored `123456`).** The defaults read `$1,234.56`. `dot-comma` reads `$1.234,56`. Hide decimal places reads `$1,235`, rounded half away from zero by CLS-12.3. Symbol position `after` with the space on reads `1,234.56 $`, the space a narrow no-break space. All four together read `1.235 $`. Each is its own undo step, and four undos return `$1,234.56`.
  - **Example (USD, decimals hidden, ties and signs).** `123450` reads `$1,235`, the tie going away from zero. `-123450` reads `−$1,235` with a true minus (U+2212), the tie going away from zero too. `123449` reads `$1,234`. `-20` reads `$0` with no minus, because it rounds to zero. **Example (JPY).** `150050` reads `¥1,501` with Hide decimal places on or off.

## CLS-13 Matching names (moved from the retired assistant spec, 2026-12-26)

One key decides whether two category or group names are the same. The migration (MIG-4.2 S3, MIG-6.2) and the proposal references (D87) both use it.

- **CLS-13.1** **The key.** Both the asked name and each candidate name become a key the same way: fold case and accents, read `&` as `and`, treat any run of characters that is not a letter or digit as a word break, drop a leading `the`, `my` or `our`, then make each word singular (`ies` to `y` for words over 4 letters, otherwise drop a trailing `s`, but not `ss`, for words over 3 letters). On the asked name only, a trailing `category`, `categories`, `envelope` or `envelopes` narrows the match to categories (envelopes), `group` narrows it to groups, and `<name> in <group>` narrows it to that group's category.
  - **Exactly one exact key match:** that is the one meant.
  - **More than one exact match, of any mix:** none is chosen, and the person picks.
  - **No exact match:** none is chosen. The closest names are offered (CLS-13.2), and the person may pick any item of that kind that the change can use (a `budget.set` or `budget.move` offers no income envelope, PROP-3.7 and 3.8).
  - **Examples (tests).** "the Groceries envelope" and "food envelope" narrow to the categories Groceries and Food, as "food category" does.
- **CLS-13.2** **Closest names.** At most 3, from the candidates ranked in tiers: (1) the candidate key starts with the asked key, (2) it contains it, (3) the asked key contains the candidate key, (4) any other candidate, kept only if its edit distance (Levenshtein, on keys) from the asked key is at most 2. Within a tier, sort by edit distance, then by name ignoring case. A name appears once. The core never guesses which one was meant.
