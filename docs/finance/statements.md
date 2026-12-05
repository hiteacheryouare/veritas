# Net Profit, Sankey and statements (R-REP-2, R-REP-6, R-REP-7)

Status: draft for Gate 0. Owner: Fred. Builds on classification.md (cited as CLS-n). All amounts are integer cents. There is no division anywhere in this file, so there is no rounding.

## ST-1 Net Profit and Net cash flow (R-REP-2)

Definitions are CLS-6. Restated as the Net Profit report layout. The line names here are the Net Profit screen's labels and follow ST-10.1, which supersedes any other wording of them in this file:

| Line | Value |
|---|---|
| Income | `income_total` |
| Expenses | `expense_total` (interest, fees and escrow are included) |
| **Net Profit** | `income_total - expense_total` |
| Debt paydown (principal) | `debt_paydown` |
| Savings | `savings_total` |
| **Net cash flow** | `net_profit - debt_paydown - savings_total` |
| Unreviewed transfers (only shown when non-zero, shown below Net cash flow, never inside it) | `unreviewed_total` (CLS-6), positive = money out |

Rules:

- **ST-1.1** Only rows with `leg != mirror` and kinds `income`, `expense`, `debt_principal`, `savings_contribution` contribute. `internal_transfer`, `starting_balance` and `adjustment` never appear in Net Profit.
- **ST-1.2** Refunds reduce expenses. A period's `expense_total` may be negative. It is shown as a negative number, never moved to income.
- **ST-1.3** Hidden and archived categories are included and labeled (R-REP-3).
- **ST-1.4** "Net cash flow" is the net change of the on-budget accounts from operations: see ST-6 for the proof that it equals the change in on-budget balances.
- **ST-1.5** Net cash flow has one definition everywhere (CLS-6). `unreviewed_total` is shown directly under it. ST-6 subtracts it in a separately named subtotal.
- **ST-1.6** Every number drills down to its rows, listing primary legs only, sorted by date then id.

## ST-2 Net worth

- **Balance of an account on date D** = sum of `amount` over its rows (CLS-1: alive, `is_parent = 0`) with `date <= D`. Children count, the split parent does not, so no double count.
- **Net worth on D** = sum of all account balances, every account, on-budget and off-budget, open and closed (edge case 18). Assets minus liabilities, because a liability balance is negative.
- **Asset or liability.** The side is decided by the sign of the balance on date D: positive is an asset, negative is a liability. An overpaid loan (positive balance) is therefore an asset that day, and an overdrawn checking account is a liability that day. `veritas_account_meta.kind` only decides where an open account with a zero balance is listed and how the account is labeled. Net worth never depends on the side.
- Closed accounts appear on a balance sheet whenever their balance on that date is non-zero. A zero-balance closed account is omitted.
- Deleted (tombstoned) accounts that still have live rows are treated the same way as closed accounts, labeled `deleted`. Their rows are never dropped from history. Actual's budget screen is unchanged by this.

## ST-3 The four statements (R-REP-7)

