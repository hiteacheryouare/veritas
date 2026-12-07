# YNAB import, YNAB-compatible CSV export and OFX export (D86, phases 4 and 5)

Status: **Not built.** Draft for D86 Phases 4 and 5, for the code in `veritas-providers` (provider id `ynab` for import, and export providers for the YNAB-compatible CSV and for OFX). Owner: Fred. Builds on import-export.md (IMP-n, EXP-n), csv-import.md (CSV-n), classification.md (CLS-n), statements.md (ST-n), migration.md (MIG-n), starter-categories.md (SC-n), to-budget.md (TB-n) and `docs/adr/D86-import-export-providers.md` sections 2 and 3. Amounts are integers with 2 implied decimals in every currency (CLS-12.15). Examples use USD and made-up numbers, in cents in the data lines. Nothing here divides, so nothing here rounds. A number that cannot be stored exactly is refused, never rounded.

Prefixes, checked unused in `docs/`: **YNAB-n** (import), **YEX-n** (YNAB-compatible CSV export), **OEX-n** (OFX export), **XPR-n** (what every export shares), **YL-n** (import loss lines), **XL-n** (export loss lines). EXP-1 to EXP-5 already belong to the plain CSV and JSON exports in import-export.md, so the new exports do not reuse that prefix.

Scope: a whole-budget import of YNAB's web export (a plan file and a register file), and two exports. **Not covered, by D86's own table:** YNAB 4 (YNAB-D1), YNAB's API (Veritas makes no network calls), and importing YNAB rows into an existing budget (YNAB-9.1).

What is reused and not repeated: CSV-2.1 to CSV-2.8 (bytes, delimiter, quoting, width, limits, cells never executed), CSV-4.1 to CSV-4.4 (date formats, ambiguity resolved by proof or refused), CSV-4.9 (amount text by hand, never a float, with the explicit decimal mark mode), IMP-3.1 (an imported row is an ordinary row), IMP-3.3 and IMP-3.7 (payees, `imported_payee`), IMP-5.4 (future-dated rows), IMP-12 (Make transfer), CLS-4 and CLS-4.2 (one classification, in one place), SC-2.3 (the "Starting Balances" category), MIG-4 (the goals step), EXP-1.1, EXP-3 and EXP-4 (money text, identity, README wording).

**Facts about YNAB, and how sure they are.** YNAB's own pages (support.ynab.com) say the export has no targets or category notes, comes as two files (CSV, or TSV for currencies that use a comma), and has a file name starting "YNAB Export - {plan name}". They do not list column headers, sign rules, date formats or how splits and transfers look. Those come from third-party code and samples and are **unverified** wherever this file says so. Sources are listed at the end. No real data was read and `fixtures/private/` was not touched.

---

# Part 1. YNAB import

## YNAB-1 Definitions

| Term | Meaning |
|---|---|
| Register file | The transaction file. One record per transaction, or per part of a split. |
| Plan file | The monthly file. One record per category and month, with Assigned, Activity and Available. YNAB's own earlier name for the Assigned column is Budgeted, and the file has been called Budget.csv. |
| Source category | A distinct pair (category group text, category text), trimmed, from either file. |
| RTA category | YNAB's built-in income category, the one inflows are filed under. YNAB's glossary calls it "Inflow: Ready to Assign". |
| Payment category | YNAB's per-card "Credit Card Payment" category (YNAB-5.4). It holds money set aside for the card bill. It has no Veritas or Actual equivalent. |
| Leg | One side of a transfer, in one account. |
| Part | One record of a split. |
| Starting row | The record that holds an account's opening balance (YNAB-7.2). |
| YNAB Available | The Plan file's Available column. |
| Veritas Available | The envelope balance by Actual's math (R-BUD-1, `docs/actual-format.md` section 5.4, `envelope.ts:48-72`). |

## YNAB-2 Reading the files

- **YNAB-2.1** **What the user gives.** A zip, or two or one loose files chosen together. File names are matched by suffix, case-insensitively: `Register.csv`, `Register.tsv`, `Plan.csv`, `Plan.tsv`, `Budget.csv`, `Budget.tsv`. A name never decides anything alone: each file is then checked by its header signature (CSV-1), and a file whose headers do not fit its name is refused with what it looks like ("This looks like a YNAB 4 export", "This looks like a bank file"). The register file is required, because accounts and transactions come from it. The plan file is optional: without it the budget is imported with no assigned amounts and YL1 says so, and the checks of YNAB-8 that need it are skipped. Some sources describe the export as a zip (tiller, PocketSmith, unverified) and YNAB's help says "two separate files". Both are accepted.
- **YNAB-2.2** **Zip safety.** A zip is read in memory and never extracted to disk. At most 8 entries, each at most the size limit of `text.rs` after decompression, and the total after decompression within the same limit. Entry names are matched by suffix only and are never used as paths. A zip with two register files, or two plan files, is refused. Hostile input returns a typed error and never panics (R-REL-7). **Code requirement:** `ImportInput` is one file today (`lib.rs`). A multi-file input, or a provider that opens the zip with the `zip` crate already used by `csv_export.rs`, is a contract change.
- **YNAB-2.3** **Text and delimiter.** CSV-2.1 to CSV-2.8 apply without change, with these notes. A byte order mark is read as CSV-2.1 says (a third-party script reads a YNAB TSV as UTF-8 with a BOM, unverified). The delimiter is tab or comma, chosen by the header line as CSV-2.2 says. YNAB writes TSV for currencies that use a comma as the decimal mark (YNAB help, primary), which YNAB-3.1 uses as a cross-check.
- **YNAB-2.4** **Required headers**, compared by header signature (trimmed, whitespace collapsed, lowercased):
  - Register: `account`, `date`, `payee`, `category group`, `category`, `memo`, `outflow`, `inflow`. Optional: `flag`, `cleared`, `category group/category`. The combined column is never split on its separator, because a name can contain it. Headers are from the `parse-ynab-export` sample and a gist (unverified).
  - Plan: `month`, `category group`, `category`, `activity`, `available`, and `assigned` or `budgeted` (one of them, treated as the same role). Optional: `category group/category`.
  - Any other column is listed once by header name (YL2). A file missing a required header is refused and the missing names are listed.
- **YNAB-2.5** **A YNAB 4 file is refused by name.** Its register has 13 columns including `check number` and `running balance` (beancount.io, unverified). A register header with either of those names gets "This looks like a YNAB 4 export. Veritas reads YNAB's current export." (YNAB-D1).
- **YNAB-2.6** **Nothing is imported from a refused file.** A record whose width differs from the header is refused and counted (CSV-2.4, L1).

## YNAB-3 Currency, amounts and dates

- **YNAB-3.1** **One currency, stated by the budget, never guessed.** The import creates a new budget, and onboarding step 1 has already chosen its currency and number format (D86 section 4). Amount cells carry a currency symbol or code (samples show `€144,36`, `-€197,44`, `kr 30,00`, unverified). All cells of the files must carry the same symbol text, or none. That text must equal the budget's currency symbol or code, or the plan blocks the import until the user confirms "This file's amounts use {symbol} and this budget is in {currency}. Amounts are imported as written, without conversion." (IMP-8.3's wording and rule). The symbol is then dropped. The decimal mark is the budget's number format mark, never Automatic (CSV-4.9, the explicit mode). A TSV file with a budget whose mark is `.`, or a comma-delimited file with a budget whose mark is `,`, blocks the import with "This file uses a comma as the decimal mark and the budget uses a period." (or the reverse), because the file and the budget disagree and one of them is wrong.
- **YNAB-3.2** **Register amounts.** Outflow and Inflow each hold a magnitude, and the unused side is written as zero (beancount.io, unverified) or blank. A row's amount is `inflow - outflow`. Rules of CSV-4.6 apply: both blank is a refused row, both non-zero is a refused row, a minus sign or parentheses in either column is a refused row. A zero row is imported as given (CSV-4.10).
- **YNAB-3.3** **Plan amounts** (Assigned, Activity, Available) are signed, with a minus before or after the symbol (`-€197,44`, `€-197,44`). Same parse, same refusals for fractions of a cent, same `MAX_MINOR` limit. A plan row with an unreadable amount is refused and counted (L1), and the checks of YNAB-8 name its category and month.
- **YNAB-3.4** **Stored at 2 implied decimals in every currency** (CLS-12.15). A yen cell `-1500` is `-150000`. More than 2 fraction digits are accepted only when every digit after the second is `0` (CSV-4.9). YNAB keeps amounts in thousandths internally (the API spec, primary-ish, unverified for the file), but a file amount with a non-zero third decimal is a refused row.
- **YNAB-3.5** **Register dates** follow CSV-4.1 to CSV-4.4 exactly: a date order is chosen by the user or proven by the data, never defaulted from the first row. YNAB writes the plan's own date format (day-first for comma-decimal plans in three samples, unverified), and the file does not name it, so a file whose days are all 12 or less blocks until the user picks an order. Nothing is guessed from the delimiter.
- **YNAB-3.6** **Plan months** are `Mon YYYY` or `Month YYYY` with an English month name and a 4-digit year (`Jun 2019`, the `parse-ynab-export` sample, unverified). The month is that calendar month. Any other text is a refused plan row. A file where every month is refused is refused as a whole.