Header on every statement: configurable entity name (stored as the `veritas_meta` row with key `entity_name`, the trimmed text, one line of at most 100 characters: a name containing a line break is refused as `Invalid`, and 100 characters means 100 Unicode scalar values; unset or blank falls back to the budget's name; setting it is one undo step; the Tax summary PDF's header uses the same name), statement title, period or as-of date, currency. The statement title carries an asterisk, and this footnote, muted and starting with the asterisk, sits at the bottom of every statement on screen, and once, on the back page, in every PDF (a PDF opens on a Veritas cover with the statement's title, period and entity, and closes on a back page with the export date and this footnote): "* This is an illustrative representation of what such a statement would look like, built from your own records. It has not been prepared, reviewed or audited by an accountant and should not be relied on for legal, tax, lending or investment purposes." Nothing sits beside the entity name (owner ruling, 2026-11-25, which removes "Unaudited. Obviously."; the sentence is `StatementDocument.footnote`). Otherwise the mockup wins on copy (ST-10), except for the titles below. Amounts shown in dollars and cents from cents. Liabilities and expenses are displayed as positive numbers under their own heading. A negative amount is shown in parentheses, for example `(36.00)`, on the four statements and in their PDFs. The Net Profit screen, the dashboard cards and the tax summary show a true minus sign instead (ST-10.4). Statement titles are in Veritas's sentence case (Architect ruling, 2026-11-16, which supersedes the mockup's Title Case at `statement.html:50-51`): proper terms such as Net Profit keep their capitals.

| Statement | Date basis | Layout |
|---|---|---|
| Balance sheet | As-of date D | Assets (accounts grouped by account group, see "Balance sheet groups" below), Total assets. Liabilities (same), Total liabilities. **Net worth = total assets - total liabilities.** |
| Income statement | Period | Revenue by income category (grouped), Total revenue. Expenses by category group then category, Total expenses. Net income = Net Profit (ST-1). Interest and fees are expense lines like any other. |
| Statement of owner's equity | Period | See ST-4. The screen's tab reads "Owner's equity". |
| Cash flow statement | Period | See ST-6. The screen's tab reads "Cash flow". |

**Balance sheet groups.** The headings are the user's own account groups (`account_groups`, `accounts.account_group_id`), used exactly as written, with a subtotal like any group. The statement never relabels a user group as a type. Accounts with no account group, or whose group was deleted, are listed together in a final section headed "Other accounts" for assets and "Other liabilities" for liabilities, with a subtotal like any group, so no account sits outside a heading. The section is omitted when empty. In every section, user group, Other accounts / Other liabilities or fallback, the screen shows a subtotal only when the section holds more than one account, and the core always carries the section's total. ST-2 still decides the asset or liability side by the balance sign, never by group.

**Budget with no account groups.** Architect ruling: when no account group exists in the file, the balance sheet groups by the on-budget flag instead of by user group. A deleted (tombstoned) account group does not count as existing, so a file whose groups are all deleted is a file with no account groups. The side is ST-2's, by balance sign. The heading is chosen within that side by the on-budget flag only: assets get Cash (on budget) or Investments & Other assets (off budget), and liabilities get Credit (on budget) or Loans (off budget). ST-9.1's liability rule does not pick the heading here, so an account never appears under a heading that belongs to the other side. An overpaid off-budget loan, an asset by sign, sits under Investments & Other assets and never under Loans. An overdrawn on-budget checking account, a liability by sign, sits under Credit. An empty heading is omitted, and subtotals follow the rule above. This fallback applies only when no account group exists. As soon as one live group exists, the user's groups and "Other accounts" / "Other liabilities" apply and these headings are not used. Example, in cents (made up): groups CHK 3902774 and SAV 565060 in group "Cash", WAL 12000 and BRK 2738850 in no group. The sections are Cash 4467834 and Other accounts 2750850, Total assets 7218684. With no live groups, WAL is on budget and BRK is off budget: Cash 4479834 (3902774 + 565060 + 12000) and Investments & Other assets 2738850, Total assets 7218684. Now add an off-budget loan AUTO with balance +500 (overpaid) and an on-budget checking account OD with balance -2000. AUTO is an asset by sign and sits under Investments & Other assets, which becomes 2739350 (2738850 + 500). OD is a liability by sign and sits under Credit with 2000. Total assets 7219184 and Total liabilities 2000 (the side totals follow ST-2), and net worth is 7217184 either way.

Checks that must hold on every fixture and in every test (each one failing is a defect, never a rounding gap):

1. Balance sheet: total assets - total liabilities = net worth.
2. Income statement net income = `net_profit` of ST-1 for the same period.
3. Equity statement closing equity = balance sheet net worth at the period end (ST-4).
4. Cash flow statement closing balance = sum of on-budget balances at the period end (ST-6).

### ST-3.1 Statement packet

A PDF can carry the user's own pages between the cover and the back page: a preface, notes under each statement, custom Markdown pages and charts from the dashboard or the Sankey report. The layout and text are kept on the Mac per budget and statement year, never in the budget file. Notes are the user's own words and carry no figures from the core. They are keyed by the year the export ends in: every export ending in the same year prints the same notes, so a January to March export and a January to December export share them, and a single balance sheet keys by its as-of year.

- The footnote is on the back page only, once, word for word, whether or not the packet holds statements. A chart-only packet still ends on it, because its numbers are derived from the user's records.
- The footnote's wording covers the statements. Prefaces, notes, custom pages and charts are the user's own and it does not vouch for them.
- The heading above a statement's notes is "Notes", and nothing longer: no "Notes to the financial statements", no "disclosures". Notes follow the statement's last line and its ST-4 notice, before the back page.
- Chart pages carry the chart's own title and period. Amounts keep ST-10.4's true minus sign, never parentheses, which belong to the four statements.
- A packet with no statement has the cover title "Financial statements" with the entity name, no period and no asterisk.

## ST-4 Statement of Owner's Equity and the reconciliation

Opening equity = net worth on the day before the period starts. Closing equity = net worth on the last day of the period.

Every reconciling line is defined here. There are no others, and there is never a plug.

| # | Line | Formula over the period (primary legs unless stated) | Why it exists |
|---|---|---|---|
| E1 | Net income | `net_profit` | Earned minus spent |
| E2 | Capitalized transfers | minus the sum of `amount` for rows of kind `expense` or `income` that are on<->off transfers (CLS-4 rows 8 and 9) | Money left the budget as an "expense" but is still owned as an off-budget asset. Net worth did not fall, so equity adds it back. A row with amount -50000 adds +50000 |
| E3 | Starting balances | sum of `amount` for kind `starting_balance` (all accounts) | New accounts bring opening wealth |
| E4 | Reconciliation adjustments | sum of `amount` for kind `adjustment`, source `reconciliation` | Unexplained cash difference found at reconcile |
| E5 | Off-budget revaluations | sum of `amount` for kind `adjustment`, source `offbudget_revaluation` | Asset value changes (house, brokerage). Non-cash |
| E6 | Unpaired transfer legs | sum of `amount` of rows flagged `unpaired` whose kind is `internal_transfer`, `debt_principal` or `savings_contribution` (all accounts, both rows of a one-way link) | One side of a transfer is missing, the link is not reciprocal, or the two amounts do not net to zero (edge case 4), so net worth moved with no matching partner. Zero on a clean file. A flagged problem, not a plug |
| E7 | Transfers in transit | sum of `amount` of rows that belong to a paired transfer, dated inside the period, whose partner is dated outside the period (all accounts) | Actual does not sync transfer dates. A pair split across two periods moves net worth in the period of each leg. Zero over any range that contains both legs, and always zero when Veritas wrote both legs on the same date |

**Closing equity = opening equity + E1 + E2 + E3 + E4 + E5 + E6 + E7**, to the cent.

Why it closes: classify every row's effect on net worth (the sum of balances). A transfer pair nets to zero, so `debt_principal`, `savings_contribution`, `internal_transfer` change nothing. Non-transfer `income` and `expense` rows change net worth by their amount, which E1 captures. `income` and `expense` transfer pairs are in E1 but net to zero in net worth, which E2 cancels (E2 covers paired rows only. An unpaired `income` or `expense` row moves net worth by its amount, which E1 already has). Unpaired `internal_transfer`, `debt_principal` and `savings_contribution` rows move net worth with no income effect, which E6 captures. When the two legs of a paired transfer fall in different periods, only one leg is in the period: its amount moves net worth, E1 and E2 treat the pair as if both legs were present, and E7 supplies the difference (for example an in-period `expense` primary leg of -X contributes -X to E1, +X to E2 and -X to E7, so -X in total, matching net worth). `starting_balance` and `adjustment` rows move net worth by their amount (E3, E4, E5). Every row falls in exactly one of these cases, so the sum is exact.

If the identity does not close, a row is misclassified or a row lacks a pair. The audit (R-REL-2) reports it. Veritas never adds a balancing line.

Presentation: E2 is labeled "Off-budget assets acquired (expensed above)". E1 and E2 always show. Lines E3 to E7 are hidden when zero.

**When the identity does not close.** If closing equity differs from opening equity plus E1 to E7 (`unexplained`, closing minus that sum, is not zero), the statement still shows the true closing equity, which is net worth (ST-3 check 3), and no line is added to the column. Below the statement, outside the column and in the problem tone (the tone ST-10.4 calls overspent, for this notice and nothing else on a statement), a notice reads "The lines above are {amount} short of closing equity." when `unexplained` is positive and "...over closing equity." when it is negative, with the amount's magnitude in the budget's currency format (CLS-12.3), followed by "Check the audit." When the budget's number format hides fractions, or the currency has 0 places, the amount rounds **up** to the next whole major unit, never to nearest, as DEBT-2.2's shortfall does, so a gap shorter than one unit never reads as zero. Example, yen, made-up amounts: `unexplained` 49 (¥0.49) reads "The lines above are ¥1 short of closing equity.", not "¥0". The rounding is for display only. The notice is part of an exported PDF, in the same place. It is never given a line name, never called an adjustment and never hidden. Example, in cents: opening 100000, E1 5000 and closing 106000 give `unexplained` 1000, so the notice reads "The lines above are $10.00 short of closing equity." This is the rule above made visible: the statement reports the gap and never fills it.

## ST-5 Equity worked example (master scenario, classification.md CLS-8)

Opening balances 2026-12-31: CHK 200000, VISA 0, SAV 500000, LOAN -980000, BRK 1000000, CAR 0. Opening net worth = **720000**.

January closing balances:

| Account | Closing | Computation |
|---|---|---|
| CHK | 388800 | 200000 + 300000 - 40000 - 20000 - 50000 - 1200 |
| VISA | -7500 | -5000 - 4000 + 1500 |
| SAV | 520000 | 500000 + 20000 |
| LOAN | -948000 | -980000 + 32000 |
| BRK | 1015000 | 1000000 + 15000 |
| CAR | 50000 | 0 + 50000 |
| CD | 100000 | starting balance |

Assets = 388800 + 520000 + 1015000 + 50000 + 100000 = **2073800**. Liabilities = 7500 + 948000 = **955500**. Net worth = **1118300**.

| Equity line | Amount |
|---|---|
| Opening equity | 720000 |
| E1 Net income (CLS-8: 300000 - 65500) | 234500 |
| E2 Capitalized transfers (T8: -(-50000)) | 50000 |
| E3 Starting balances (T7) | 100000 |
| E4 Reconciliation adjustments (T10) | -1200 |
| E5 Off-budget revaluations (T9) | 15000 |
| **Closing equity** | **1118300** |

720000 + 234500 + 50000 + 100000 - 1200 + 15000 = 1118300 and matches the balance sheet.

February (chained): opening equity 1118300. E1 = 297500 (T11, T12). E2 to E5 = 0 (T13 is an internal transfer). Closing = **1415800**. Check by balances: CHK 678800, VISA 0, SAV 520000, LOAN -948000, BRK 1015000, CAR 50000, CD 100000, sum 1415800.

## ST-6 Cash Flow Statement

"Cash" means the on-budget accounts net of on-budget card debt: the money the envelopes govern. Card swipes lower it at swipe, which is how the budget sees them.

| Section | Line | Value |
|---|---|---|
| Opening | Budget accounts balance | sum of on-budget balances on the day before the period |
| Operating | Net Profit | `net_profit` |
| Financing | Debt paydown | minus `debt_paydown` |
| Saving and investing | Savings contributions | minus `savings_total` |
| | **Net cash flow** | operating + financing + saving. Same as CLS-6 |
| Review | Unreviewed transfers | minus `unreviewed_total` (negative when money left the budget) |
| | **Change in budget cash from operations** | net cash flow + unreviewed line |
| Other | Transfers in transit between budget accounts | sum of `amount` of on-budget rows of a paired on<->on transfer, dated inside the period, whose partner is dated outside the period |
| Other | Starting balances in budget accounts | sum of `amount` of kind `starting_balance` on on-budget accounts |
| Other | Reconciliation adjustments in budget accounts | sum of `amount` of kind `adjustment` on on-budget accounts |
| Closing | Budget accounts balance | sum of on-budget balances at the period end |

**Closing = opening + change in budget cash from operations + other lines**, to the cent.

Why it closes: on-budget rows are exactly the primary legs (the mirror leg of an on<->off pair is in the off-budget account) plus on<->on pairs (net zero when both legs are in the period, otherwise the in-transit line). Primary legs are classified into the lines above. On-budget rows that are not primary legs of income, expense, debt or savings rows are internal transfers: paired on<->on rows with both legs in the period net to zero, one leg outside the period is the "Transfers in transit" line, and uncategorized or unpaired ones are the review line. Off-budget `adjustment` and `starting_balance` rows are not in on-budget accounts.

January example: opening on-budget balance = CHK 200000 + VISA 0 = 200000. Net Profit 234500. Debt paydown -32000. Savings -20000. Net cash flow **182500**, review 0, change in budget cash 182500. Starting balances on on-budget accounts 0. Reconciliation adjustments -1200 (T10). Closing = 200000 + 182500 - 1200 = 381300 = CHK 388800 + VISA -7500. Starting balance T7 and revaluation T9 are off-budget, so they are not in this statement.

February example: opening 381300, net cash flow 297500, review 0, closing 678800 + 0 = 678800 (CHK 678800, VISA 0). The Visa payment does not appear anywhere: it is an on<->on pair.

## ST-7 Statement edge cases (tests)

| Case | Setup | Expected |
|---|---|---|
| S-1 Closed account with a balance | SAV closed with 20000 left | Still in Total assets and net worth, labeled closed |
| S-2 Off-budget revaluation, nothing else | BRK +15000 only | E5 = 15000, E1 = 0, closing = opening + 15000 |
| S-3 Starting balance never income | CD starting 100000 | E3 only. `income_total` unchanged |
| S-4 Capitalized transfer reversed | CAR sold: CAR -50000 -> CHK +50000, category Car purchase | Rows are kind `expense` (positive amount, expense_total -50000), E2 = -50000, net worth unchanged |
| S-5 Debt payment | 40000 split 32000/8000 | Net worth change 0 from principal; E1 reflects only -8000; LOAN balance moves 32000 toward zero |
| S-6 Zero-history period | Period with no rows | All lines 0, closing = opening |
| S-7 Unreviewed transfer | Month with Income 100000, Groceries 20000, and CHK -10000 -> BRK, no category | Net worth unchanged. `net_cash_flow` = 80000 on the Net Profit report and in ST-6. `unreviewed_total` 10000, review line -10000, change in budget cash 70000. On-budget balance rises 70000 |
| S-8 Unpaired transfer | CHK -10000 transfer to SAV, `transferred_id` null, category Savings | Net worth falls 10000. E6 = -10000. Closing equity still equals the balance sheet |
| S-9 Transfer legs on different dates, savings | CHK -20000 dated Jan 31, SAV +20000 dated Feb 1, category Savings | January: `savings_total` 20000 (the primary leg's date). Net worth falls 20000 and E7 = -20000. February: E7 = +20000, net worth rises 20000. Over Jan 1 to Feb 28, E7 = 0 |
| S-10 Card payment legs on different dates | CHK -7500 dated Jan 31, VISA +7500 dated Feb 1 | January ST-6 "Transfers in transit" -7500, on-budget balance falls 7500. February +7500. Equity E7 follows the same signs. Net Profit unaffected |
| S-11 Amounts do not net to zero | CHK -20000, SAV +19000, reciprocal link | Not a transfer: both rows unpaired, E6 = -20000 + 19000 = -1000. Net worth falls 1000 |
| S-12 Overpaid loan | LOAN balance +5000 on a liability-metadata account | Listed under Assets that day. Net worth unchanged |
| S-13 Deleted account with rows | Account tombstoned, BRK rows still live, balance 15000 | Included in assets, labeled `deleted` |

## ST-8 Sankey (R-REP-6)

### Nodes

| Column | Node | Value |
|---|---|---|
| Sources | One node per income category with positive net in the range | net `income` rows of that category |
| Sources | "Refunds and withdrawals" (only if non-zero) | sum of the magnitudes of negative-net expense, savings and debt-principal categories (ST-8 rule 3) |
| Sources | "Unreviewed transfers in" (only if non-zero) | `-unreviewed_total` if `unreviewed_total` is negative (net money into the budget) |
| Sources | "Shortfall" (only if non-zero) | `max(0, total outflows - all other sources)` |
| Middle | "Income" | sum of all source nodes |
| Outflows | One node per category group, children per category | net `expense` of positive-net categories |
| Outflows | "Savings" | `savings_total` if positive |
| Outflows | "Debt paydown" | `debt_paydown` if positive |
| Outflows | "Income reversals" (only if non-zero) | sum of the magnitudes of negative-net income categories (rule 3) |
| Outflows | "Unreviewed transfers" (only if non-zero) | `unreviewed_total` if positive |
| Outflows | "Unallocated" | the remainder, see below |

Flows are integer cents. Zero-value nodes and flows are omitted.

### Rules

0. **Uncategorized spending** (CLS-4 row 15, expense kind, no category) is its own outflow group named "Uncategorized" with a single child category "Uncategorized", so every outflow keeps the group-then-category shape. It follows rule 3 like any category (a negative net moves to "Refunds and withdrawals"). It is labeled as needing review.
1. **Range.** Month, quarter, year or any custom inclusive date range. Categories are netted across the whole range, not month by month.
2. **Only classified flows.** Rows of kind `internal_transfer`, `starting_balance` and `adjustment` never appear. Capitalized transfers (CLS-4 rows 8, 9) appear as ordinary expense categories.
3. **Negative nets.** A flow cannot be negative. Any expense category, savings or debt paydown whose net over the range is negative (refund bigger than spending) is dropped from the outflow side and its magnitude is added to the source node "Refunds and withdrawals". A negative-net income category (clawback) is dropped from sources and shown as an outflow node "Income reversals".
4. **Unallocated.** Unallocated is income that was neither spent, saved nor used to pay down debt in the range: Unallocated = Income node - (sum of every other outflow node). It is never negative. Whenever Shortfall is 0: Unallocated = `net_cash_flow - unreviewed_total` (invariant 3). If the sum of outflows exceeds the Income node, the excess is a "Shortfall" source (money drawn from earlier balances), the Income node grows by that amount, and Unallocated is 0.
5. **Hidden and archived categories** appear, labeled.
6. **Drilldown.** Clicking a node lists its primary-leg rows. "Unallocated" is derived, not a set of rows: it opens the income rows and the outflow totals it was computed from, captioned "Income not yet spent, saved or paid toward debt".

### Invariant (tests must assert all three)

1. Sum of income-category source flows minus the "Income reversals" node = `income_total` for the range, exactly. With no reversals, the income-category sources sum to `income_total`.
2. The Income (middle) node equals the sum of all source nodes, and the sum of all outflow nodes equals the Income node.
3. If "Shortfall" is 0, Unallocated = `net_cash_flow - unreviewed_total`. With no unreviewed transfers that is `net_cash_flow`. If "Shortfall" is greater than 0, Unallocated = 0 and Shortfall = `unreviewed_total - net_cash_flow`.

### Worked examples

| Case | Inputs | Expected |
|---|---|---|
| X-1 January master | Income Paycheck 300000. Expenses: Groceries 5000, Clothing 2500 (4000 - 1500), Loan interest 8000, Car purchase 50000. Debt paydown 32000. Savings 20000 | Sources: Paycheck 300000. Income node 300000. Outflows: Food 5000, Shopping 2500, Debt costs 8000, Big purchases 50000, Savings 20000, Debt paydown 32000, Unallocated **182500** (= net cash flow). Outflows total 300000 |
| X-2 February | Income 300000, Groceries 2500, card payment 10000 | Outflows: Food 2500, Unallocated 297500. The card payment is absent |
| X-3 Shortfall | Income 100000, Rent 90000, Dining 40000 | Sources: Paycheck 100000, Shortfall 30000. Income node 130000. Outflows: Housing 90000, Dining 40000. Unallocated 0. Invariant 1 holds at 100000, invariant 2 holds at 130000 |
| X-4 Refund exceeds spending | Income 100000, Groceries 20000, Clothing net -8000 (purchase 2000, refund 10000) | Sources: Paycheck 100000, Refunds and withdrawals 8000. Income node 108000. Outflows: Groceries 20000, Unallocated **88000**. Net cash flow = 100000 - (20000 - 8000) = 88000 |
| X-5 Unreviewed transfer | Income 100000, Groceries 20000, uncategorized transfer to BRK 10000 | Outflows: Groceries 20000, Unreviewed transfers 10000, Unallocated 70000. Invariant 3: `net_cash_flow` 80000 - `unreviewed_total` 10000 = 70000 |
| X-8 Income reversal | Paycheck +100000, income category "Interest" net -500 | `income_total` 99500. Sources: Paycheck 100000. Outflows: Income reversals 500, Unallocated 99500. Invariant 1: 100000 - 500 = 99500 |
| X-9 Unreviewed inflow | Income 100000, Groceries 20000, uncategorized transfer BRK -> CHK +10000 | `unreviewed_total` -10000. Sources: Paycheck 100000, Unreviewed transfers in 10000. Income node 110000. Outflows: Groceries 20000, Unallocated 90000 = 80000 + 10000 |
| X-10 Paycheck with splits | CLS-10 example C-16 | Sources: Paycheck 400000. Outflows: Taxes and deductions 115600 (by category group), Savings 50000, Unallocated 234400 = `net_cash_flow` |
| X-6 Empty range | No income, no spending | No nodes, no flows, no error |
| X-7 Split row | Split parent -10000 with children Groceries -7000, Dining -3000 | Groceries 7000, Dining 3000 |

## ST-9 Sidebar account groups

The sidebar is navigation, not a statement. It never feeds a total, and ST-2 still decides the balance sheet side by the balance sign on date D. The two can disagree about an account and both are right: ST-2 answers "what is this account worth on that date", ST-9 answers "where do I find this account".

The sidebar's Cash, Credit, Investments & Other assets and Loans are Veritas's placement by type (ST-9.1 and ST-9.2). They are not the user's account groups, and the balance sheet's group headings are not these. The one overlap is the fallback for a budget with no account groups (ST-3, "Budget with no account groups"). There the balance sheet uses the same four names, but chooses the heading by balance sign for the side and the on-budget flag for the heading, not by ST-9.1, so the two can place an account differently and both are right.

- **ST-9.1 Liability for placement.** In order, first match wins:
  1. `veritas_account_meta.kind = Liability`: liability. `kind = Asset`: asset. An explicit kind is never overridden.
  2. Kind unset and any of `loan_rate_bps`, `loan_payment`, `lender` is set: liability.
  3. Kind unset and the balance as of today is below zero: liability.
  4. Otherwise: asset.
- **ST-9.2 Group.** On-budget asset: Cash. On-budget liability: Credit. Off-budget asset: Investments & Other assets (D61), which holds investments, retirement accounts, property and every other off-budget asset. Off-budget liability: Loans. The on-budget flag is Actual's `offbudget` flag (CLS-1). An on-budget savings account is Cash.
- **ST-9.3 Stability.** Placement uses the balance only in rule 3 of ST-9.1. An account with kind set, or with loan fields, never changes group when its balance crosses zero.
- **ST-9.4 Closed and deleted.** A closed account stays in its group, flagged closed. A tombstoned account with no live rows is omitted. A tombstoned account with live rows follows ST-2 (labeled `deleted`, history kept).
- **ST-9.5 Overdrawn checking.** A checking account with kind unset and a negative balance is listed under Credit by ST-9.1 rule 3. The UI offers "Set account type" so the user can pin it as Asset, which returns it to Cash and keeps it there.
- **ST-9.6 Balance shown.** Cents, Actual's sign (liabilities negative), as of today, from `account_balances`. Group subtotals are plain integer sums and need no rounding.
- **ST-9.7 Register change figure.** The register shows "{change} since {first date}". `change` is the change in the account's balance over the shown range, in tenths of a percent: `round_half_away((last - first) * 1000 / |first|)` (the `round_half_away` rule in forecasting.md, "Rounding rules used in this file": round half up on the magnitude, then restore the sign), computed in integers with a wide intermediate so the product cannot overflow, and shown with one decimal place and a sign: `+50.0%`, `-0.3%`, `0.0%` for 0. Nothing is shown when `first` is 0. It divides by the absolute opening balance, as Actual does, and is display only. It is a change in the balance, not a measure of wealth growth. Examples, in cents: a debt going from -100000 to -50000 gives (-50000 - -100000) * 1000 / 100000 = 500 tenths, "+50.0%", although the debt is half as large. A deposit account from 100000 to 150000 also reads +50.0%. A balance from 4000 to 4010 gives 10 * 1000 / 4000 = 2.5 tenths, which rounds half away from zero to 3, "+0.3%". From 4000 to 3990 gives -2.5, which rounds to -3, "-0.3%". **Code follow-up (not part of this spec change):** today `BalanceHistory.change` is an `f64` ratio `(last - first) / |first|` that the Mac screen formats to one decimal place. It agrees with this rule except at exact ties, where the display rounding can differ by 0.1, and the figure should become the integer tenths above.

Examples (made-up):

| Case | Inputs | Group |
|---|---|---|
| G-1 Checking | on-budget, kind unset, +120000 | Cash |
| G-2 Card | on-budget, kind Liability, -45000 | Credit |
| G-3 Card overpaid | on-budget, kind Liability, +2000 | Credit (stable) |
| G-4 Overdrawn checking | on-budget, kind unset, -1500 | Credit, "Set account type" offered |
| G-5 Overdrawn, pinned | on-budget, kind Asset, -1500 | Cash |
| G-6 Brokerage | off-budget, kind unset, +900000 | Investments & Other assets |
| G-7 Mortgage | off-budget, kind Liability, -25000000, lender set | Loans |
| G-8 Car loan, on-budget | on-budget, kind unset, loan_rate_bps 600, +0 | Credit (loan fields) |
| G-9 Closed card | closed, kind Liability, 0 | Credit, flagged closed |
| G-10 Zero-balance new account | on-budget, kind unset, 0, no loan fields | Cash |

## ST-10 Report copy and labels (WS-MAC-REPORTS)

Approved by Ryan on 2026-11-13. Where a mockup and this file differ on wording, the mockup wins on copy and this file wins on numbers. Amounts follow CLS-12: every currency has one scale, so a stored integer is divided by 100 and shown at the currency's places, rounded at display only. A 0-place budget's report screens stay off until the oracle reproduces CLS-12.21 (CLS-12.22).

- **ST-10.1 Line names, by screen.** ST-10.1 supersedes the wording of ST-1's table, including "Expenses (interest, fees, escrow included)" and "Savings contributions". Each screen has its own names:
  - **Net Profit screen (ST-1):** Income, Expenses, Net Profit, Debt paydown, Savings, Net cash flow, then Unreviewed transfers (ST-10.2). No note on any line except Unreviewed transfers. The line for `savings_total` is "Savings" here.
  - **Cash flow statement (ST-6, ST-10.7):** its own lines. The `savings_total` line there stays "Savings contributions", and is negative, shown in parentheses as every negative on a statement is (ST-3).
  - **Net worth (ST-10.6), Sankey (ST-10.5), Spending by category and Income vs expense (ST-10.8):** the names in those items.
- **ST-10.2 Unreviewed transfers.** A row below Net cash flow, shown only if any column is non-zero, and then in every column with `0.00` where a column is zero. It shows `unreviewed_total` (CLS-6) with a true minus sign when negative, in a neutral tone: positive means money left the budget, negative means money came in. Its note reads "No category. Positive means money left, negative means money came in. Not in Net cash flow." Example (X-9): Income 100000, Groceries 20000 and an uncategorized transfer from a brokerage into checking of +10000 give `unreviewed_total` -10000, which the row shows as `-100.00` in a 2-place budget, with the note above.
- **ST-10.3 Category labels.** The same everywhere (Net Profit, Spending by category, the Sankey, drilldowns, exports):
  - Hidden: "Old Gym (hidden)". Archived: "Old Gym (archived)". A closed goal's category: "Old Gym (closed goal)".
  - Several at once: one bracket, in the order hidden, archived, closed goal: "Old Gym (hidden, archived)". Every true flag is listed.
  - A closed goal's category is hidden by the close (DEBT-8.3, GOAL-1), so it reads "Old Gym (hidden, closed goal)". If the user has since unhidden it while the goal is still closed, it reads "Old Gym (closed goal)". A reopened goal is no longer a closed goal and, unhidden by the reopen, carries no bracket.
  - A deleted category is a prefix and keeps the name: "(deleted) Old Gym" (CLS-1). It can carry the brackets after the name too.
  - Rows with no category: "Uncategorized (needs review)".
- **ST-10.4 Negatives.** A negative Expenses total (refunds exceed spending, ST-1.2) shows a true minus sign in a neutral tone. The overspent tone is used only for a negative Net Profit, a negative Net cash flow and the ST-4 notice. The minus sign applies on the Net Profit screen, the dashboard cards and the tax summary. The four statements and their PDFs use parentheses instead (ST-3).
- **ST-10.5 Sankey labels.** Nodes are named exactly: Refunds and withdrawals; Unreviewed transfers in; Shortfall; Income; Savings; Debt paydown; Income reversals; Unreviewed transfers; Unallocated. A category group or category with no id reads "Uncategorized (needs review)". Unallocated has the caption "Income not yet spent, saved or paid toward debt" and a button "Show income and outflow totals" (ST-8 rule 6). Shortfall has no button: its popover reads "Money drawn from earlier balances" and shows the amount.
- **ST-10.6 Net worth.** The lines are Assets, Liabilities and Net worth. Liabilities is shown as a positive number (ST-2: assets minus liabilities is net worth).
- **ST-10.7 Cash flow, compact layout.** These lines always show, in this order: Budget accounts balance (opening), Net Profit, Debt paydown, Savings contributions, Net cash flow, Budget accounts balance (closing). On the statement the Opening and Closing section headings (ST-6) stand in for the "(opening)" and "(closing)" suffixes, so both lines read "Budget accounts balance". These lines show only when non-zero in the range: Unreviewed transfers, Transfers in transit between budget accounts, Starting balances in budget accounts, Reconciliation adjustments in budget accounts. "Change in budget cash from operations" shows only when Unreviewed transfers shows. Signs are ST-6's: debt paydown and savings are negative, shown in parentheses on the statement (ST-3). The closing line still equals opening plus change in budget cash from operations plus the other lines, to the cent, whichever lines are hidden, because a hidden line is zero.
- **ST-10.8 Spending by category and Income vs expense.** Spending by category keeps negative categories in a neutral tone, sorts largest first, and its Total equals `expense_total`. Income vs expense shows Income, Expenses and Net Profit for each month.
- **ST-10.9 Drilldown link.** "Show N transactions", or "Show 1 transaction" for one, with thousands separators for N from 1,000 up. Nothing is shown for 0.
- **ST-10.10 Cards that use raw cash movement (D73).** These dashboard cards (Calendar, Age of money, Crossover, Cash flow, Spending, Net worth, Sankey, Balance forecast, Formula and Monte Carlo) must match Actual's own numbers, in every currency, with no exception (D83 retired D74's rescaling: Actual 26.12 stores every currency at 2 decimals, so its cards already read true amounts). Where Actual 26.12 changed a card's numbers, PAR-1 to PAR-12 in `parity-26-12.md` say how, and they win over any older sentence here. Actual computes them from raw money movement, from every non-income category, from filtered rows, from entered and scheduled transactions, from a user's own formula, or from a simulation, not from the classification (CLS-4, CLS-6). The words Income, Expenses, Spending and Net Profit are reserved for numbers from the classification. A card that uses raw movement never uses them to name its own number or to describe what the number is, so it makes no claim the numbers do not support. A popover may name one of them only to say the card's number is not that figure ("Not Net Profit's Expenses"). The exceptions are the title of the Spending card, which keeps Actual's words, "Monthly spending" (see Titles below), and the plan words of the Monte Carlo card, its report page and its settings (see the Monte Carlo card below). Each card carries one short caption, shown in its info popover only and never under the title. A caption says what the number includes and excludes, and never how it is computed or stored.
  - **Titles.** A dashboard card keeps Actual's own words as its title, set in Veritas's sentence case (Architect ruling, 2026-11-16), unless this item renames it. So Actual's "Net Worth", "Cash Flow", "Age of Money", "Monte Carlo Analysis", "Crossover Point" and "Monthly Spending" read "Net worth", "Cash flow", "Age of money", "Monte Carlo analysis", "Crossover point" and "Monthly spending". Quotes of Actual's own strings below, such as "Sankey" and "Balance Forecast", are what Actual shows, and are not Veritas's titles. A title the user has set on the card is always kept (every card reads `meta?.name || <default title>`). The renames are:
    - **Sankey card:** Actual's "Sankey" (`SankeyCard.tsx:224`) becomes "Money flow by category".
    - **Balance forecast card:** Actual's "Balance Forecast" (`BalanceForecastCard.tsx:170`) becomes "Balance with scheduled transactions".
    - **Every other card keeps Actual's title.** Two are named here because they could be mistaken for renames. The Spending card keeps "Monthly spending" (Actual's "Monthly Spending", `SpendingCard.tsx:106`; Ryan, 2026-11-15), and the Crossover card keeps "Crossover point" (Actual's "Crossover Point", `CrossoverCard.tsx:205`).
    - **A title is not a number's label.** The Spending card's number stays "Everything except income categories" under the title "Monthly spending". The title is Actual's name for the card, and the label says what the number includes, so the card never implies the number is Net Profit's Expenses. Its info popover is unchanged.
    - Example: a new Spending card reads "Monthly spending" at the top. Its month-to-date line in the Spending card example below reads "Everything except income categories 19000". A card the user has renamed "Household burn" keeps that name.
  - **Calendar.** Labels: "Money in", "Money out" and, for the net of the two, "Net money movement". Info popover: "All money in and out of every account. Both sides of transfers and card payments count. Includes refunds. Not Net Profit." The card sums every transaction row by its sign, in every account, on-budget and off-budget, unless the card's own filters narrow it (calendar-spreadsheet.ts:68-113). A transfer or card payment therefore counts twice, once as money out of one account and once as money in to the other. Money in includes refunds and the receiving side of every transfer and card payment, and Money out includes the sending side, so neither is income or spending.
  - **Age of money.** The card keeps Actual's name, set as "Age of money" (Actual's "Age of Money", `AgeOfMoneyCard.tsx:111`), and if it shows the two flows it uses "Money in" and "Money out". Info popover: "How old your money is when you spend it. Every deposit counts as new money, and every payment or move out of your budget accounts counts as spending." It does not call deposits income, or moves to savings or a loan spending.
  - **Crossover.** The default series is labeled "All non-income categories", not "Expenses". Info popover: "Every category outside the income group, including categories Veritas treats as savings or debt paydown. Not Net Profit's Expenses." When the user selects categories, the series is labeled "Selected categories", with no popover needed beyond the selection.
    - **Crossover is a projection, and says so.** The card's own title stays "Crossover point". Its headline "Years to Retire" is relabeled "Years to crossover" (N/A stays N/A), because the card cannot know whether or when anyone retires. Info popover, adding to the one above: "A projection from your past balances and expenses, not a promise. It uses a withdrawal rate of {rate}% a year, expenses projected from your history, target income of {percent}% of those expenses, and a return of {return}% a year (the estimate you set, or the accounts' own past return if you haven't set one) plus the monthly contribution you expect. Real results will differ." The values in braces are the card's own settings, shown, with Actual's defaults of 4% for the withdrawal rate. Example, in cents: monthly expenses of 400000, a 4% rate and target income of 100% put the crossover at a balance of 400000 / (0.04 / 12) = 120000000, and the headline shows how many years until the projected balance reaches it.
  - **Cash flow card.** It sums non-transfer rows in on-budget accounts only, split by sign, up to today (`cash-flow-spreadsheet.tsx`, `simpleCashFlow`). Labels: "Money in", "Money out" and, for the difference, "Money in less money out". It is never called Net Profit or Net cash flow. Info popover: "Deposits and payments in your budget accounts, up to today. Leaves out transfers between accounts, including card payments and moves to savings or loans. Includes refunds, starting balances and reconciliation adjustments."
  - **Spending card.** Its month-to-date number is the sum, by sign, of every row in an on-budget account whose category is not an income category (`spending-spreadsheet.ts:180` and `:191`: `!categoryIncome && !accountOffBudget`). That includes rows with no category, because an uncategorized row has no income category. It includes transfers: both legs of an on-budget transfer or card payment, and an uncategorized transfer out to an off-budget account. Refunds reduce it. The card's own filters, if any, narrow it. The category list in `getSpendingBudgetFilters` only builds the budgeted line from `zero_budgets`, not this number. Label: "Everything except income categories", never "Spending", "Expenses", "Income", "Net Profit", "Non-income categories" or "Money out". Info popover: "Every row in your budget accounts that is not in an income category, including rows with no category and transfers out of your budget. Refunds reduce it. Compared through the same day of the month, up to the 28th. Not Net Profit's Expenses." When the user selects categories or other filters, the label is "Selected rows".
  - **Spending card comparison line.** The card shows one line comparing this month with its comparison, as a magnitude with no sign, then a word, then what it is compared with. The difference is the card's own figure for this month minus the comparison's, so it is unchanged from Actual. The word is chosen from the difference: positive reads "more", negative reads "less", zero reads "Same as ...", and zero is in the neutral tone.

    | Mode | Positive | Negative | Zero |
    |---|---|---|---|
    | Single month | "{amount} more than {month}" | "{amount} less than {month}" | "Same as {month}" |
    | Budget | "{amount} more than budgeted so far" | "{amount} less than budgeted so far" | "Same as budgeted so far" |
    | Average | "{amount} more than the {n}-month average" | "{amount} less than the {n}-month average" | "Same as the {n}-month average" |

    The line never contains "spent", "spending", "income", "expenses" or "over budget" or "under budget" in any case. Those are reserved here (see above), and "over budget" is the envelope term for an overspent category. The average's month count n is the inclusive count of months from the average's first month to its last, so August to October is 3. The comparison runs through the same day of the month, up to the 28th, and the line does not say so. The info popover does: "Every row in your budget accounts that is not in an income category, including rows with no category and transfers out of your budget. Refunds reduce it. Compared through the same day of the month, up to the 28th. Not Net Profit's Expenses." This is the Spending card's one popover string: the sentence "Compared through the same day of the month, up to the 28th." is added to the caption in the Spending card bullet, between "Refunds reduce it." and "Not Net Profit's Expenses.", and there is no second popover. The popover states what is included and never a formula. Example, in cents (made up): this month through the 22nd is 150000 and October through the 22nd is 438784. The difference is 150000 - 438784 = -288784, shown "-2,887.84" in the positive tone and the line reads "2,887.84 less than October". If both are 0, the line reads "Same as October" in the neutral tone.
  - **Summary card titles.** When Veritas supplies a summary card's default title, rather than the user, it uses "Money in" and "Money out" and not Income or Expenses, because the card is a raw sum. A title the user set is always kept, whatever words it uses. A summary card's figure is in the neutral tone at zero.
  - **Spending card example, in cents.** One month has Groceries -5000, an uncategorized purchase -4000, an on-budget transfer pair of -40000 and +40000, and an uncategorized transfer to off-budget savings of -10000. The card shows 19000 (5000 + 4000 + 0 + 10000). The Net Profit report shows Expenses 9000 (Groceries and the uncategorized purchase), the transfer pair nowhere, and the -10000 as Unreviewed transfers of 10000.
  - **Example, in cents.** One day in a 2-place budget has a paycheck of +300000 into checking; a card payment from checking to the card, which is -40000 in checking and +40000 on the card; a transfer to an off-budget savings account, which is -20000 in checking and +20000 in savings; and a refund of +1500 in Groceries. Calendar shows Money in 300000 + 40000 + 20000 + 1500 = 361500, Money out 40000 + 20000 = 60000, and Net money movement 301500. The Net Profit report for the same day shows Income 300000, Expenses -1500 (the refund reduces spending), and the card payment nowhere. It shows Savings 20000 only if the savings transfer has a category of kind `savings` (CLS-4 row 7). With no category it is row 10, so it appears as Unreviewed transfers of 20000 and not as Savings. The two differ by design, and the labels say why.
  - **Numbers.** These cards follow Actual's numbers exactly, and their amounts are on the one scale like every other report (CLS-12.3, CLS-12.15).
  - **Net worth card.** Its total is the sum of every account's balance as of the end of the card's last month for the Monthly and Yearly intervals and as of today for the Daily and Weekly intervals, on-budget and off-budget, closed accounts included, with a liability's negative balance lowering it. It differs from ST-2 in one way: a transfer between two accounts counts on the date of its later side. If CHK has -20000 on January 31 and SAV has +20000 on February 1, the card ending January shows no change (0), while ST-2 on January 31 shows -20000, and both agree from February 1 (`alignInternalTransferDates`, `net-worth-spreadsheet.ts:229-306`). That is the same net worth with money in transit left where it was, so "Net worth" stays an honest label when the card has no filter. Any filter narrows which rows are summed, and the total is then not the budget's net worth: with one or more filters the label is "Balance of matching rows", never "Net worth".
    - **Series labels.** The card also draws two series. Unfiltered they are "Assets" (accounts with a positive balance) and "Liabilities" (accounts with a negative balance, shown as positive), the same split ST-2 uses, so an overpaid card counts as an asset. Filtered they are "Positive balances" and "Negative balances".
    - **Info popover, no filter:** "Every account's balance, assets minus liabilities. Includes closed accounts and everything dated through the end of {month}. A transfer counts on the date of its later side." The "end of {month}" wording is for the Monthly and Yearly intervals. The Daily and Weekly intervals stop at today, and their popover reads "everything dated through today". Filtered: "Only rows that match the card's filters. Not your whole net worth."
    - **Example, in cents.** CHK +150000, SAV (off-budget) +500000, VISA -30000 and LOAN -980000 give Net worth 150000 + 500000 - 30000 - 980000 = -360000. The transfer above gives 0 change for January on the card and -20000 in ST-2. With the filter "payee is Employer", where the only matching rows are two paychecks of +300000, the card reads "Balance of matching rows" 600000.
  - **Sankey card.** It draws the rows that have a category, by category, in three layers: account, then category group, then category. Income categories (and any expense-category entry that nets to money in, such as a payee with refunds and no purchases) are drawn as sources instead: payee, then category, then account. Since Actual 26.12 rows are netted per payee, not per category, and transfers between accounts are netted over cycles (PAR-3, D84). Rows with no category are not in it. Savings and debt categories appear as ordinary categories, and a categorized transfer out to an off-budget account appears under its category whatever the toggles say. The Show transfers toggle adds only transfers where both accounts are on budget, drawn account to account, and adds nothing while Group accounts is on. Smaller categories past the "show up to N" limit fold into a node labeled "Other". Every layer can fold: accounts, income categories and category groups each fold into one "Other" for the layer, payees into one per income category, and categories into one per category group, or a single one per layer when the card sorts all categories together. A category drawn as a source because its rows net to money in, such as Gifts, can fold into its layer's "Other" like any other node. The nodes that never fold are the clawback nodes (an income category whose rows net to money out, drawn in the category group layer), Budgeted mode's negative nodes such as Overbudgeted, the structural nodes (Budgeted, Available funds, To budget, From last month, For next month, Overspent, and the single "All accounts" node that Group accounts draws), and the "Other" nodes themselves. The card's filters narrow which rows are drawn. The Budgeted mode draws budget amounts instead. It is not the Sankey report of ST-8 and ST-10.5, which uses the classification. Labels on the card:
    - **Title:** "Money flow by category". The two modes are labeled "Categorized" (not "Spent") and "Budgeted".
    - **Nodes:** account, payee, income category, category group and category nodes carry their own names with ST-10.3's flags, and each folded node is "Other". A category drawn as a source because a payee's rows in it net to money in is named by its category, for example "Gifts", and the payee has its own node to its left, as in Actual 26.12 (PAR-3). Rows with no payee in a category that nets to money in draw a node named "(No payee)", one per category. An income row with no payee draws no payee node (PAR-3 P3-6). The earlier difference from Actual's naming is gone, because Actual 26.12 names that node by its category too. The one node Actual still names by its payee is an income category's clawback node (an income category whose rows net to money out), which carries the payee's name or, with no payee, the category's, and Veritas does the same. With "Group accounts" on, the single account node is "All accounts" (not "Income"). Budgeted mode keeps the envelope words used on the Budget screen: Available funds, Budgeted, To budget, Overbudgeted, From {month}, From {category}, For {month}, Overspent. Nothing is labeled Income (except a real income category's own name), Expenses, Spending, Savings or Debt paydown.
    - **Info popover:** "Money moving through your categories. Only rows with a category are shown. Savings and debt categories appear like any other category. Transfers between budget accounts appear only when Show transfers is on. Not the Sankey report." In Budgeted mode: "Budgeted amounts by category and month, with what was left or overspent."
    - **Example, in cents.** A month has a paycheck of +300000 from payee Employer in category Wages (group Income) into checking, Groceries -20000 (group Food), a transfer of -50000 to off-budget savings categorized "Savings" (a savings-kind category in group Savings and Debt), an uncategorized purchase of -4000, and in Gifts (group Personal and Family) spending of -3000 and a refund of +5000, both in checking. The card shows Employer to Wages to Checking 300000, then Checking to Food to Groceries 20000 and Checking to Savings and Debt to Savings 50000. Neither Gifts row has a payee, so they net together to +2000 and Gifts is drawn as a source: "(No payee)" to Gifts to Checking 2000. If the purchase were at payee Store and the refund from payee Aunt, they would not net: Store's -3000 would be Checking to Personal and Family to Gifts 3000, and Aunt's +5000 would be Aunt to Gifts to Checking 5000 (PAR-3). The 4000 is not shown. The Sankey report (ST-10.5) shows sources Income 300000 and Refunds and withdrawals 2000 (Gifts nets below zero, ST-8 rule 3), an Income node of 302000, then Groceries 20000, a Savings node of 50000, Uncategorized (needs review) 4000, and Unallocated 302000 - 74000 = 228000.
  - **Balance forecast card.** It projects a running balance for the chosen accounts. It starts from the balance before the start of the card's date range (the 1st of this month by default), adds every transaction entered with a date in the range, including the past days of this month and future-dated entries, and from today on adds scheduled occurrences through the end of the range (both legs of a scheduled transfer when both accounts are chosen, one leg when only one is). The card's filters narrow the rows (`forecast-projection.ts:51-73` and `:159-210`). Its tracking-budget source instead adds the budget's income and expenses. It includes no spending or income that is neither entered nor scheduled. Its Lowest balance can fall on a past day of the range. Since Actual 26.12 it can also draw up to four named comparison lines, start today instead of the 1st, list the schedules behind the forecast, and it decides that a scheduled occurrence is already posted by searching every linked row, not only the filtered ones (PAR-6, PAR-7, D84). Labels:
    - **Title:** "Balance with scheduled transactions". It never says "Forecast", "Expected" or "You will have". The earlier title "Scheduled balance projection" is dropped, because the card also includes the transactions already entered. A title the user has set is kept.
    - **Figures:** "Ending balance" (not "Ending") and "Lowest balance" (not "Low").
    - **Footers, kept as Actual words them because they are accurate:** "{n} scheduled transactions included", "No scheduled transactions in this range", "(filtered running total)" and "Filtered running total only; no scheduled occurrences in this range". The tracking-budget footer is "Budgeted income and expenses included", replacing the footer that spells out a formula. The empty message reads "No transactions are included in this card. Adjust your filters, accounts or date range to see a projection."
    - **Info popover:** "Your balance from the start of the range, with every transaction entered in the range and scheduled transactions from today on, through {end date}. Spending and income that aren't entered or scheduled are not included, so the real balance will differ. Not Veritas's forecast." For the tracking-budget source: "Your balance plus budgeted income and expenses. Amounts that aren't budgeted are not included."
    - **What it may claim.** That the balance would end at the figure if the entered and scheduled transactions are all there is. It may not claim to predict the balance. It is not Veritas's own forecast (FC-3), which also includes baselines and a range.
    - **Example, in cents.** The range starts on the 1st and ends on the 15th, and today is the 10th. Checking held 150000 before the 1st. A grocery purchase of -20000 was entered on the 5th. Rent of -165000 is scheduled for the 12th and a paycheck of +300000 for the 15th. The balance is 150000, then 130000 after the 5th, then -35000 after the 12th (Lowest balance -35000), then 265000 (Ending balance). Unscheduled groceries of about 43000 still to come are not included, so the real ending balance in that case would be about 222000. A past day can be the low: if a purchase of -160000 had been entered on the 5th and a paycheck of +300000 entered on the 8th, the balance would run 150000, then -10000 on the 5th (Lowest balance, a past day), then 290000 on the 8th, then 125000 after the scheduled rent on the 12th, and 425000 after the scheduled paycheck on the 15th (Ending balance).
  - **Formula card.** It shows whatever the user's formula returns, and Veritas adds no label or unit to it. Card chrome only: the title is "Formula" unless the user names it. A number result shows as a plain amount in the budget's number style, with the currency symbol only if the user's settings show one (for example `1,500.50`). The number is the formula's result rounded to 11 significant digits. That is Veritas's rule, matched by black-box tests against Actual's card (docs/oracle.md). Actual sets no rounding of its own when it builds the engine (`reference/actual/packages/desktop-client/src/hooks/useFormulaExecution.ts:91-99`), so the digits come from the engine's defaults. The result is exact to the cent up to 999,999,999.99 and a larger result loses its cents. A result that rounding makes NaN or infinite shows nothing, never "NaN" or 0. The card still shows whatever the formula returns. In every currency `BUDGET_QUERY` and `QUERY` return what Actual returns, on the one scale (D83): a yen budget cell of 3333300 (¥33,333) reads `33333` from `=BUDGET_QUERY(...)`, where both functions divide by 100 as Actual does. A text result shows as written, and an empty result shows nothing. A formula that does not start with `=` shows "Formula must start with =". An error shows "Formula error: " followed by the error's type, in the error colour, in place of the result: `Formula error: DIV_BY_ZERO` for a division by zero and `Formula error: NAME` for an unknown function (`useFormulaExecution.ts:125-128`, `FormulaResult.tsx:36-37`). Nothing else is added or explained. Veritas does not rename the result as Income, Expenses, Net Profit or any other report word. Example, in a 2-place budget with no symbol shown: `=1500.5` shows `1,500.50`, `=1/0` shows `Formula error: DIV_BY_ZERO`, `=FOO(1)` shows `Formula error: NAME`, and `1+1` shows `Formula must start with =`.
  - **Monte Carlo card.** The headline is Actual's own "Success rate to age {N}". Info popover: "A projection, not a promise. It runs {runs} simulated lifetimes from a fixed starting point, so the same settings give the same answer. Each year's return comes from the model you choose: random draws, random historical years, blocks of consecutive historical years, or replays of actual history. With random draws, inflation averages 2.5% a year with 2% variation unless you change it. With the historical models each simulated year uses that year's actual inflation. Inflation can be turned off, and then spending stays flat. The success rate is the share of simulated runs in which the money lasts to age {N}." {runs} is the number actually run: one per historical start year when replaying actual history, and otherwise the run-count setting held between 1,000 and 10,000 (5,000 by default) (`monteCarloSimulation.ts:1936-1946`). Example: a setting of 5,000 under random draws shows "5,000 simulated lifetimes", and if 4,250 last to age 90 the headline reads "Success rate to age 90: 85%". A setting of 500 would run 1,000. Since Actual 26.12 the simulation also takes one-off withdrawals (PAR-4) and caps the minimum-spending floor at the planned amount (PAR-5). Its popover then adds "A simulation from the plan you set, not from your recorded transactions.", and when the card has one-off withdrawals it also adds: "One-off withdrawals are taken in the year of their age, before that year's spending, from the pot you choose first." These are Veritas's own sentences. The Monte Carlo card, its report page and its settings keep Actual's words Income, Spending, Spent, "Income (net)" and "Income covered…" because there they name the simulated plan's own inputs, never a recorded transaction or a classified figure, and no Monte Carlo number sits beside Net Profit's Income or Expenses using the same word (Ryan, 2026-12-03).