## YNAB-4 Accounts

- **YNAB-4.1** **Accounts come from the register's Account column**, distinct by exact trimmed text, in order of first appearance. An empty account cell is a refused row ("it has no account").
- **YNAB-4.2** **The file does not say what an account is.** No type, no on-budget or tracking flag, no closed flag, no balance. (The headers above have none, unverified. YNAB's API carries them, and Veritas never calls it.) So **the type is the user's choice with no default**, as CSV-9.5 rules: the account step lists each account with its row count and money in and out, and the user picks one of the 15 labels of ST-11.10.1 for each. The type fixes the budget flag and the side (ST-11.1), and the flag decides how every row is classified (CLS-4), so a guess here moves To Budget by large amounts. Nothing is pre-selected.
- **YNAB-4.3** **Evidence is shown, and decides nothing.** Each line may carry supporting text from structure only (MIG-1.7), and an "Accept suggested" button that sets only the lines that have a proposal, which the user still sees:
  - **Off budget:** the account is the counterpart of a paired transfer (YNAB-7.4) in which exactly one leg has a category. YNAB requires a category for a transfer between a cash account and a tracking or loan account (support.ynab.com "Transfer Transactions", primary), and none between accounts of one kind. Proposal: an off-budget label (Brokerage and so on), user picks the label.
  - **Credit card:** the account's name equals a payment category that passes the structural test of YNAB-5.4. Proposal: Credit card.
  - **Supporting text only, no proposal:** a payee `Payment : {account}`. YNAB shows "Transfer: [Account] or Payment: [Account] ... depending on the account type" (primary), but which types get which is not stated, so it is not proof.
  A name such as "Mortgage" or "Savings" never produces a proposal (CLS-3.4).
- **YNAB-4.4** **Every created account is open.** Which accounts YNAB had closed is not in the file (YL10). A user closes them afterwards (ST-11, history is kept).
- **YNAB-4.5** **Accounts are listed in order of first appearance.** YNAB's sidebar order is not in the file.

## YNAB-5 Categories and groups

- **YNAB-5.1** **Source categories** are the distinct (group, category) pairs of the plan file and the register file, with non-empty text. Names are kept as written, including emoji (a sample has "🍲 Groceries"). Groups are created in the order of first appearance in the plan file, then the register file, and categories in order inside their group. A pair used by register rows but missing from the plan file is still created, because its rows need it (YL12).
- **YNAB-5.2** **The RTA category is income.** A register record whose category cell is exactly `Inflow: Ready to Assign`, or whose group is `Inflow` and category is `Ready to Assign`, trimmed and case-sensitive, is filed under one created income category named **Income** in the income group **Income** (the name the user may edit on the category step). The text is YNAB's own system name and is not localized in any source read (unverified). If no record matches, the category step asks which source category is income, with no default, and without an answer every row with a positive amount is an ordinary categorized or uncategorized row (CSV-7.3's hazard, the user chooses). The income group also holds **Starting Balances** (SC-2.3), always created, kind `income`, used by YNAB-7.2.
- **YNAB-5.3** **Hidden state and inactivity.** The file carries no hidden flag and may or may not list hidden categories (unverified). Every category used by a row or a plan record is created visible. The category step shows, for information, how many categories have no assigned money and no row in any month, and offers a list the user may tick to hide, with nothing ticked (YNAB-D6). Hiding never drops data (CLS-3.2).
- **YNAB-5.4** **Payment categories are not imported.** Test **T**, structure plus name:
  1. the category text equals the name of an account in the register file, exactly;
  2. at least one register record carries it;
  3. every register record carrying it is a transfer leg (YNAB-7.4 marker) whose payee names that same account.
  When T holds, the line starts as **Not imported (card payment category)**, pre-selected, and the user sees it before continuing. When only (1) holds (no records, or other records exist), the same choice is offered as a proposal, not selected, because a user may have an ordinary envelope named like an account. If every category of a group is not imported, the group is not created. A payment category the user keeps is an ordinary expense category. Its plan rows are then imported as ordinary budget cells, and YNAB-8 will show that its Available does not close (YL13), which is the user's choice made visible.
  Why: in YNAB a card purchase moves money from the spending category into the card's payment category, and a card payment is a transfer filed under that category. In Actual and Veritas a card purchase reduces its spending category directly, a payment is a transfer between two on-budget accounts with no category, and the card is a liability in the on-budget total. See YNAB-6.4 and example YNAB-E1.
- **YNAB-5.5** **Name clashes block.** Actual refuses two groups with one name ignoring case, and two categories of one name inside a group (CLS-4.1, MIG-4.1's predicate: Unicode upper-case equality, no trimming). If the file has such a pair, the category step asks the user to rename one before continuing. Nothing is merged silently.
- **YNAB-5.6** **Kinds.** A created category in the income group is `income`, every other is `expense` (CLS-3). No category gets `savings` or `debt_principal` from a name or a transfer (CLS-3.4). YL9 counts the transfers to off-budget accounts that the default counts as spending, and the CLS-4.2 and MIG-5 wizard follows.

## YNAB-6 Budget months: Assigned, rollover and overspending

- **YNAB-6.1** **The budget is an envelope budget** (`budgetType` envelope, `zero_budgets`). One budget cell per (category, month) whose Assigned is not zero, with `amount` = the Assigned integer exactly (CLS-12.2: never converted). A record with Assigned 0 writes no cell, which Actual reads as 0. **Every imported cell has `carryover` false.** No hold (`buffered`) is written: YNAB has none. Income categories get no cell.
- **YNAB-6.2** **Months.** The first budget month is the earliest month among plan records and register dates, the last is the latest in either. Months between are not written.
- **YNAB-6.3** **Veritas computes Available by Actual's math and never forces it to match YNAB** (R-BUD-1). `leftover = budgeted + spent + (carryover[prev] ? leftover[prev] : max(0, leftover[prev]))`.
- **YNAB-6.4** **How rollover and overspending map.**

  | Case | YNAB (support.ynab.com, primary) | Actual and Veritas | Effect of the import |
  |---|---|---|---|
  | Positive Available | Rolls into next month | Rolls (`leftover-pos`) | Same. No flag needed |
  | Negative Available from spending in cash | Category resets to 0 next month, the amount comes out of next month's Ready to Assign | Category resets to 0 (carryover false), the deficit is charged to next month's To Budget (`last-month-overspent`) | Same figures |
  | Negative Available from spending on a card ("credit overspending") | Category resets to 0, the debt shows as an Underfunded alert on the card's payment category, and Ready to Assign does not change until the user assigns money to that category | Same reset, and the deficit is charged to next month's To Budget at once | **Differs in timing and in whether the user acts.** Veritas is never higher than the cash that is really free |
  | Mixed | YNAB counts the cash part first and shows red | No split | The whole deficit is charged |
  | Assigned | Resets to 0 each month, Available carries | A cell per month | Same |
  | Card payment category Assigned | Reduces Ready to Assign | No such category | Dropped from the budget and listed (YNAB-6.5) |

  Where YNAB and Actual differ, the result stays Actual's, and the difference is shown in labels and counts (YL5, YL3), never by changing the math.
- **YNAB-6.5** **Assigned amounts of payment categories go to a review list and nowhere else.** The list shows, per card and month, the Assigned figure and the total. The text says what it means: "You assigned {amount} to card payment categories. Veritas has no such envelope: card purchases already reduce their own categories, and overspending on a card is taken out of next month's To Budget." Whether this leaves To Budget equal to YNAB's Ready to Assign depends on what the money was for (YNAB-E1 closes the case where it covered credit overspending exactly). The file carries no Ready to Assign figure, so Veritas cannot compare it and never claims to.
- **YNAB-6.6** **Targets and notes are not in the file.** After the import, "Set goals now" is MIG-4 as written: envelopes that pass S2 or S2b, shown unticked, with an empty required target. S1 never holds, because there is no `#goal` note, `goal_def` or `long_goal` in a YNAB import. A name never makes an item appear (MIG-1.7).
- **YNAB-6.7** **To Budget is shown per month by Actual's math** and the import report states its figure for the first and latest month, with the overspent category-months counted (YL5).

## YNAB-7 Transactions

- **YNAB-7.1** **One record is one ordinary row** (IMP-3.1): account, date, amount (YNAB-3.2), payee (YNAB-7.8), category (as mapped), notes (YNAB-7.6), cleared and reconciled (YNAB-7.9). `classify` decides the rest (CLS-7). The import writes no kind, no balancing row, no reconciliation marker beyond YNAB-7.9, and plugs nothing (IMP-4.1).
- **YNAB-7.2** **Starting rows.** Per account, the earliest record (by date, then file order) whose payee is `Starting Balance` (trimmed, case-insensitive) is the starting row: at most one per account. It gets the starting-balance flag (CLS-4 row 2), so the opening balance is never income. For an on-budget account its category is **Starting Balances** (SC-2.3), whatever the file shows, because that is how Actual files a new on-budget account's opening balance, and it keeps To Budget honest for a card that opens with debt. For an off-budget account it has no category (Actual never gives an off-budget row one). A starting record whose file category was something other than the RTA category or empty is counted (YL14). An account with no starting row has no opening balance and its balance is the sum of its rows (YL10). The word "Starting Balance" is YNAB's own system payee (no source read, unverified). Every other record with that payee is an ordinary row. Decision YNAB-D2 for the card case.
- **YNAB-7.3** **RTA rows** (the category of YNAB-5.2) that are not starting rows are filed under the created Income category with their own date and sign. A negative amount reduces income, as in Actual.
- **YNAB-7.4** **Transfers.**
  - **The marker.** A payee that, trimmed, starts with exactly `Transfer : `, `Transfer: `, `Payment : ` or `Payment: ` (case-sensitive), and whose remainder equals the name of another account in the file. YNAB shows both prefixes in its payee list (primary), and the export shows `Transfer : {account}` (three third-party sources, unverified). `Payment` in the export is unverified (no source read). Each spelling is pinned by a test that names its source. A payee that mentions `Transfer :` after other text is not a marker (a gist trims such a prefix, unverified) and is counted (YL6).
  - **Pairing.** Leg A in account X with remainder Y and leg B in account Y with remainder X, on the same civil date, with amounts that sum to 0 and are not 0. One to one, in file order. YNAB's help does not say both legs share a date, so a pair on different dates is not guessed.
  - **A paired transfer** is linked as IMP-12.2 describes: each leg's payee is the transfer payee of the other account, `transfer` is the other row's id, and the category follows the sides. Both accounts on budget, or both off budget: no category (a category in the file is cleared and counted, YL4). One on budget and one off budget: the on-budget leg keeps its category and the off-budget leg has none (IMP-12.2). The pair is then CLS-4 rows 4 to 10, and YL9 counts the on-to-off pairs whose category is `expense` (row 8) as spending until the user assigns kinds (CLS-4.2).
  - **An unpaired leg** is an ordinary row with its payee text as an ordinary payee (IMP-3.3), never a created counterpart (IMP-3.4), and is counted (YL6). It is classified alone (IMP-3.1). After the import, pairs within 4 civil days, each with exactly one partner, are offered as CSV-10.2 to CSV-10.4 offer them, by click, nothing pre-selected.
  - **A transfer inside a split** is a part, and follows YNAB-7.5.
- **YNAB-7.5** **Card payments.** A payment is a transfer, and its checking leg carries the card's payment category in YNAB (support.ynab.com, "How to Handle Imported Credit Card Payments", primary: choose the receiving card as the category). Any record whose category is a not-imported payment category (YNAB-5.4) has **no category** after the import, whatever the pairing, and is counted (YL4). A paired payment between two on-budget accounts is CLS-4 row 4 and never counts as spending. A card purchase is spending on the day of the swipe in its own category (debt.md). Paying the card once for two statements is one transfer of the sum, and the card account's balance closes (YNAB-E1).
- **YNAB-7.6** **Splits come over as separate rows, as D86 says.** A split is, in the one sample read, one record per part, with the memo starting `Split (i/n) ` (`parse-ynab-export`, unverified, one source). Each record is imported as its own ordinary row with its own category and amount, and the sum of the parts equals the original total, so balances and each category's Activity close. The memo text is kept as the notes. No parent row is built. Records whose memo matches `Split (i/n) ` are counted (YL7). YNAB-D4 is the option to rebuild them.
- **YNAB-7.7** **Memo and tags.** The memo is the notes, trimmed and otherwise unchanged. A `#word` in a memo is therefore a tag by Actual's own rule (`docs/actual-format.md` section 4.10), and YNAB's help also says transactions can be searched by "memo tag" (primary). Flags (YNAB-7.10) are appended as CSV-8.2 appends tags. No `tags` row is written.
- **YNAB-7.8** **Payees.** The payee text becomes an ordinary payee through `payee_named` (IMP-3.3) and is kept as `imported_payee` (IMP-3.7). `Starting Balance` is an ordinary payee text, as Actual's own. A transfer marker payee is replaced by the transfer payee only when the pair is made (YNAB-7.4).
- **YNAB-7.9** **Cleared and reconciled.** Cleared text, case-insensitive: `C` or `Cleared` is cleared; `R` or `Reconciled` is cleared and reconciled; `U`, `Uncleared` or empty is neither. Anything else is neither and is counted (YL15). The letters and the words are both accepted because sources disagree (a gist reads `R`, the API names the three states in full, unverified for the file). **This differs from IMP-5.1 on purpose.** IMP-5.1 says a bank file never sets reconciled, because Veritas has not reconciled anything. Here the user did, in YNAB, against their bank, and D86's table says `Reconciled` sets reconciled. Dropping it would erase real history (YNAB-D8). No `mark_cleared` default applies: an uncleared row stays uncleared.
- **YNAB-7.10** **Flags.** The six colors YNAB's API names (red, orange, yellow, green, blue, purple) become the tag `#flag-<color>`, lowercase, appended to the notes after a single space, once, after the memo (D86 decision 4). The flag column's text format is unverified. Any other non-empty flag text is left out and counted (YL8). A flag is never a category, a payee or a kind.
- **YNAB-7.11** **Future-dated and zero rows** are imported with their own date and amount (IMP-5.4, CSV-4.10), counted by L9 when future.

## YNAB-8 The import's own checks

These are identities over the file, run on stored integers, per month and category. A finding is shown, never plugged, never forced, and does not block the import (the user may continue).

- **YNAB-8.1** **Activity closes.** For each imported (not payment) category and month with a plan record: Activity equals the sum of the amounts of the imported rows in that category dated in that month. Rows in tracking accounts count as the file gives them. A difference is reported with the category, the month, YNAB's figure, the sum and the difference.
- **YNAB-8.2** **Available closes.** For each such category and month: YNAB Available equals Veritas Available (YNAB-6.3). It holds when Assigned, Activity and rollover mapped correctly and the months run without a gap. A difference is reported the same way. Negative values are compared as given: a category that is negative in month M and 0 in month M+1 is the reset of YNAB-6.4, not a finding.
- **YNAB-8.3** **Row counts reconcile.** `records in the register = rows imported + rows refused (L1)`, and `rows imported = rows in the file that were not refused`, with pairs counted as two rows. A test asserts it.
- **YNAB-8.4** **The report** lists at most 20 findings by name and the total count (YL13). A budget with no plan file skips 8.1 and 8.2.

## YNAB-9 Duplicates, re-import and later bank files

- **YNAB-9.1** **A YNAB import always creates a new budget** (D86 section 1). It is never merged into an existing budget, so there are no existing rows to dedupe against. Adding YNAB rows to an existing budget is not supported in Phase 4 (YNAB-D10). The generic bank CSV mapper (CSV-3.1) handles one account's rows only and has no YNAB preset.
- **YNAB-9.2** **Inside the file.** Two identical records on one day are two rows (CSV-11.1's `n`). A mirrored transfer leg is not a duplicate: each leg is imported once, in its own account, and pairing links them (YNAB-7.4).
- **YNAB-9.3** **YNAB rows get no `import_source` row**, so they stay candidates for IMP-6.3. The reason: a user who keeps importing bank files after the YNAB import will have an overlap, and a bank row with the same amount within 4 days of a YNAB row is then offered as "matches your entry", by click, default Leave out. If YNAB rows had an `import_source` they would never be candidates (IMP-6.3, CSV-E7), and the overlap would be counted twice (YNAB-E9). Running the same files twice makes a second budget and warns before it does (the new budget has the same account names and row counts).
- **YNAB-9.4** **Nothing is merged or deleted without the user seeing it** (D86 section 3).

## YNAB-10 Import loss list

Counts, shown before anything is written. A line with a count of 0 is not shown. L1 (rows that couldn't be read) and L9 (future-dated) are IMP-9's, unchanged.

| Id | Line (plural / singular) | Source |
|---|---|---|
| YL1 | "No plan file was chosen, so no assigned amounts were imported." | YNAB-2.1 |
| YL2 | "{n} columns weren't imported: {names}." / "1 column wasn't imported: {name}." Always also: "Targets and category notes aren't in a YNAB export. Set goals now lists envelopes that look like savings goals." | YNAB-2.4, YNAB-6.6 |
| YL3 | "{n} card payment categories weren't imported. {amount} was assigned to them in {m} months." / "1 card payment category ..." | YNAB-5.4, YNAB-6.5 |
| YL4 | "{n} rows carried a card payment category or a category on a transfer between your own accounts. It was cleared." / "1 row ... It was cleared." | YNAB-7.4, YNAB-7.5 |
| YL5 | "{n} category months were overspent. Veritas takes overspending out of next month's To Budget, whether it was spent in cash or on a card." / "1 category month was overspent. ..." | YNAB-6.4 |
| YL6 | "{n} transfer rows couldn't be paired and are imported as ordinary rows. After the import you can link obvious pairs with Make transfer." / "1 transfer row couldn't be paired and is imported as an ordinary row. ..." | YNAB-7.4 |
| YL7 | "{n} rows look like parts of split transactions. They're imported as separate rows." / "1 row looks like part of a split transaction. It's imported as a separate row." | YNAB-7.6 |
| YL8 | "{n} flags weren't recognized and were left out." / "1 flag wasn't recognized and was left out." Flags kept: "{n} flags were kept as tags." | YNAB-7.10 |
| YL9 | "{n} transfers to off-budget accounts are counted as spending until you assign category types." / "1 transfer ..." | YNAB-7.4, CLS-4.2 |
| YL10 | "Which accounts YNAB had closed isn't in the file. All {n} accounts are open." and "{n} accounts have no starting balance row. Their balance is the sum of their rows." / "1 account has no starting balance row. Its balance is the sum of its rows." | YNAB-4.4, YNAB-7.2 |
| YL11 | "{n} categories are shown as visible because YNAB's hidden state isn't in the file. {k} of them have no assigned money and no rows." | YNAB-5.3 |
| YL12 | "{n} categories weren't in the plan file and were created from your rows." / "1 category ..." | YNAB-5.1 |
| YL13 | "{n} month figures don't match YNAB's Activity or Available column." / "1 month figure doesn't match ..." with the list of YNAB-8.4 | YNAB-8 |
| YL14 | "{n} starting rows had a category other than Ready to Assign. They're filed under Starting Balances." | YNAB-7.2 |
| YL15 | "{n} rows had a cleared value that wasn't recognized. They're imported as uncleared." | YNAB-7.9 |
| YL16 | "{n} rows came over as reconciled." Information only. | YNAB-7.9 |

---

# Part 2. Exports

## XPR Rules every export shares (YNAB-compatible CSV and OFX)

- **XPR-1** **No network, no environment.** An exporter reads the `BudgetData`, the scope, the options, and **one clock input** (the export time, so a test can fix it). It reads no file, no path, no environment variable, no user name or host name, and calls no network. Providers never touch the filesystem (D86 section 1): the app writes the bytes where the user chose. Nothing is written about the tool, its version or the machine. A test fails if the crate gains an HTTP client dependency, and a test searches every output for the home directory, the machine name and the text `fixtures/private`.
- **XPR-2** **Fixtures and private data.** Tests build their budgets from `fixtures/synthetic/` and made-up rows. Nothing under `fixtures/private/` is read by a test, an example or an agent. An export contains only what the user's scope selects from their own budget.
- **XPR-3** **History is sacred.** Every live row of an exported account is written, whether its category is hidden or archived or its account is closed (EXP-2.1). Tombstoned rows are not part of the books and are left out. An account the scope leaves out is simply not written.
- **XPR-4** **Rows.** One row per live, non-child transaction, sorted by date then id (as the plain CSV export does). **A split is its parent's total as one row.** Children are not written, so each file sums to the account's balance and matches a bank line (EXP-2.4's double count cannot occur). Starting-balance rows, reconciliation adjustments (CLS-5) and derived valuation rows (VAL-11) are written as ordinary rows, because neither format can carry the flag. The README and XL4 say so. A transfer leg is one row in its own account, with the other account named in the payee as `Transfer to {account}` for a negative leg and `Transfer from {account}` for a positive one. The link is lost (XL3). The payee text is an ordinary string and YNAB or any importer treats it as one.
- **XPR-5** **Sign and amount text.** Amounts are written from the stored integer by integer arithmetic with exactly 2 decimals, `.` as the mark, no thousands mark, no symbol, in every currency (EXP-1.1, CLS-12.15). Zero is `0.00`, never `-0.00`. A yen row stored `150050` is `1500.50`. Nothing rounds.
- **XPR-6** **Identity.** For each file, the sum over its rows of the signed amount equals the account's balance for the rows in the file (EXP-3). With a start date, `balance_before` plus the rows in the file equals the balance as of the end date. The exporter reports a failure and writes no plug row. A test fails on 1 cent.
- **XPR-7** **File names** are built from the account name with path separators, control characters and leading dots removed, at most 80 characters, with ` 2`, ` 3` added when two names collide. The extension is `.csv` or `.ofx`.

## YEX YNAB-compatible CSV export

- **YEX-1** **What is written.** A zip, `veritas-ynab.zip`, holding `Accounts/{account}.csv` for each exported account, `Plan (reference).csv` (YEX-8, if the plan figures are supplied, YEX-D2) and `README.txt`. D86 chose this because YNAB's own file import reads Date, Payee, Memo, Outflow and Inflow from one account's file and cannot take categories, splits or budgets (support.ynab.com "File-Based Import", primary).
- **YEX-2** **The account files.** Header exactly `Date,Payee,Memo,Outflow,Inflow`, comma delimiter, UTF-8 without a byte order mark, RFC 4180 quoting, LF line ends, one record per row. YNAB matches columns by a dropdown and does not require header names (primary), and the five names are the ones it lists. A file with no rows still has the header.
- **YEX-3** **Date** is `YYYY-MM-DD`, civil, no time zone. YNAB's help does not state the formats it accepts (primary silent); one converter guide recommends ISO (unverified). ISO is the one order that cannot be misread.
- **YEX-4** **Outflow and Inflow** hold magnitudes. A negative row writes `Outflow` = the magnitude and an empty `Inflow`. A positive row writes `Inflow` and an empty `Outflow`. A zero row writes `Outflow` `0.00` and an empty `Inflow`. Neither column ever has a sign. YNAB reads positive and negative from one column too, and a swap option exists for reversed files (primary), so the user can fix a wrong direction in YNAB. A budget in a comma-decimal currency still gets `.`: YNAB's reading of a `.` mark for such a plan is unverified, and the README says to import into a plan whose number format uses a period (YEX-D4).
- **YEX-5** **Memo** is the transaction's notes, unchanged, including any `#tag` text. No Veritas-only field is written. Flags and cleared state cannot be carried (XL1).
- **YEX-6** **Text guard.** A payee or memo that starts with `=`, `+`, `-`, `@`, a tab or a carriage return is written with one leading apostrophe, as `csv_export.rs` does (`cell`), so a spreadsheet cannot run it. Amounts never get one. XL5 counts the cells changed (YEX-D1).
- **YEX-7** **What YNAB does with it** (primary, for the README): imported rows are matched with manual entries when "the amounts are exactly the same and the dates are within ten days"; rows dated more than three days before the last reconciled transaction are not imported; YNAB recommends against importing more than a year; a deleted import cannot come back. The README says these things in a single plain list and does not promise any of them.
- **YEX-8** **Plan (reference).** Columns `Month`, `Category Group/Category`, `Category Group`, `Category`, `Assigned`, `Activity`, `Available`, then Veritas additions `Hidden` and `Archived`. `Month` is `Mon YYYY` with English names, the layout YNAB-3.6 reads, so Part 1 can read the file back. One record per expense category and month where any of the three figures is not zero. All figures are the Budget screen's, taken from the core's budget-month read and passed in, never recomputed by the exporter (CLS-7: one place decides). A hidden or archived category is included and its column says so. Income categories and To Budget are not in it (XL9). YNAB cannot import it, and the README says so.
- **YEX-9** **README wording** follows EXP-4: it defines columns and does not interpret them. It adds the facts a user needs: the budget's currency and that amounts have 2 decimals, which row is each account's opening balance (by date and payee text, if any is flagged), and per file the row count and the net total (`sum of Inflow - sum of Outflow`), so the user can check the result in YNAB. It never says a row is spending, income or deductible.

## OEX OFX export

- **OEX-1** **Version.** OFX 2.2, the XML form (D86; OFX 2.2 specification, read from the PDF on 2026-12-07). The file is: the XML declaration `<?xml version="1.0" encoding="UTF-8" standalone="no"?>`, then `<?OFX OFXHEADER="200" VERSION="220" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>` (all five attributes are required, and `NONE` is the value for one that is not used, section 2.2), then one `OFX` element (a file holds one). No QFX and no `INTU.BID` (D86 decision 5). The spec limits characters to US-ASCII and UTF-8 (section 2.8.3). Apps that read only the older SGML form (`OFXHEADER:100`) may refuse it, which is unverified for any named app.
- **OEX-2** **Required elements.** From the 2.2 specification's own convention, where required elements are set in bold (section 1.5, the bold was read from the PDF's font data). An exporter writes every required element and only the optional ones listed in OEX-4.

  | Aggregate | Required | Optional, and what Veritas does |
  |---|---|---|
  | `SONRS` | `STATUS` (`CODE` 0, `SEVERITY` INFO), `DTSERVER`, `LANGUAGE` | `FI` not written, `USERKEY` and the rest not written |
  | `STMTTRNRS` | `TRNUID`, `STATUS` | `CLTCOOKIE` not written |
  | `STMTRS` / `CCSTMTRS` | `CURDEF`, `BANKACCTFROM` / `CCACCTFROM`, `LEDGERBAL` | `BANKTRANLIST` written when there are rows; `AVAILBAL`, `BALLIST`, `MKTGINFO` never written |
  | `BANKACCTFROM` | `BANKID` (A-9), `ACCTID` (A-22), `ACCTTYPE` | `BRANCHID`, `ACCTKEY` not written |
  | `CCACCTFROM` | `ACCTID` | `ACCTKEY` not written |
  | `BANKTRANLIST` | `DTSTART`, `DTEND` | |
  | `STMTTRN` | `TRNTYPE`, `DTPOSTED`, `TRNAMT`, `FITID` | `NAME` (A-32), `EXTDNAME` (A-100), `MEMO` (A-255) written when present; `DTUSER`, `DTAVAIL`, `CHECKNUM`, `REFNUM`, `SIC`, `PAYEE`, `CURRENCY` never written |
  | `LEDGERBAL` | `BALAMT`, `DTASOF` | |

  `TRNUID` is `0` (any string). `LANGUAGE` is `ENG`. `DTSERVER` is the clock input of XPR-1. **Code requirement:** none of this is a guess at a bank's identity: no `FI`, `ORG`, `FID`, user id or app id is written.
- **OEX-3** **Which statement.** An account that is a credit card (label `credit_card`, ST-11.10.1) is a `CCSTMTRS` with `CCACCTFROM`. Every other account is a `STMTRS` with `BANKACCTFROM`. `ACCTTYPE` is `SAVINGS` for `savings`, `CREDITLINE` for `line_of_credit`, and `CHECKING` for every other label or no label. It is only a routing label for the receiving app and decides no number. The account's side and budget flag are not exported. Loans, houses, brokerage and other off-budget accounts are exportable by this mapping, with the same row rules (XPR-4). The OFX export of an account can be refused only by OEX-9.
- **OEX-4** **Account identity without a real bank.** `BANKID` is the fixed text `VERITAS`. `ACCTID` is `VA` followed by the first 20 lowercase hexadecimal characters of the SHA-256 of the account's id, 22 characters, so it fits A-22 and is the same in every export of that account. The real account number is never held, so none is written (OEX-D1).
- **OEX-5** **Rows.** `TRNTYPE` is `CREDIT` for a positive amount, `DEBIT` for a negative one and `OTHER` for zero. The type changes no effect on the balance (section 11.4.4.1: effect is by the sign of `TRNAMT`), and IMP-2.2 gives `OTHER` no sign expectation. `FITID` is the Veritas transaction id (D86), at most 255 characters (A-255), unique within the account and the same in every export of that row, so a re-import elsewhere dedupes (IMP-6.1). `NAME` is the payee text, omitted if there is none. `MEMO` is the notes, omitted if empty. `CHECKNUM` is never written.
- **OEX-6** **Sign and amount.** `TRNAMT` is signed from the account's side: negative leaves the account, positive enters it. This is Veritas's own sign, so no flip. It is also the OFX rule (section 11.4.4: "a credit card payment is positive while a credit card purchase is negative", and amounts "should be signed on the basis of how the account is affected"). Text is XPR-5: `-45.99`, `1000.00`. The spec asks for no thousands punctuation and a decimal point or comma (section 3.2.9.1).
- **OEX-7** **Dates are written at noon GMT** as `YYYYMMDD120000[0:GMT]`: `DTPOSTED`, `DTSTART`, `DTEND` and `DTASOF`. A date with no time means 12:00 AM GMT (section 3.2.8.2), which an app that converts to its own zone moves to the previous day in the Americas, and the specification itself warns that zone errors lead to actions on a different date (section 3.2.8.4). Noon GMT is the same civil day in every zone from UTC-12 to UTC+11:59. A zone of UTC+13 or UTC+14 reads the next day, which is the one residual risk (OEX-D2). Veritas reads these back as the first 8 digits (IMP-2.4).
- **OEX-8** **Ledger balance.** `LEDGERBAL` `BALAMT` is the account's balance as of the end date `E`: the sum of every live non-parent row dated on or before `E`, including rows before the start date (EXP-3). `E` is the scope's end date, or, with none, the later of the latest row date of the account and the clock input's date, so every live row, future-dated included, is in it (IMP-5.4). `DTASOF` is `E`. A card that owes money has a negative balance, which is the OFX convention (section 3.2.9.2) and Veritas's own sign. `DTSTART` is the scope's start date or the earliest row date, `DTEND` is `E`. With no rows, `BANKTRANLIST` is omitted.
- **OEX-9** **Currency.** `CURDEF` is the budget's currency code (ISO 4217 text). A budget with no currency code is refused with "Choose the budget's currency before exporting to OFX." It is never defaulted to USD. Amounts are written in that currency's major unit with 2 decimals (XPR-5).
- **OEX-10** **Text.** `&`, `<` and `>` are escaped as the XML predefined entities. A character XML 1.0 cannot hold (a control character other than tab, line feed and carriage return) is replaced by a space and counted (XL7). `NAME` is cut to its first 32 Unicode characters. If the payee is longer, the full text, up to 100 characters, is written in `EXTDNAME`. `MEMO` is cut to 255 characters. Longer text is cut and counted (XL6). The spec counts characters, not bytes (section 1.5).
- **OEX-11** **Files.** One file per account. One account is a single `.ofx` file. More than one is a zip of `.ofx` files. YNAB's help allows several OFX files at once (primary).
- **OEX-12** **What is lost** is XL6 to XL9. Categories, splits (written as the parent's total), budgets, reconciled and cleared state, and transfer links cannot be carried.

## XL Export loss lines

Counts, shown before the file is saved, and in the README of the YNAB zip. A line with a count of 0 is not shown.

| Id | Line | Source |
|---|---|---|
| XL1 | "Categories, splits, budgets, flags and cleared state can't go into YNAB by file. Only date, payee, memo and amount do." | YEX-1 |
| XL2 | "{n} split transactions are written as one row with their total." / "1 split transaction is written as one row with its total." | XPR-4 |
| XL3 | "{n} transfer rows are written as ordinary rows, with the other account in the payee. The link between them is lost." / "1 transfer row is ..." | XPR-4 |
| XL4 | "{n} opening-balance rows and {m} reconciliation rows are written as ordinary rows." | XPR-4 |
| XL5 | "{n} text cells began with = + - or @ and got a leading apostrophe." / "1 text cell began with ... and got ..." | YEX-6 |
| XL6 | "{n} payee names or notes were longer than OFX allows. They were shortened." / "1 payee name or note was longer ..." | OEX-10 |
| XL7 | "{n} characters that XML can't hold were replaced with a space." | OEX-10 |
| XL8 | "Categories, splits and budgets can't go into an OFX file. Reconciled and cleared state and transfer links can't either." | OEX-12 |
| XL9 | "The plan file has expense categories only. Income and To Budget aren't in it, and YNAB can't import it." | YEX-8 |

---

# Worked examples (tests, amounts in cents)

## Import

- **YNAB-E1 Rollover, credit overspending and a card payment for two statements (closes).** CHK and VISA are on budget. Categories Groceries and Dining. Register (dates 2026): 01-01 CHK `Employer`, RTA, `+300000`. 01-10 VISA `Grocer`, Groceries, `-45000`. 01-15 VISA `Diner`, Dining, `-2500`. 02-01 CHK `Employer`, RTA, `+300000`. 02-03 CHK `Grocer`, Groceries, `-38000`. 02-05 CHK `Diner`, Dining, `-1000`. 02-07 CHK `Transfer : VISA`, category `VISA` (the payment category), `-47500`, and VISA `Transfer : CHK`, `+47500`. Plan: Jan Groceries Assigned 40000, Activity -45000, Available -5000. Jan Dining 10000, -2500, 7500. Feb Groceries 40000, -38000, 2000. Feb Dining 0, -1000, 6500. Category `VISA`: Jan Activity +42500, Available 42500 (YNAB's description of funded purchases, not used by any check). Feb Assigned 5000, Activity -47500, Available 0.
  - Category `VISA` equals the account VISA's name, has 1 register record, and that record is a transfer leg naming VISA: **T holds**, not imported (YNAB-5.4). The checking leg's category is cleared (YL4 counts 1). The pair is both-on-budget, CLS-4 row 4.
  - Cells: Jan Groceries 40000, Jan Dining 10000, Feb Groceries 40000, all `carryover` false. The `VISA` Assigned of 5000 goes to the review list (YL3 reads "1 card payment category wasn't imported. $50.00 was assigned to it in 1 month.").
  - Veritas Available: Jan Groceries `40000 - 45000 = -5000`, Dining 7500. Feb Groceries `40000 - 38000 + max(0, -5000) = 2000`, Dining `0 - 1000 + 7500 = 6500`. Both equal YNAB's, so YNAB-8.2 finds nothing. YNAB-8.1: Jan Groceries Activity -45000 equals the row. YL5 reads "1 category month was overspent. ..."
  - To Budget by Actual's math: Jan `300000 - (40000 + 10000) = 250000`. Feb `250000 + (-5000) + 300000 - 40000 = 505000`. YNAB's Ready to Assign, rebuilt from the file as inflows minus every Assigned including the card category's: `600000 - (50000 + 40000 + 5000) = 505000`. They are equal because the 5000 the user assigned to the card category covered the credit overspending of 5000 exactly (YNAB-6.5).
  - Balances: CHK `300000 + 300000 - 38000 - 1000 - 47500 = 513500`. VISA `-45000 - 2500 + 47500 = 0`. The payment settled two category purchases, 45000 and 2500, with one transfer. Identity: To Budget 505000 + Groceries 2000 + Dining 6500 = **513500** = the sum of the on-budget balances.
  - **If the user had not assigned the 5000** (`VISA` Feb Assigned 0): YNAB's Ready to Assign is 510000 and Veritas's is 505000, 5000 lower, which is the cash actually free after the card debt (513500 - 8500). YNAB shows the debt only as an alert on the card's category. YL5 is the line that says so.
- **YNAB-E2 Starting balances.** CHK starting row `+100000` (category RTA), VISA starting row `-20000` (no category, and the user assigned 20000 to the card's payment category in YNAB), SAV tracking starting row `+500000` (no category). The user typed CHK and VISA as on budget and SAV as off budget. All three are flagged (YNAB-7.2). CHK and VISA are filed under Starting Balances, SAV has no category. To Budget in the first month: `100000 - 20000 = 80000`, equal to YNAB's `100000 - 20000` (the 20000 Assigned to the card category). `income_total` is 0 (CLS-4 row 2). Opening equity `100000 - 20000 + 500000 = 580000` = net worth. Under the file-as-given alternative (YNAB-D2 B) the VISA row has no category, To Budget is 100000, 20000 higher, and the card category's Assigned of 20000 sits only in the review list.
- **YNAB-E3 Transfers.** (a) 03-01 CHK `Transfer : BRK`, category `Long-term`, `-50000`, and BRK `Transfer : CHK`, `+50000`, no category, same date: paired. CHK is on budget and BRK off budget, so CHK keeps `Long-term` (IMP-12.2) and BRK has none. CLS-4 row 8: `expense` of 50000, flagged for review, and YL9 reads "1 transfer to an off-budget account is counted as spending until you assign category types." Net worth does not move (CHK -50000, BRK +50000). `Long-term` Activity -50000 equals the plan's. (b) 03-04 CHK `Transfer : SAV` `-10000`, 03-05 SAV `Transfer : CHK` `+10000`, both on budget, different dates: not paired (YL6 counts 2). Each is an uncategorized row (CLS-4 row 15). If both are in March, `expense_total` is `+10000 - 10000 = 0`. If the dates are 03-31 and 04-01, March shows +10000 and April -10000 until the user links them. The pair is offered after the import (1 day apart, each with exactly one partner) and, once linked, both are row 4.
- **YNAB-E4 A split as separate rows.** CHK 01-10: `Costco`, Groceries, memo `Split (1/2) bulk`, `-7000`; `Costco`, Household, memo `Split (2/2) `, `-3000`. Two ordinary rows, notes `Split (1/2) bulk` and `Split (2/2)`. YL7 reads "2 rows look like parts of split transactions. They're imported as separate rows." Groceries Activity -7000 and Household -3000 close with the plan. CHK moves by -10000, the bank's single line.
- **YNAB-E5 Memo, flag and cleared.** Memo `Dinner #trip`, flag `Red`, cleared `Reconciled`: notes `Dinner #trip #flag-red`, cleared true, reconciled true (YL16 counts 1). Flag `Pink`: no tag, YL8 counts 1. Cleared `X`: uncleared, YL15 counts 1. Empty memo with flag `Blue`: notes `#flag-blue`.
- **YNAB-E6 Amounts, dates, delimiter.** Budget mark `,`, TSV file, symbol `€` everywhere: `€144,36` is `14436`, `-€197,44` is `-19744`, `1.234,56` is `123456`. Outflow `0,00` and Inflow `12,50` is `+1250`. Both columns `3,00` is a refused row. A comma-delimited file for a budget whose mark is `,` blocks (YNAB-3.1). Symbols `€` and `kr` in one file block with the confirmation of YNAB-3.1. A yen budget: `¥1500` is `150000`. Dates `02.07.2019`, `11.03.2020`, `25.12.2020`: `25` rules out month-first, so day-first is the only fit and is pre-selected (CSV-4.2). With only the first two dates, both orders fit, and the import is blocked until the user chooses.
- **YNAB-E7 A refund across a month end.** Dining Jan Assigned 10000, a purchase 01-28 `-10000`, Available 0. Feb Assigned 0, a refund 02-03 `+10000` in Dining: Feb Activity `+10000`, Available `0 + 0 + 10000 = 10000`, both YNAB's and Veritas's. Feb `expense_total` is -10000 (CLS-6, a refund is negative expense, never income).
- **YNAB-E8 A zero-history category.** "Old Gym" appears in every plan month with 0, 0, 0 and in no register row. It is created, visible, in its group. YL11 counts it among the inactive categories and it is in the untick-by-default hide list. History is not dropped.
- **YNAB-E9 A later bank file.** The YNAB row VISA `-45000` on 01-10 has no `import_source`. A bank OFX row `-45000` on 01-11 with its own `FITID` is a candidate (1 day, same amount): "matches your entry", default Leave out. Balance stays `-45000`. Had the YNAB row an `import_source`, the OFX row would be added and VISA would read `-90000`.
- **YNAB-E10 Account evidence.** BRK is the counterpart of the pair in E3 (a) where exactly one leg has a category: proposal Off budget. VISA's name equals a payment category that passes T: proposal Credit card. SAV, whose pair in E3 (b) has no category on either leg, has no proposal and is chosen by the user. "Accept suggested" sets BRK and VISA only.
- **YNAB-E11 Name checks.** A group "Bills" and a group "bills": the step blocks until one is renamed (YNAB-5.5). A category named "Visa" in group "Bills" with a register row that is an ordinary purchase: only (1) of T holds, so it is a proposal, not selected.

## Exports

- **YEX-E1 The CSV for CHK.** Rows: 01-01 start `+100000` payee `Starting Balance`; 01-05 `-4599` payee `Grocer & Sons`, notes `bulk #food`; 01-15 `+300000` `Employer`; 01-20 split parent `-10000` `Costco` (children `-7000` Groceries and `-3000` Dining); 01-25 `-20000` transfer to SAV. File `Accounts/CHK.csv`:
  ```
  Date,Payee,Memo,Outflow,Inflow
  2026-01-01,Starting Balance,,,1000.00
  2026-01-05,Grocer & Sons,bulk #food,45.99,
  2026-01-15,Employer,,,3000.00
  2026-01-20,Costco,,100.00,
  2026-01-25,Transfer to SAV,,200.00,
  ```
  Inflow total `100000 + 300000 = 400000`, outflow total `4599 + 10000 + 20000 = 34599`, net **365401**, which equals the account's balance `100000 - 4599 + 300000 - 10000 - 20000`. The children are not written (writing them as well would add 10000 of outflow and net 355401, 10000 less than the account holds, a double count of the split). A payee `=SUM(A1)` is written `'=SUM(A1)` and XL5 counts 1. XL2 counts 1 split, XL3 1 transfer row, XL4 1 opening row.
- **YEX-E2 Zero and yen.** A zero row: `Outflow` `0.00`, empty `Inflow`. A yen row stored `-150050`: `Outflow` `1500.50`.
- **OEX-E1 OFX for CHK, to 2026-01-31.** Clock 2026-02-01. The file (account id text made up):
  ```
  <?xml version="1.0" encoding="UTF-8" standalone="no"?>
  <?OFX OFXHEADER="200" VERSION="220" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
  <OFX><SIGNONMSGSRSV1><SONRS><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><DTSERVER>20260201120000[0:GMT]</DTSERVER><LANGUAGE>ENG</LANGUAGE></SONRS></SIGNONMSGSRSV1>
  <BANKMSGSRSV1><STMTTRNRS><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS>
  <STMTRS><CURDEF>USD</CURDEF>
  <BANKACCTFROM><BANKID>VERITAS</BANKID><ACCTID>VA0123456789abcdef0123</ACCTID><ACCTTYPE>CHECKING</ACCTTYPE></BANKACCTFROM>
  <BANKTRANLIST><DTSTART>20260101120000[0:GMT]</DTSTART><DTEND>20260131120000[0:GMT]</DTEND>
  <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260101120000[0:GMT]</DTPOSTED><TRNAMT>1000.00</TRNAMT><FITID>t1</FITID><NAME>Starting Balance</NAME></STMTTRN>
  <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260105120000[0:GMT]</DTPOSTED><TRNAMT>-45.99</TRNAMT><FITID>t2</FITID><NAME>Grocer &amp; Sons</NAME><MEMO>bulk #food</MEMO></STMTTRN>
  <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260115120000[0:GMT]</DTPOSTED><TRNAMT>3000.00</TRNAMT><FITID>t3</FITID><NAME>Employer</NAME></STMTTRN>
  <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260120120000[0:GMT]</DTPOSTED><TRNAMT>-100.00</TRNAMT><FITID>t4</FITID><NAME>Costco</NAME></STMTTRN>
  <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260125120000[0:GMT]</DTPOSTED><TRNAMT>-200.00</TRNAMT><FITID>t5</FITID><NAME>Transfer to SAV</NAME></STMTTRN>
  </BANKTRANLIST>
  <LEDGERBAL><BALAMT>3654.01</BALAMT><DTASOF>20260131120000[0:GMT]</DTASOF></LEDGERBAL>
  </STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
  ```
  The rows sum to `100000 - 4599 + 300000 - 10000 - 20000 = 365401`, equal to `LEDGERBAL` `3654.01`. The children of the split are not written. Exporting again gives the same `FITID`s.
- **OEX-E2 A date range.** The same account with start 2026-01-15: rows listed are `+300000`, `-10000`, `-20000`, summing to `270000`. `balance_before` is `100000 - 4599 = 95401`. `LEDGERBAL` is still `3654.01` (365401): `95401 + 270000 = 365401`. `DTSTART` is `20260115120000[0:GMT]`.
- **OEX-E3 A card.** VISA rows: 01-10 `-45000`, 01-15 `-2500`, 01-20 `+30000`. A `CCSTMTRS` with `CCACCTFROM`/`ACCTID`, types `DEBIT`, `DEBIT`, `CREDIT`, amounts `-450.00`, `-25.00`, `300.00`. `LEDGERBAL` `-175.00` (`-45000 - 2500 + 30000 = -17500`): the card owes 175.00, negative as OFX and Veritas have it.
- **OEX-E4 Text limits.** A 40-character payee: `NAME` is its first 32 characters, `EXTDNAME` the full 40, the full text is kept in `EXTDNAME`, so nothing is lost and XL6 does not count it. A 120-character payee: `NAME` 32, `EXTDNAME` the first 100, XL6 counts 1. Notes of 300 characters: `MEMO` 255, XL6 counts 1. A payee with a form feed character: replaced by a space, XL7 counts 1.
- **OEX-E5 Zero and no currency.** A zero row: `OTHER`, `0.00`. A budget with no currency code: refused with the OEX-9 message. A date-only `2026-01-15` is written `20260115120000[0:GMT]` and read back as 2026-01-15 by IMP-2.4.

---

# Test notes

- Fixtures: `fixtures/synthetic/providers/ynab/`, hand-written from the formats above with made-up numbers: a TSV and a CSV pair, with and without a BOM, a plan-less register, a zip, a YNAB 4 register (refused), a file with each date order, every header variant (`Assigned` and `Budgeted`), `Transfer :`, `Transfer:`, `Payment :`, `Payment:`, a split in the `Split (i/n)` form, every cleared spelling, every flag color and an unknown one, emoji names, a hostile zip (too many entries, an oversized entry, a name with `../`) and a hostile CSV. `cargo fuzz` covers the reader (D86). Hostile input returns a typed error and never panics (R-REL-7). Nothing under `fixtures/private/` is read.
- Each unverified header, marker, memo form, month label, cleared spelling and flag text has a test that names its source and the date (D86, test strategy).
- A test asserts the YNAB-8.3 row-count identity, YNAB-E1's closures (Available, To Budget 505000, balances 513500) and the identity of OEX and YEX (XPR-6) on every example. A test checks that no category called `VISA` exists after YNAB-E1, that `carryover` is false on every cell, and that no row has `import_source` (YNAB-9.3).
- Round trips: YEX-E1's account file read by the Phase 3 bank CSV mapper (Outflow as debit, Inflow as credit, ISO dates) gives back the same signed amounts and dates, and the Plan (reference) file read by Part 1 gives back the same Assigned figures. The OFX file read by the OFX importer gives the same rows, `FITID`s and ledger balance, and a second export has identical bytes except `DTSERVER`.
- A test for each XPR-1 claim: no network dependency, outputs free of the home directory and machine name, `fixtures/private` never opened.
- A test that Part 1 never writes a `savings` or `debt_principal` kind, a `tags` row or a balancing row, and that renaming a category in the file changes nothing in classification (CLS-3.4, MIG-1.7).
- **Code requirements, collected:** a multi-file `ImportInput` or a zip-reading provider (YNAB-2.2); `ProviderId` `ynab` and the export ids; `PlanContent::Budget` to carry staged accounts, groups, categories, cells, the review lists, the checks and the loss lines, since today it carries only `BudgetData` and an origin (`plan.rs`); the CSV-4.9 explicit decimal mark entry point (`parse_csv_amount`) plus a wider symbol rule for YNAB-3.1; a clock input and the plan figures supplied to the exporters (YEX-D2), since `ExportProvider::export` takes `&BudgetData` only; and a contract bump (`contract` label) for the FFI request that carries the account, category and transfer choices.

---

# Decisions for Ryan

| Id | Question | Options | Recommendation |
|---|---|---|---|
| YNAB-D1 | YNAB 4 files | A. Not in Phase 4, refused by name (D86's table lists only the current export). B. Add a reader later, with its own 13-column layout | A. D86 does not list it and its layout is documented only by third parties. Add it when a real file is in hand |
| YNAB-D2 | An on-budget account's starting row with no RTA category (a card that opens with debt) | A. File it under Starting Balances, as Actual does for a new account, so To Budget drops by the debt (specified). B. Keep the file's category (none), To Budget stays higher | A. B leaves To Budget 20000 too high in YNAB-E2 until the user acts. Actual's own rule is A |
| YNAB-D3 | Payment categories | A. Pre-select "Not imported" when the structural test T holds, propose only on name alone (specified). B. Never pre-select | A. Left as an ordinary envelope, a payment category breaks Available and To Budget. T needs a row, so a name alone is not enough to tick it |
| YNAB-D4 | Splits | A. Separate rows (D86, specified). B. Rebuild a split parent when records share account and date, carry `Split (i/n)` memos with consecutive i, and all n are present, shown in the review | A. The memo form has one source. Totals and Activity already close with A. Revisit B when a real file confirms the form |
| YNAB-D5 | Account types | A. No default, evidence shown, "Accept suggested" for off budget and credit card only (specified). B. Pre-select from evidence | A. The type moves To Budget and every row's classification, and the file has no type |
| YNAB-D6 | Categories with no activity | A. All visible, a list to hide with nothing ticked (specified). B. Hide automatically | A. Hidden state isn't in the file and hiding is reversible, but a guess is still a guess |
| YNAB-D7 | `import_source` on YNAB rows | A. None, so later bank files can match them (specified). B. Record them like other imports | A. B double-counts the overlap with the next bank file (YNAB-E9). The cost of A is that the batch isn't recorded, and a whole new budget needs no undo |
| YNAB-D8 | Reconciled rows | A. `Reconciled` sets reconciled (D86's table, specified). B. Never, as IMP-5.1 | A. The user reconciled in YNAB. Dropping it erases real history. It does differ from IMP-5.1, deliberately |
| YNAB-D9 | The income category's name | A. "Income" in group "Income" (specified, editable). B. Keep YNAB's "Ready to Assign" | A. Plain noun, and it is where Actual files income |
| YNAB-D10 | YNAB rows into an existing budget | A. Not in Phase 4 (specified). B. A transaction-import mode with the account and category steps | A. The whole-budget shape is what D86 chose, and merging needs dedupe the file's lack of ids makes unsafe |
| YEX-D1 | The apostrophe guard on payee and memo in the YNAB CSV | A. Keep it, as the plain CSV does (specified). B. Never, so YNAB shows the text exactly | A. A spreadsheet can run `=` text. The cost is a visible apostrophe in YNAB on a rare payee, and XL5 says how many |
| YEX-D2 | Plan (reference).csv | A. Include it, with figures the core passes in (specified). B. Leave it out of Phase 5 | A, if the core can supply the Budget screen's figures. If the exporter would have to recompute envelope math, B, because a second place deciding is a blocker (CLS-7) |
| YEX-D3 | Transfer legs in the YNAB CSV and OFX | A. `Transfer to {account}` and `Transfer from {account}` as plain payee text (specified). B. YNAB's `Transfer : {account}` | A. YNAB's file import does not link such text, so B would suggest a link that isn't there |
| YEX-D4 | Decimals in a currency whose places are 0 or whose mark is a comma | A. Always 2 decimals with `.` (specified, never rounds). B. Whole units when the cents are `00`, and the budget's mark | A. It is exact and matches EXP-1.1. Whether YNAB reads `1500.00` in a yen plan is unverified and the README says so |
| OEX-D1 | The account identity | A. `BANKID` `VERITAS`, `ACCTID` `VA` plus 20 hex of the SHA-256 of the id (specified). B. All zeros and the raw id | A. B breaks A-22 for a 36-character id, and A is stable across exports. Quicken may validate a routing number (unverified) |
| OEX-D2 | Dates | A. Noon GMT, `[0:GMT]` (specified). B. Date only | A. B means midnight GMT and an app that converts to local time shows the previous day in the Americas. Residual risk at UTC+13 and +14 |
| OEX-D3 | A budget with no currency | A. Refuse (specified). B. Ask the user to pick for this export | A. The budget's currency is a fact the user set, so the fix belongs in the budget. B is reasonable if Ryan prefers fewer stops |

---

# Sources

All read on 2026-12-07 unless noted. Anything not marked primary is secondary, and what depends on it says unverified in the text.

- YNAB, "How to Export Plan Data", support.ynab.com/en_us/how-to-export-plan-data-Sy_CouWA9.md (primary: two files, CSV or TSV, no targets or notes, file name start, memo tags in search; no headers).
- YNAB, "File-Based Import", support.ynab.com/en_us/file-based-import-a-guide-Bkj4Sszyo.md (primary: five fields, Outflow and Inflow or one column, matching and limits, no categories or splits).
- YNAB, "When the Month Rolls Over", "Handling Credit Card Overspending", "Credit Card Activity", "Credit Card Payments", "How to Handle Imported Credit Card Payments", "Transfer Transactions", "Split Transactions" and "YNAB Glossary" (primary): support.ynab.com/en_us/when-the-month-rolls-over-a-guide-rkyyd6qC9.md, `credit-card-overspending-an-overview-HkMGpSbJs.md`, `credit-card-activity-an-overview-Sk2mLluA9.md`, `credit-card-payments-a-guide-r1_506Q1j.md`, `how-to-handle-imported-credit-card-payments-SkXcoodci.md`, `transfer-transactions-a-guide-HJOsZz4Jj.md`, `split-transactions-a-guide-SJLEKwY0q.md`, `ynab-glossary-a-guide-BJd80SORq.md`. The pages say nothing about the export's columns.
- `parse-ynab-export` (npm), via cdn.jsdelivr.net/npm/parse-ynab-export/README.md (secondary: both header lines, `Split (1/2)` memo, `Transfer : ` payee, `Jun 2019` months, day-first dates, euro TSV).
- A Plan and Register to Firefly script, gist.github.com/StephenBrown2/1d1cdf5710a917d7ef1c09314d097fe3 (secondary: `Assigned` header, `Transfer : ` marker).
- A Register to Firefly script, gist.github.com/bernikr/98a8526bf59494dc6ce35d2cb166f6db (secondary: TSV with BOM, `R` for reconciled, `D.M.YYYY`, a `/ Transfer :` payee form).
- beancount.io, "YNAB CSV to Beancount", beancount.io/tools/csv-to-beancount/ynab.md (secondary: unused side is zero, day-first for comma plans, 13-column YNAB 4 register).
- YNAB API specification, docs.rs/crate/ynab-api/2.0.0/source/data/spec-v1-swagger.json (secondary here: `cleared`, `uncleared`, `reconciled`, flag colors, milliunits; it describes the API, not the file).
- PocketSmith, "Importing accounts and transactions from YNAB", learn.pocketsmith.com/article/555-importing-accounts-transactions-from-ynab (secondary: zip with two files, Register.csv).
- OFX 2.2 specification, financialdataexchange.org/wp-content/uploads/2025/12/OFX-2.2.pdf (primary, 2017-11-26 edition): section 1.5 (required elements are bold), 2.2 (header attributes), 2.8.3 (encodings), 3.2.3 (`FITID` A-255), 3.2.6 (`MEMO`), 3.2.8.1 to 3.2.8.4 (dates and zones), 3.2.9.1 and 3.2.9.2 (amounts and signs), 11.3.1 and 11.3.1.1 (`BANKACCTFROM`, account types), 11.4 (`STMTRS`, `STMTTRN`, `TRNTYPE` values, `LEDGERBAL`). Bold was read from the PDF's font data, because the text layer loses it.
- Actual (compatibility reference): `docs/actual-format.md` section 5.4 and `reference/actual/packages/loot-core/src/server/budget/envelope.ts:48-72`, `:98-226`; `transfer.ts:25-45` (via CLS-4); `payees.ts:19-29` (via CLS-8 C-3).
