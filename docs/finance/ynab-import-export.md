# YNAB import, YNAB-compatible CSV export and OFX export (D86, phases 4 and 5)

Status: **Not built.** Draft for D86 Phases 4 and 5, for the code in `veritas-providers` (provider id `ynab` for import, and export providers for the YNAB-compatible CSV and for OFX). Owner: Fred. Builds on import-export.md (IMP-n, EXP-n), csv-import.md (CSV-n), classification.md (CLS-n), statements.md (ST-n), migration.md (MIG-n), starter-categories.md (SC-n), to-budget.md (TB-n), valuations.md (VAL-n), debt.md and `docs/adr/D86-import-export-providers.md` sections 2 and 3. Amounts are integers with 2 implied decimals in every currency (CLS-12.15). Examples use USD and made-up numbers, in cents in the data lines. Nothing here divides, so nothing here rounds. A number that cannot be stored exactly is refused, never rounded. Ryan decided every decision in YNAB-13 on 2026-12-07, and the text specifies his choices. Two are conditional or extra: YEX-D2 is option A only if the core can pass in the Budget screen's figures and otherwise option B, and Ryan confirmed YNAB-7.1's rule that rows in an off-budget account lose their category.

Prefixes, checked unused in `docs/`: **YNAB-n** (import), **YEX-n** (YNAB-compatible CSV export), **OEX-n** (OFX export), **XPR-n** (what every export shares), **YL-n** (import loss lines), **XL-n** (export loss lines). EXP-1 to EXP-5 already belong to the plain CSV and JSON exports in import-export.md, so the new exports do not reuse that prefix. Sections YNAB-1 to YNAB-12 are the import. XPR-1 to XPR-4, YEX-1, YEX-2 and OEX-1 to OEX-3 are the exports. YNAB-13 holds every decision and YNAB-14 the sources.

Scope: a whole-budget import of YNAB's web export (a plan file and a register file), and two exports. **Not covered, by D86's own table:** YNAB 4 (YNAB-D1), YNAB's API (Veritas makes no network calls), and importing YNAB rows into an existing budget (YNAB-9.1).

What is reused and not repeated: CSV-2.1 to CSV-2.8 (bytes, delimiter, quoting, width, limits, cells never executed), CSV-4.1 to CSV-4.4 (date formats, ambiguity resolved by proof or refused), CSV-4.9 (amount text by hand, never a float, with the explicit decimal mark mode, extended by YNAB-3.1), IMP-3.1 with four exceptions, IMP-3.3 and IMP-3.7 (payees, `imported_payee`), IMP-5.4 (future-dated rows), IMP-12 (Make transfer), CSV-7.4 (a row in an off-budget account has no category, applied by YNAB-7.1), CLS-4 and CLS-4.2 (one classification, in one place), SC-2.3 (the "Starting Balances" category), MIG-4 (the goals step), EXP-1.1, EXP-3 and EXP-4 (money text, identity, README wording).
- **The four exceptions to IMP-3.1.** A YNAB row may carry a **category** (YNAB-7.1), a **transfer link** (YNAB-7.4), the **starting-balance flag** (YNAB-7.2) and **reconciled** (YNAB-7.9). D86's table allows all four. IMP-3.1 says the importer sets none of them, so this file overrides it for the YNAB provider only, and import-export.md points here at IMP-3.1, IMP-3.4 and IMP-5.1.
- **IMP-3.4 stays true in one respect.** The YNAB import never creates a counterpart leg. It links two rows that are both in its own file (YNAB-7.4).
- **csv-import.md is unaffected.** CSV-10.1 ("the import itself links nothing") is about the bank CSV and the Mint, Monarch and Copilot presets, and csv-import.md lists YNAB as out of scope.

**Facts about YNAB, and how sure they are.**
- YNAB's own pages (support.ynab.com) say the export has no targets or category notes, comes as two files (CSV, or TSV for currencies that use a comma), and has a file name starting "YNAB Export - {plan name}".
- They do not list column headers, sign rules, date formats or how splits and transfers look. Those come from third-party code and samples and are **unverified** wherever this file says so. That includes the column headers, the text `Inflow: Ready to Assign`, and what YNAB does with the inflow side of a transfer that arrives as a plain payee.
- Sources are listed in YNAB-14. No real data was read and `fixtures/private/` was not touched.

## YNAB-1 Definitions

| Term | Meaning |
|---|---|
| Register file | The transaction file. One record per transaction, or per part of a split. |
| Plan file | The monthly file. One record per category and month, with Assigned, Activity and Available. YNAB's own earlier name for the Assigned column is Budgeted, and the file has been called Budget.csv. |
| Source category | A distinct pair (category group text, category text), trimmed, from either file. |
| RTA category | YNAB's built-in income category, the one inflows are filed under. Its text in the file is `Inflow: Ready to Assign` in the third-party sources read (unverified). |
| Payment category | YNAB's per-card "Credit Card Payment" category (YNAB-5.4). It holds money set aside for the card bill. It has no Veritas or Actual equivalent. |
| Leg | One side of a transfer, in one account. |
| Part | One record of a split. |
| Starting row | The record that holds an account's opening balance (YNAB-7.2). |
| YNAB Available | The Plan file's Available column. |
| Veritas Available | The envelope balance by Actual's math (R-BUD-1, `docs/actual-format.md` section 5.4, `envelope.ts:48-72`). |
| Symbol | The currency text in an amount cell (YNAB-3.1). |

## YNAB-2 Reading the files

- **YNAB-2.1** **What the user gives.** A zip, or two or one loose files chosen together.
  - **Names.** File names are matched by suffix, case-insensitively: `Register.csv`, `Register.tsv`, `Plan.csv`, `Plan.tsv`, `Budget.csv`, `Budget.tsv`.
  - **A name never decides anything alone.** Each file is checked by its header signature (CSV-1). A file whose headers do not fit its name is refused with what it looks like ("This looks like a YNAB 4 export", "This looks like a bank file").
  - **Which files are required.** The register file is required, because accounts and transactions come from it. The plan file is optional: without it the budget is imported with no assigned amounts, YL1 says so, and the checks of YNAB-8 that need it are skipped.
  - **Zip or two files.** Some sources describe the export as a zip (tiller, PocketSmith, unverified) and YNAB's help says "two separate files". Both are accepted.
- **YNAB-2.2** **Zip safety.** A zip is read in memory and never extracted to disk. At most 8 entries, each at most the size limit of `text.rs` after decompression, and the total after decompression within the same limit. Entry names are matched by suffix only and are never used as paths. A zip with two register files, or two plan files, is refused. Hostile input returns a typed error and never panics (R-REL-7). **Code requirement:** `ImportInput` is one file today (`lib.rs`). A multi-file input, or a provider that opens the zip with the `zip` crate already used by `csv_export.rs`, is a contract change.
- **YNAB-2.3** **Text and delimiter.** CSV-2.1 to CSV-2.8 apply without change, with these notes.
  - A byte order mark is read as CSV-2.1 says (a third-party script reads a YNAB TSV as UTF-8 with a BOM, unverified).
  - The delimiter is tab or comma, chosen by the header line as CSV-2.2 says.
  - YNAB writes TSV for currencies that use a comma as the decimal mark (YNAB help, primary), which YNAB-3.1 uses as a cross-check.
- **YNAB-2.4** **Required headers**, compared by header signature (trimmed, whitespace collapsed, lowercased):
  - Register: `account`, `date`, `payee`, `category group`, `category`, `memo`, `outflow`, `inflow`. Optional: `flag`, `cleared`, `category group/category`. The combined column is never split on its separator, because a name can contain it. Headers are from the `parse-ynab-export` sample and a gist (unverified).
  - Plan: `month`, `category group`, `category`, `activity`, `available`, and `assigned` or `budgeted` (one of them, treated as the same role). Optional: `category group/category`.
  - Any other column is listed once by header name (YL2). A file missing a required header is refused and the missing names are listed.
- **YNAB-2.5** **A YNAB 4 file is refused by name.** Its register has 13 columns including `check number` and `running balance` (beancount.io, unverified). A register header with either of those names gets "This looks like a YNAB 4 export. Veritas reads YNAB's current export." (YNAB-D1).
- **YNAB-2.6** **A record whose width differs from the header is refused and counted,** as CSV-2.4 says, including its one exception: a record with exactly one extra cell that is empty is read as if the cell were absent. A register record is counted in L1. A plan record is counted in YL20, never in L1, so that `R = I + F` in YNAB-8.3 holds for the register alone. Nothing is imported from a file that is refused as a whole.

## YNAB-3 Currency, amounts and dates

- **YNAB-3.1** **One currency, stated by the budget, never guessed.** The import creates a new budget, and onboarding step 1 has already chosen its currency and number format (D86 section 4). Amount cells carry a currency symbol or code (samples show `€144,36`, `-€197,44`, `kr 30,00`, unverified).
  - **Finding the symbol in a cell.** First set aside one sign (`+`, `-`, U+2212, leading or trailing) or one pair of parentheses, wherever it sits (`-€197,44`, `€-197,44`). Then, if what remains starts or ends with the budget's symbol text or its currency code, compared as exact text, that is the symbol (this is how `Rs.`, `CA$` and `A$` from the currency list are found). Otherwise the symbol is the longest run at the start, or at the end, of what remains made of characters that are not digits, not whitespace and not one of `.` `,` U+0027 U+2019 U+00A0 U+202F. Letters count (`kr`, `CHF`, `Kč`). One space between symbol and digits is allowed. A symbol at both ends is a refused row (L1, "its amount has a symbol on both sides"). What is left after the symbol must be a number under the budget's marks (the bullet "Marks come from the budget's number format", below), or the row is refused ("its amount isn't a number").
  - **Mixed symbols refuse the file.** Cells that carry no symbol say nothing and are accepted. If two different symbol texts appear (`€` and `kr`), nothing is imported and the message is "This file uses more than one currency symbol ({symbols}). Veritas doesn't convert between currencies, so it can't import this file." There is no confirmation, because amounts in two currencies cannot be summed.
  - **The one symbol against the budget.** If it equals the budget's currency symbol or its currency code, nothing more is asked. If it equals neither, the plan blocks the import until the user confirms "This file's amounts use {symbol} and this budget is in {currency}. Amounts are imported as written, without conversion." (IMP-8.3's wording and rule). A budget with no currency code and no symbol (Actual's "None"), or a file with no symbol at all, has nothing to compare and is not blocked, as IMP-8.3 says. The symbol is then dropped.
  - **Marks come from the budget's number format, never Automatic.** This is the explicit mode of CSV-4.9, with the table below. The thousands mark is optional. Any other thousands mark, or a thousands mark in the wrong place, is a refused row.

    | Budget `NumberStyle` | Decimal mark | Thousands mark, if present |
    |---|---|---|
    | `CommaDot` | `.` | `,`, groups of 3 |
    | `DotComma` | `,` | `.`, groups of 3 |
    | `SpaceComma` | `,` | space, U+00A0 or U+202F, groups of 3 |
    | `ApostropheDot` | `.` | U+0027 or U+2019, groups of 3 |
    | `CommaDotIn` | `.` | `,` in Indian grouping: the last group has 3 digits and every earlier group has 2, with a first group of 1 or 2 digits |

  - **Code requirement.** CSV-4.9's grammar accepts groups of exactly 3 with `.`, `,`, space, U+00A0 and U+202F only. `ApostropheDot` and `CommaDotIn` need two additions, so the YNAB entry point takes the budget's `NumberStyle` and not just a decimal mark. Which grouping YNAB itself writes into the file for each of its number formats is unverified.
  - **Delimiter cross-check.** A tab-delimited file with a budget whose decimal mark is `.`, or a comma-delimited file with a budget whose decimal mark is `,`, blocks the import with "This file uses a comma as the decimal mark and the budget uses a period." (or the reverse), because the file and the budget disagree and one of them is wrong. The user cannot confirm past this block. The way forward is to go back to onboarding step 1 and change the budget's number format, or to choose other files. Other delimiters (`;`, `|`) get no cross-check.
- **YNAB-3.2** **Register amounts.** Outflow and Inflow each hold a magnitude, and the unused side is written as zero (beancount.io, unverified) or blank. A row's amount is `inflow - outflow`. Rules of CSV-4.6 apply: both blank is a refused row, both non-zero is a refused row, a minus sign or parentheses in either column is a refused row. A zero row is imported as given (CSV-4.10).
- **YNAB-3.3** **Plan amounts** (Assigned, Activity, Available) are signed, with a minus before or after the symbol (`-€197,44`, `€-197,44`). Same parse, same refusals for fractions of a cent, same `MAX_MINOR` limit. A plan row with an unreadable amount is refused and counted in YL20 (not L1, see YNAB-8.3), and the checks of YNAB-8 name its category and month.
- **YNAB-3.4** **Stored at 2 implied decimals in every currency** (CLS-12.15). A yen cell `-1500` is `-150000`. More than 2 fraction digits are accepted only when every digit after the second is `0` (CSV-4.9). YNAB keeps amounts in thousandths internally (an API fact, from the API specification, unverified for the file), but a file amount with a non-zero third decimal is a refused row.
- **YNAB-3.5** **Register dates** follow CSV-4.1 to CSV-4.4 exactly: a date order is chosen by the user or proven by the data, never defaulted from the first row. YNAB writes the plan's own date format (day-first for comma-decimal plans in three samples, unverified), and the file does not name it, so a file whose days are all 12 or less blocks until the user picks an order. Nothing is guessed from the delimiter.
- **YNAB-3.6** **Plan months** are `Mon YYYY` or `Month YYYY` with an English month name and a 4-digit year (`Jun 2019`, the `parse-ynab-export` sample, unverified). The month is that calendar month. Any other text is a refused plan row, counted in YL20. A file where every month is refused is refused as a whole.

## YNAB-4 Accounts

- **YNAB-4.1** **Accounts come from the register's Account column**, distinct by exact trimmed text, in order of first appearance. An empty account cell is a refused row ("it has no account").
- **YNAB-4.2** **The file does not say what an account is.** No type, no on-budget or tracking flag, no closed flag, no balance. (The headers above have none, unverified. YNAB's API carries them, and Veritas never calls it.) So **the type is the user's choice with no default**, as CSV-9.5 rules (YNAB-D5).
  - The account step lists each account with its row count, money in and out, and how many of its non-transfer rows that are not starting rows carry a category (those rows lose it if the account is typed off budget, and are the rows YL17 counts, YNAB-7.1).
  - The user picks one of the 15 labels of ST-11.10.1 for each.
  - The type fixes the budget flag and the side (ST-11.1), and the flag decides how every row is classified (CLS-4), so a guess here moves To Budget by large amounts. Nothing is pre-selected.
- **YNAB-4.3** **Evidence is shown, and decides nothing.** Each line may carry supporting text from structure only (MIG-1.7). The "Accept suggested" button sets only the lines that have a proposal, and the user still sees each one. Only one kind of evidence makes a proposal (YNAB-D5):
  - **Credit card (proposal):** the account's name equals a payment category that passes the structural test of YNAB-5.4. Proposal: the label Credit card (`credit_card`).
  - **Off budget (text only):** the account is the counterpart of a paired transfer (YNAB-7.4) in which exactly one leg has a category. YNAB requires a category for a transfer between a budget account and a tracking account, and none between accounts of one kind (support.ynab.com "Transfer Transactions", primary). The line reads "Looks like an off-budget account." It sets nothing, because 10 of the 15 labels are off-budget or loan labels (brokerage, retirement, house, vehicle, other asset, and five loan labels) and the evidence cannot tell which one.
  - **Supporting text only, no proposal:** a payee `Payment : {account}`. YNAB shows "Transfer: [Account] or Payment: [Account] ... depending on the account type" (primary), but which types get which is not stated, so it is not proof.
  - A name such as "Mortgage" or "Savings" never produces a proposal (CLS-3.4).
- **YNAB-4.4** **Every created account is open.** Which accounts YNAB had closed is not in the file (YL10). A user closes them afterwards (ST-11, history is kept).
- **YNAB-4.5** **Accounts are listed in order of first appearance.** YNAB's sidebar order is not in the file.

## YNAB-5 Categories and groups

- **YNAB-5.1** **Source categories** are the distinct (group, category) pairs of the plan file and the register file, with non-empty text. Names are kept as written, including emoji (a sample has "🍲 Groceries"). Groups are created in the order of first appearance in the plan file, then the register file, and categories in order inside their group. A pair used by register rows but missing from the plan file is still created, because its rows need it (YL12). **The RTA pair is not a source category.** A record of either file that matches the RTA category of YNAB-5.2 (the same match, applied to the plan's category cells too) is never created as a category under its YNAB name. A plan record that matches it is skipped: it gets no cell (income categories get none, YNAB-6.1), it is not checked by YNAB-8.1 or YNAB-8.2, and it is not counted in YL12, YL18 or YL20, because the file carries no Ready to Assign figure that Veritas can compare (YNAB-6.5).
- **YNAB-5.2** **The RTA category is income** (YNAB-D9, YNAB-D11).
  - **The match.** A register record whose category cell is exactly `Inflow: Ready to Assign`, or whose group is `Inflow` and category is `Ready to Assign`, trimmed and case-sensitive, is filed under one created income category named **Income** in the income group **Income** (the names the user may edit on the category step, which YNAB-5.5 then checks against every source group and category). The text is the name third-party sources use and is unverified. It is not localized in any source read.
  - **The Income group.** It is the one income group of the import. It also holds **Starting Balances** (SC-2.3), always created, kind `income`, used by YNAB-7.2.
  - **No match: the step blocks, when there is something to pick.** If no record matches the RTA category and at least one positive-amount record that is not a starting row and whose payee has no transfer marker (YNAB-7.4) carries a source category, the category step asks "Which category holds your income?" with no default. It lists exactly the source categories of those records. The user picks one, or picks "None of these is income". The import cannot continue without an answer.
  - **Every listed category the user does not pick stays an expense category,** whatever the answer, and its positive records are ordinary rows. Each is a refund that reduces spending (CLS-4 row 13, CLS-6), and YL19 counts them per category, so the user sees the effect before anything is written. After "None of these is income" that is every listed category. After picking one, it is every other listed category.
  - **Positive records with no source category** are not in the question, because picking a category cannot place them. They are ordinary uncategorized rows (CLS-4 row 15, IMP-3.1). They never cause the block by themselves.
  - **A chosen category is moved into the Income group.** The picked source category is created as an income category inside the Income group, with its own name, and its records are filed there. It is not left in its YNAB group. Actual's budget sheet counts only the first income group toward total income (`actual-format.md` R-BUD-1), so an income category left in a second income group would never reach To Budget (YNAB-E13). No category named Income is created when no record matched.
- **YNAB-5.3** **Hidden state and inactivity.** The file carries no hidden flag and may or may not list hidden categories (unverified). Every category used by a row or a plan record is created visible. The category step shows, for information, how many categories have no assigned money and no row in any month (YL18), and offers a list the user may tick to hide, with nothing ticked (YNAB-D6). Hiding never drops data (CLS-3.2).
- **YNAB-5.4** **Payment categories are not imported** (YNAB-D3). Test **T**, structure plus name:
  1. the category text equals the name of an account in the register file, exactly;
  2. at least one register record carries it;
  3. every register record carrying it is a transfer leg (YNAB-7.4 marker) whose payee names that same account.
  - **When T holds,** the line starts as **Not imported (card payment category)**, pre-selected, and the user sees it before continuing.
  - **When only (1) holds** (no records, or other records exist), the same choice is offered as a proposal, not selected, because a user may have an ordinary envelope named like an account.
  - **Group text is extra evidence.** YNAB's help lists payment categories in a "Credit Card Payments" section of the category list (support.ynab.com "How to Handle Imported Credit Card Payments", primary). Whether the export's Category Group column uses that text is unverified. When a category's group text is exactly `Credit Card Payments`, the line shows it as supporting text. A category in that group whose name equals no account (for example after an account was renamed) is offered as a proposal, not selected. The group text never pre-selects anything, because T's structure decides (MIG-1.7).
  - **The card's own leg.** If YNAB also stamps the payment category on the card's own leg (payee `Transfer : CHK`, category `VISA`), condition 3 fails, because that leg's payee names another account. The line is then a proposal only. Example YNAB-E11 pins it.
  - **If every category of a group is not imported, the group is not created.**
  - **A payment category the user keeps** is an ordinary expense category. Its plan rows are imported as ordinary budget cells, and YNAB-8 will show that its Available does not close (YL13).
  - **Why:** in YNAB a card purchase moves money from the spending category into the card's payment category, and a card payment is a transfer filed under that category. In Actual and Veritas a card purchase reduces its spending category directly, a payment is a transfer between two on-budget accounts with no category, and the card is a liability in the on-budget total. See YNAB-6.4 and example YNAB-E1.
- **YNAB-5.5** **Name clashes block, and never merge.** Actual refuses two groups with one name ignoring case, and two categories of one name inside a group (CLS-4.1, MIG-4.1's predicate: Unicode upper-case equality, no trimming). The check runs over the groups and categories that will be created, **including the ones the import itself creates**: the Income group of YNAB-5.2 under its current name ("Income" unless the user edited it), its category **Starting Balances**, and the category **Income** or the picked income category inside it. A source group is checked only if it will be created, so a group whose every category was moved or not imported (YNAB-5.2, YNAB-5.4) is not.
  - **What blocks.** Any such pair, whether it is two source names or a source name and a created name. This includes a source group named `Income` or `income`, a source category named `Starting Balances` that is picked as the income category, and a created name the user edits so that it equals a source group.
  - **The outcome.** The category step asks the user to rename one of the two before continuing. A source group is never merged into the created Income group. Merging would turn every category in it into an `income` category (YNAB-5.6) without the user having said so.
  - **Re-check.** The check runs again after every edit on the step, because editing one name can create or remove a clash.
- **YNAB-5.6** **Kinds.** A created category in the income group is `income`, every other is `expense` (CLS-3). No category gets `savings` or `debt_principal` from a name or a transfer (CLS-3.4). YL9 counts the paired transfers between an on-budget and an off-budget account that carry an expense category (CLS-4 row 8, both directions), and the CLS-4.2 and MIG-5 wizard follows.

## YNAB-6 Budget months: Assigned, rollover and overspending

- **YNAB-6.1** **The budget is an envelope budget** (`budgetType` envelope, `zero_budgets`). One budget cell per (category, month) whose Assigned is not zero, with `amount` = the Assigned integer exactly (CLS-12.2: never converted). A record with Assigned 0 writes no cell, which Actual reads as 0. **Every imported cell has `carryover` false.** No hold (`buffered`) is written: YNAB has none. Income categories get no cell, and a plan record of the RTA category is skipped (YNAB-5.1).
- **YNAB-6.2** **Months.** The first budget month is the earliest month among plan records and register dates, the last is the latest in either. Months between are not written.
- **YNAB-6.3** **Veritas computes Available by Actual's math and never forces it to match YNAB** (R-BUD-1). `leftover = budgeted + spent + (carryover[prev] ? leftover[prev] : max(0, leftover[prev]))`.
- **YNAB-6.4** **How rollover and overspending map.**

  | Case | YNAB (support.ynab.com, primary) | Actual and Veritas | Effect of the import |
  |---|---|---|---|
  | Positive Available | Rolls into next month | Rolls (`leftover-pos`) | Same. No flag needed |
  | Negative Available from spending in cash | Category resets to 0 next month, the amount comes out of next month's Ready to Assign | Category resets to 0 (carryover false), the deficit is charged to next month's To Budget (`last-month-overspent`) | Same figures |
  | Negative Available from spending on a card ("credit overspending") | Category resets to 0, the debt shows as an Underfunded alert on the card's payment category, and Ready to Assign does not change until the user assigns money to that category | Same reset, and the deficit is charged to next month's To Budget at once | **Differs in timing and in whether the user acts.** Until the user assigns money to the payment category in YNAB, Veritas's To Budget is lower than YNAB's Ready to Assign by the overspent amount (YNAB-E1) |
  | Mixed | YNAB counts the cash part first and shows red | No split | The whole deficit is charged |
  | Assigned | Resets to 0 each month, Available carries | A cell per month | Same |
  | Card payment category Assigned | Reduces Ready to Assign | No such category | Dropped from the budget and listed (YNAB-6.5) |

  Where YNAB and Actual differ, the result stays Actual's, and the difference is shown in labels and counts (YL5, YL3), never by changing the math.
- **YNAB-6.5** **Assigned amounts of payment categories go to a review list and nowhere else.** The list shows, per card and month, the Assigned figure and the total. The text says what it means: "You assigned {amount} to card payment categories. Veritas has no such envelope: card purchases already reduce their own categories, and overspending on a card is taken out of next month's To Budget." Whether this leaves To Budget equal to YNAB's Ready to Assign depends on what the money was for (YNAB-E1 closes the case where it covered credit overspending exactly). The file carries no Ready to Assign figure, so Veritas cannot compare it and does not claim to.
- **YNAB-6.6** **Targets and notes are not in the file.** After the import, "Set goals now" is MIG-4 as written: envelopes that pass S2 or S2b, shown unticked, with an empty required target. S1 never holds, because there is no `#goal` note, `goal_def` or `long_goal` in a YNAB import. A name never makes an item appear (MIG-1.7).
- **YNAB-6.7** **To Budget is shown per month by Actual's math** and the import report states its figure for the first and latest month, with the overspent category-months counted (YL5).

## YNAB-7 Transactions

- **YNAB-7.1** **One record is one ordinary row, with four exceptions to IMP-3.1** (see the reused list at the top). `classify` decides the rest (CLS-7). The import writes no kind, no balancing row, and no reconciliation marker beyond YNAB-7.9, and plugs nothing (IMP-4.1).
  - **Fields set from the record:** account, date, amount (YNAB-3.2), payee (YNAB-7.8), notes (YNAB-7.6), cleared and reconciled (YNAB-7.9).
  - **Category, as mapped, for a row in an on-budget account** (the mapping of YNAB-5), except the cases of YNAB-5.4 and YNAB-7.5.
  - **A non-transfer row in an account the user typed as off budget has no category.** Actual clears the category of any row in an off-budget account (`actual-format.md` section 4.1, "The server write path", steps 2 and 4, `batchUpdateTransactions`), and that behavior is the compatibility rule. The file's category is left off and counted (YL17), and the account step has already shown the count (YNAB-4.2). The row is CLS-4 row 11 either way, so no classification changes. This is the same rule as CSV-7.4. A budget account typed off budget by mistake shows up as a YNAB-8.1 finding, and the user can go back and change the type before anything is written.
  - **Which line counts what.** YL17 counts only rows that are not starting rows. A starting row (YNAB-7.2) in an off-budget account is counted by YL14 when its file category was not the RTA category or empty, and is counted by no line otherwise. It is never counted by both YL14 and YL17.
  - **Starting-balance flag and transfer link** are YNAB-7.2 and YNAB-7.4.
- **YNAB-7.2** **Starting rows.** Per account, the earliest record (by date, then file order) whose payee is `Starting Balance` (trimmed, case-insensitive) is the starting row: at most one per account.
  - It gets the starting-balance flag (CLS-4 row 2), so the opening balance is never income.
  - **On-budget account:** its category is **Starting Balances** (SC-2.3), whatever the file shows, because that is how Actual files a new on-budget account's opening balance, and so To Budget drops by the debt for a card that opens with one (YNAB-D2).
  - **Off-budget account:** it has no category (YNAB-7.1).
  - A starting record whose file category was something other than the RTA category or empty is counted (YL14).
  - An account with no starting row has no opening balance and its balance is the sum of its rows (YL10).
  - The word "Starting Balance" is YNAB's own system payee (no source read, unverified). Every other record with that payee is an ordinary row.
- **YNAB-7.3** **RTA rows** (the category of YNAB-5.2) that are not starting rows are filed under the created Income category with their own date and sign. A negative amount reduces income, as in Actual.
- **YNAB-7.4** **Transfers.**
  - **The marker.** A payee that, trimmed, starts with exactly `Transfer : `, `Transfer: `, `Payment : ` or `Payment: ` (case-sensitive), and whose remainder equals the name of another account in the file. YNAB shows both prefixes in its payee list (primary), and the export shows `Transfer : {account}` (three third-party sources, unverified). `Payment` in the export is unverified (no source read). Each spelling is pinned by a test that names its source. A payee that mentions `Transfer :` after other text is not a marker (a gist trims such a prefix, unverified) and is counted (YL6).
  - **Pairing.** Leg A in account X with remainder Y and leg B in account Y with remainder X, on the same civil date, with amounts that sum to 0 and are not 0. One to one, in file order. YNAB's help does not say both legs share a date, so a pair on different dates is not guessed.
  - **A paired transfer** is linked as IMP-12.2 describes: each leg's payee is the transfer payee of the other account, `transfer` is the other row's id, and the category follows the sides. Both accounts on budget, or both off budget: no category (a category in the file is cleared and counted, YL4). One on budget and one off budget: the on-budget leg keeps its category and the off-budget leg has none (IMP-12.2). The pair is then CLS-4 rows 4 to 10, and YL9 counts the pairs whose category is `expense` (row 8) until the user assigns kinds (CLS-4.2). Row 8 holds in both directions: a pair whose on-budget leg is negative adds to spending, and a pair whose on-budget leg is positive reduces it, so YL9 counts both and says so.
  - **An unpaired leg** is an ordinary row with its payee text as an ordinary payee (IMP-3.3), never a created counterpart (IMP-3.4), and is counted (YL6). It is classified alone (IMP-3.1). After the import, pairs within 4 civil days, each with exactly one partner, are offered as CSV-10.2 to CSV-10.4 offer them, by click, nothing pre-selected.
  - **A transfer inside a split.** A split part (YNAB-7.6) is its own row. If its payee has a transfer marker, it pairs with the other account's leg by the pairing rule above, and the other leg must be one record with the opposite amount. If no such record exists it is an unpaired leg.
- **YNAB-7.5** **Card payments.** A payment is a transfer, and its checking leg carries the card's payment category in YNAB (support.ynab.com, "How to Handle Imported Credit Card Payments", primary: choose the receiving card as the category). Any record whose category is a not-imported payment category (YNAB-5.4) has **no category** after the import, whatever the pairing, and is counted (YL4). A paired payment between two on-budget accounts is CLS-4 row 4 and never counts as spending. A card purchase is spending on the day of the swipe in its own category (debt.md). Paying the card once for two statements is one transfer of the sum, and the card account's balance closes (YNAB-E1).
- **YNAB-7.6** **Splits come over as separate rows, as D86 says** (YNAB-D4).
  - **The form.** A split is, in the one sample read, one record per part, with the memo starting `Split (i/n) ` (`parse-ynab-export`, unverified, one source).
  - **Each record** is imported as its own ordinary row with its own category and amount. The sum of the parts equals the original total, so balances and each category's Activity close. The memo text is kept as the notes. No parent row is built.
  - **Counting.** Records whose memo matches `Split (i/n) ` are counted (YL7).
- **YNAB-7.7** **Memo and tags.** The memo is the notes, trimmed and otherwise unchanged. A `#word` in a memo is therefore a tag by Actual's own rule (`docs/actual-format.md` section 4.10), and YNAB's help also says transactions can be searched by "memo tag" (primary). Flags (YNAB-7.10) are appended as CSV-8.2 appends tags. No `tags` row is written.
- **YNAB-7.8** **Payees.** The payee text becomes an ordinary payee through `payee_named` (IMP-3.3) and is kept as `imported_payee` (IMP-3.7). `Starting Balance` is an ordinary payee text, as Actual's own. A transfer marker payee is replaced by the transfer payee only when the pair is made (YNAB-7.4).
- **YNAB-7.9** **Cleared and reconciled.** Cleared text, case-insensitive: `C` or `Cleared` is cleared; `R` or `Reconciled` is cleared and reconciled; `U`, `Uncleared` or empty is neither. Anything else is neither and is counted (YL15). The letters and the words are both accepted because sources disagree (a gist reads `R`, the API names the three states in full, unverified for the file).
  - **This differs from IMP-5.1 on purpose.** IMP-5.1 says a bank file never sets reconciled, because Veritas has not reconciled anything. Here the user did, in YNAB, against their bank, and D86's table says `Reconciled` sets reconciled. Dropping it would erase that history (YNAB-D8). import-export.md IMP-5.1 now names this exception.
  - No `mark_cleared` default applies: an uncleared row stays uncleared.
- **YNAB-7.10** **Flags.** The six colors YNAB's API names (red, orange, yellow, green, blue, purple) become the tag `#flag-<color>`, lowercase, appended to the notes after a single space, once, after the memo (D86 decision 4). The flag column's text format is unverified. Any other non-empty flag text is left out and counted (YL8). A flag is never a category, a payee or a kind.
- **YNAB-7.11** **Future-dated and zero rows** are imported with their own date and amount (IMP-5.4, CSV-4.10), counted by L9 when future.

## YNAB-8 The import's own checks

These are identities over the file, run on stored integers, per month and category. A finding is shown, never plugged, never forced, and does not block the import (the user may continue).

- **YNAB-8.1** **Activity closes.** For each imported (not payment) category and month with a plan record: Activity equals the sum of the amounts of the imported rows stored in that category and dated in that month. The sum uses the category as stored (YNAB-7.1), so a row whose category was left off in an off-budget account (YL17) is not in it and shows as a finding. A difference is reported with the category, the month, YNAB's figure, the sum and the difference, which is always Veritas's figure minus YNAB's (here the sum minus Activity).
- **YNAB-8.2** **Available closes.** For each such category and month: YNAB Available equals Veritas Available (YNAB-6.3). It holds when Assigned, Activity and rollover mapped correctly and the months run without a gap. A difference is reported the same way, again Veritas's figure minus YNAB's. Negative values are compared as given: a category that is negative in month M and 0 in month M+1 is the reset of YNAB-6.4, not a finding.
- **YNAB-8.3** **Row counts reconcile.** Let `R` be the records of the register file after the header, blank records ignored. Let `I` be the rows imported, where each split part is one row and each leg of a transfer is one row. Let `F` be the register records refused and counted in L1. Plan records are not in `R`, `I` or `F`: a refused plan record is counted in its own line, YL20 (decided: its own line, so that a register-only test holds). Then `R = I + F`. A test asserts it on every example, and one example has a refused plan record and a refused register record (YNAB-E15).
- **YNAB-8.4** **The report** lists at most 20 findings by name and the total count (YL13). A budget with no plan file skips 8.1 and 8.2.

## YNAB-9 Duplicates, re-import and later bank files

- **YNAB-9.1** **A YNAB import always creates a new budget** (D86 section 1). It is never merged into an existing budget, so there are no existing rows to dedupe against. Adding YNAB rows to an existing budget is not supported in Phase 4 (YNAB-D10). The generic bank CSV mapper imports one account's rows into an existing account (csv-import.md, Scope line) and has no YNAB preset.
- **YNAB-9.2** **Inside the file.** Two identical records on one day are two rows (CSV-11.1's `n`). A mirrored transfer leg is not a duplicate: each leg is imported once, in its own account, and pairing links them (YNAB-7.4).
- **YNAB-9.3** **YNAB rows get no `import_source` row**, so they stay candidates for IMP-6.3 (YNAB-D7).
  - **Why.** A user who keeps importing bank files after the YNAB import will have an overlap, and a bank row with the same amount within 4 days of a YNAB row is then offered as "matches your entry", by click, default Leave out.
  - **If YNAB rows had an `import_source`** they would never be candidates (IMP-6.3, CSV-E7), and the overlap would be counted twice (YNAB-E9).
  - **Running the same files twice** makes a second budget. No warning is specified, because a provider cannot read other budgets.
- **YNAB-9.4** **Nothing is merged or deleted without the user seeing it** (D86 section 3).

## YNAB-10 Import loss list

Counts, shown before anything is written. A line with a count of 0 is not shown. L1 (rows that couldn't be read) and L9 (future-dated) are IMP-9's, unchanged. L1 counts register records only. Plan records that couldn't be read have their own line, YL20. Every line has a plural and a singular form, except YL1, which is fixed text.

| Id | Line (plural / singular) | Source |
|---|---|---|
| YL1 | "No plan file was chosen, so no assigned amounts were imported." | YNAB-2.1 |
| YL2 | "{n} columns weren't imported: {names}." / "1 column wasn't imported: {name}." Always also: "Targets and category notes aren't in a YNAB export. Set goals now lists envelopes that look like savings goals." | YNAB-2.4, YNAB-6.6 |
| YL3 | "{n} card payment categories weren't imported. {amount} was assigned to them in {m} months." / "1 card payment category wasn't imported. {amount} was assigned to it in {m} months." ("1 month" when m is 1) | YNAB-5.4, YNAB-6.5 |
| YL4 | "{n} rows carried a card payment category, or a category on a transfer between two on-budget or two off-budget accounts. The category was cleared." / "1 row carried a card payment category, or a category on a transfer between two on-budget or two off-budget accounts. The category was cleared." | YNAB-7.4, YNAB-7.5 |
| YL5 | "{n} category months were overspent. Veritas takes overspending out of next month's To Budget, whether it was spent in cash or on a card." / "1 category month was overspent. Veritas takes overspending out of next month's To Budget, whether it was spent in cash or on a card." | YNAB-6.4 |
| YL6 | "{n} transfer rows couldn't be paired and are imported as ordinary rows. After the import you can link obvious pairs with Make transfer." / "1 transfer row couldn't be paired and is imported as an ordinary row. After the import you can link obvious pairs with Make transfer." | YNAB-7.4 |
| YL7 | "{n} rows look like parts of split transactions. They're imported as separate rows." / "1 row looks like part of a split transaction. It's imported as a separate row." | YNAB-7.6 |
| YL8 | "{n} flags weren't recognized and were left out." / "1 flag wasn't recognized and was left out." Flags kept: "{n} flags were kept as tags." / "1 flag was kept as a tag." | YNAB-7.10 |
| YL9 | "{n} transfers between on-budget and off-budget accounts carry a spending category. Money out counts as spending and money in reduces it until you assign category types." / "1 transfer between an on-budget and an off-budget account carries a spending category. Money out counts as spending and money in reduces it until you assign category types." | YNAB-7.4, CLS-4.2 |
| YL10 | "Which accounts YNAB had closed isn't in the file. All {n} accounts are open." / "Which accounts YNAB had closed isn't in the file. The account is open." And: "{n} accounts have no starting balance row. Their balance is the sum of their rows." / "1 account has no starting balance row. Its balance is the sum of its rows." | YNAB-4.4, YNAB-7.2 |
| YL11 | "{n} categories are shown as visible because YNAB's hidden state isn't in the file." / "1 category is shown as visible because YNAB's hidden state isn't in the file." | YNAB-5.3 |
| YL12 | "{n} categories weren't in the plan file and were created from your rows." / "1 category wasn't in the plan file and was created from your rows." | YNAB-5.1 |
| YL13 | "{n} month figures don't match YNAB's Activity or Available column." / "1 month figure doesn't match YNAB's Activity or Available column." With the list of YNAB-8.4 | YNAB-8 |
| YL14 | "{n} starting rows had a category other than Ready to Assign. The category was replaced: Starting Balances in an on-budget account, none in an off-budget account." / "1 starting row had a category other than Ready to Assign. The category was replaced: Starting Balances in an on-budget account, none in an off-budget account." | YNAB-7.2 |
| YL15 | "{n} rows had a cleared value that wasn't recognized. They're imported as uncleared." / "1 row had a cleared value that wasn't recognized. It's imported as uncleared." | YNAB-7.9 |
| YL16 | "{n} rows came over as reconciled." / "1 row came over as reconciled." Information only. | YNAB-7.9 |
| YL17 | "{n} rows in off-budget accounts had a category in the file. The category was left off." / "1 row in an off-budget account had a category in the file. The category was left off." Starting rows are not counted (YL14 counts them). | YNAB-7.1 |
| YL18 | "{n} categories have no assigned money and no rows. You can hide them on the category step." / "1 category has no assigned money and no rows. You can hide it on the category step." | YNAB-5.3 |
| YL19 | "{n} rows enter an account and will reduce spending in {Category}. Choose an income category if this is income." / "1 row enters an account and will reduce spending in {Category}. Choose an income category if this is income." One line per category. Counts the positive records, not starting rows and without a transfer marker, in each listed category that stays an expense category after the user's answer, whether the answer was "None of these is income" or a pick of another category (YNAB-5.2). It is the YNAB form of CL16 in csv-import.md (CSV-7.3), and is shown only when the step asked the question. | YNAB-5.2 |
| YL20 | "{n} plan records couldn't be read and were left out." / "1 plan record couldn't be read and was left out." Counts plan records refused by YNAB-2.6, YNAB-3.3 and YNAB-3.6. Register records are in L1, and the RTA plan record skipped by YNAB-5.1 is in neither. | YNAB-2.6, YNAB-3.3, YNAB-3.6 |

**The plan summary** is the first block of the review, in this order, one line each, a line with a count of 0 omitted except the first. It follows the shape of CSV-12's summary, without its "imported before" and "match entries you made" lines, because a YNAB import always creates a new budget (YNAB-9.1).
- "{n} rows in the register file." / "1 row in the register file." (`R` of YNAB-8.3)
- "{n} rows will be imported." / "1 row will be imported." (`I`)
- "{n} accounts will be created." / "1 account will be created."
- "{n} categories will be created." / "1 category will be created."
- "Money in {amount}, money out {amount}." for the rows that will be imported, formatted in the budget's currency, each amount at 2 implied decimals.
- then the loss lines of the table above, then the IMP-8.4 warnings.

## YNAB-11 Worked examples: import (tests, amounts in cents)

- **YNAB-E1 Rollover, credit overspending and a card payment for two statements (closes).** CHK and VISA are on budget. Categories Groceries and Dining.
  - **Register (dates 2026):**
    - 01-01 CHK `Employer`, RTA, `+300000`.
    - 01-10 VISA `Grocer`, Groceries, `-45000`.
    - 01-15 VISA `Diner`, Dining, `-2500`.
    - 02-01 CHK `Employer`, RTA, `+300000`.
    - 02-03 CHK `Grocer`, Groceries, `-38000`.
    - 02-05 CHK `Diner`, Dining, `-1000`.
    - 02-07 CHK `Transfer : VISA`, category `VISA` (the payment category), `-47500`, and VISA `Transfer : CHK`, `+47500`.
  - **Plan (Assigned, Activity, Available):**
    - Jan Groceries 40000, -45000, -5000. Jan Dining 10000, -2500, 7500.
    - Feb Groceries 40000, -38000, 2000. Feb Dining 0, -1000, 6500.
    - Category `VISA`: Jan Activity +42500, Available 42500 (YNAB's description of funded purchases, not used by any check). Feb Assigned 5000, Activity -47500, Available 0.
  - **Payment category.** `VISA` equals the account VISA's name, has 1 register record, and that record is a transfer leg naming VISA: **T holds**, not imported (YNAB-5.4). The checking leg's category is cleared (YL4 counts 1). The pair is both-on-budget, CLS-4 row 4.
  - **Cells.** Jan Groceries 40000, Jan Dining 10000, Feb Groceries 40000, all `carryover` false. The `VISA` Assigned of 5000 goes to the review list (YL3 reads "1 card payment category wasn't imported. $50.00 was assigned to it in 1 month.").
  - **Veritas Available.** Jan Groceries `40000 - 45000 = -5000`, Dining `10000 - 2500 = 7500`. Feb Groceries `40000 - 38000 + max(0, -5000) = 2000`, Dining `0 - 1000 + 7500 = 6500`. Both equal YNAB's, so YNAB-8.2 finds nothing. YNAB-8.1: Jan Groceries Activity -45000 equals the row. YL5 reads "1 category month was overspent. ..."
  - **To Budget by Actual's math.** Jan `300000 - (40000 + 10000) = 250000`. Feb `250000 + (-5000) + 300000 - 40000 = 505000`. YNAB's Ready to Assign, rebuilt from the file as inflows minus every Assigned including the card category's: `600000 - (50000 + 40000 + 5000) = 505000`. They are equal because the 5000 the user assigned to the card category covered the credit overspending of 5000 exactly (YNAB-6.5).
  - **Balances.** CHK `300000 + 300000 - 38000 - 1000 - 47500 = 513500`. VISA `-45000 - 2500 + 47500 = 0`. The payment settled two category purchases, 45000 and 2500, with one transfer. Identity: To Budget 505000 + Groceries 2000 + Dining 6500 = **513500** = the sum of the on-budget balances.
  - **If the user had not assigned the 5000** (`VISA` Feb Assigned 0): YNAB's Ready to Assign is `600000 - (50000 + 40000) = 510000` and Veritas's is 505000, so Veritas is `510000 - 505000 = 5000` lower. The card's balance is 0 after the payment. The 5000 is the credit overspending of Jan Groceries, and the cash free after it is `513500 - 8500 = 505000` (8500 is the two Available figures, `2000 + 6500`). YNAB shows the overspending only as an alert on the card's category. YL5 is the line that says so.
- **YNAB-E2 Starting balances.** CHK starting row `+100000` (category RTA), VISA starting row `-20000` (no category, and the user assigned 20000 to the card's payment category in YNAB), SAV tracking starting row `+500000` (no category). The user typed CHK and VISA as on budget and SAV as off budget.
  - All three are flagged (YNAB-7.2). CHK and VISA are filed under Starting Balances, SAV has no category.
  - To Budget in the first month: `100000 - 20000 = 80000`, equal to YNAB's `100000 - 20000` (the 20000 Assigned to the card category). `income_total` is 0 (CLS-4 row 2).
  - Opening equity `100000 - 20000 + 500000 = 580000` = net worth.
  - Under the file-as-given alternative (YNAB-D2 B) the VISA row has no category, To Budget is 100000, `100000 - 80000 = 20000` higher, and the card category's Assigned of 20000 sits only in the review list.
- **YNAB-E3 Transfers.**
  - **(a) One on budget, one off budget.** 03-01 CHK `Transfer : BRK`, category `Long-term`, `-50000`, and BRK `Transfer : CHK`, `+50000`, no category, same date: paired. CHK is on budget and BRK off budget, so CHK keeps `Long-term` (IMP-12.2) and BRK has none. CLS-4 row 8: `expense` of 50000, flagged for review, and YL9 reads "1 transfer between an on-budget and an off-budget account carries a spending category. Money out counts as spending and money in reduces it until you assign category types." Net worth does not move: `-50000 + 50000 = 0` (CHK -50000, BRK +50000). `Long-term` Activity -50000 equals the plan's.
  - **(b) Two on-budget legs on different dates.** 03-04 CHK `Transfer : SAV` `-10000`, 03-05 SAV `Transfer : CHK` `+10000`, both on budget, different dates: not paired (YL6 counts 2). Each is an uncategorized row (CLS-4 row 15).
    - If both are in March, `expense_total` is `+10000 - 10000 = 0`.
    - If the dates are 03-31 and 04-01, March shows +10000 and April -10000 until the user links them.
    - The pair is offered after the import (1 day apart, each with exactly one partner) and, once linked, both are row 4.
- **YNAB-E4 A split as separate rows.** CHK 01-10: `Costco`, Groceries, memo `Split (1/2) bulk`, `-7000`; `Costco`, Household, memo `Split (2/2) `, `-3000`. Two ordinary rows, notes `Split (1/2) bulk` and `Split (2/2)`. YL7 reads "2 rows look like parts of split transactions. They're imported as separate rows." Groceries Activity -7000 and Household -3000 close with the plan. CHK moves by `-7000 - 3000 = -10000`, the bank's single line.
- **YNAB-E5 Memo, flag and cleared.** Memo `Dinner #trip`, flag `Red`, cleared `Reconciled`: notes `Dinner #trip #flag-red`, cleared true, reconciled true (YL16 counts 1). Flag `Pink`: no tag, YL8 counts 1. Cleared `X`: uncleared, YL15 counts 1. Empty memo with flag `Blue`: notes `#flag-blue`.
- **YNAB-E6 Amounts, symbols, marks, dates, delimiter.**
  - **TSV, budget mark `,` (`DotComma`), symbol `€` everywhere:** `€144,36` is `14436`, `-€197,44` is `-19744`, `€-197,44` is `-19744`, `1.234,56` is `123456`. Outflow `0,00` and Inflow `12,50` is `+1250`. Both columns `3,00` is a refused row.
  - **Symbol position:** `kr 30,00` and `30,00 kr` are both `3000`, symbol `kr`.
  - **Mixed symbols:** `€` and `kr` in one file refuse the whole file with the message of YNAB-3.1, and there is no confirmation.
  - **Symbol against the budget:** a USD budget and a file whose symbol is `€`: the plan blocks until the user confirms the IMP-8.3 sentence. A CAD budget (symbol `CA$`) and a cell `CA$12.50` is `1250` with no confirmation. A budget with no currency code and a cell `$12.50`: `1250`, no block.
  - **Style table:** under `ApostropheDot`, `1'234.56` is `123456` and `1,234.56` is a refused row. Under `CommaDotIn`, `1,00,000.33` is `10000033` and `100,000.33` is a refused row (the grouping is not Indian).
  - **Delimiter cross-check:** a comma-delimited file for a budget whose mark is `,` blocks (YNAB-3.1).
  - **Yen:** a yen budget and `¥1500` is `150000`.
  - **Dates:** `02.07.2019`, `11.03.2020`, `25.12.2020`: `25` rules out month-first, so day-first is the only fit and is pre-selected (CSV-4.2). With only the first two dates, both orders fit, and the import is blocked until the user chooses.
- **YNAB-E7 A refund across a month end.** Dining Jan Assigned 10000, a purchase 01-28 `-10000`, Available 0. Feb Assigned 0, a refund 02-03 `+10000` in Dining: Feb Activity `+10000`, Available `0 + 0 + 10000 = 10000`, both YNAB's and Veritas's. Feb `expense_total` is -10000 (CLS-6, a refund is negative expense, never income).
- **YNAB-E8 A zero-history category.** "Old Gym" appears in every plan month with 0, 0, 0 and in no register row. It is created, visible, in its group. YL18 counts it and it is in the hide list, unticked. History is not dropped.
- **YNAB-E9 A later bank file.** The YNAB row VISA `-45000` on 01-10 has no `import_source`. A bank OFX row `-45000` on 01-11 with its own `FITID` is a candidate (1 day, same amount): "matches your entry", default Leave out. Balance stays `-45000`. Had the YNAB row an `import_source`, the OFX row would be added and VISA would read `-45000 - 45000 = -90000`.
- **YNAB-E10 Account evidence.** BRK is the counterpart of the pair in E3 (a) where exactly one leg has a category: the line reads "Looks like an off-budget account." and sets nothing. VISA's name equals a payment category that passes T: proposal Credit card. SAV, whose pair in E3 (b) has no category on either leg, has no evidence and is chosen by the user. "Accept suggested" sets VISA to Credit card and nothing else. BRK stays unset until the user picks one of the off-budget labels.
- **YNAB-E11 Name checks and the payment category's edge cases.**
  - A group "Bills" and a group "bills": the step blocks until one is renamed (YNAB-5.5).
  - **A source group clashing with the created Income group.** The file has an RTA record, so the Income group is created, and it also has a source group `income` with the category `Salary`. The step blocks and asks for a rename of one of the two. The two groups are never merged, and `Salary` stays an expense category in its own group, so none of its records becomes income.
  - **An edited created name.** The user edits the created group's name from `Income` to `Earnings`, and the file has a source group `earnings`. The step blocks again, as soon as the edit is made, until one of the two is renamed.
  - **A picked category named like a created one.** No RTA record exists, the user picks the source category `Starting Balances`, and it would sit in the Income group next to the always-created `Starting Balances`. The step blocks for a rename.
  - **A group that is not created does not clash.** A source group `Income` whose only category is the picked income category has no category left (the pick moves into the created Income group), so it is not created and the step does not block.
  - A category named "Visa" in group "Bills" with a register row that is an ordinary purchase: only (1) of T holds, so it is a proposal, not selected.
  - The card's own leg: in E1, suppose VISA's leg `Transfer : CHK`, `+47500`, also carries category `VISA`. Condition 3 fails for that record (its payee names CHK, not VISA), so `VISA` is a proposal, not selected, and the user decides.
  - Group evidence: a category `Platinum` in group `Credit Card Payments`, with no account named `Platinum`, is offered as a proposal and is not selected. A category `VISA` in that group that passes T is selected by T, exactly as without the group.
- **YNAB-E12 Categorized rows in an account typed off budget.** March plan: Groceries Assigned 6000, Activity -5000, Available 1000 (first month, nothing rolls in). Rows: CHK 03-02 `Grocer`, Groceries, `-2000`. TRK 03-09 `Grocer`, Groceries, `-3000`. The user types CHK on budget and TRK off budget.
  - TRK's row has no category after the import (YNAB-7.1) and YL17 reads "1 row in an off-budget account had a category in the file. The category was left off." It is CLS-4 row 11 and moves TRK's balance by -3000 only.
  - YNAB-8.1: sum of stored Groceries rows for March is -2000. YNAB's Activity is -5000. Difference, Veritas minus YNAB, `-2000 - (-5000) = 3000`.
  - YNAB-8.2: Veritas Available is `6000 - 2000 = 4000`. YNAB's is 1000. Difference `4000 - 1000 = 3000`.
  - **Starting row.** If TRK also has a starting row `+100000` with category `Misc`, TRK is off budget, so it has no category (YNAB-7.2). YL14 counts 1 and YL17 is unchanged at 1, because starting rows are never counted by YL17. TRK's balance is `100000 - 3000 = 97000`.
  - YL13 reads "2 month figures don't match YNAB's Activity or Available column." The user can go back and type TRK on budget, and both findings close: Activity `-2000 - 3000 = -5000`, Available `6000 - 5000 = 1000`.
- **YNAB-E13 A chosen income category.** The file has no RTA record. Source category `Paycheck` in group `Earnings`, a CHK row 01-01 `Employer`, `Paycheck`, `+300000`. Plan Jan: Groceries Assigned 250000, Activity 0, Available 250000.
  - The step blocks and the user picks `Paycheck`. It is created as an income category inside the Income group, next to Starting Balances. No category named Income is created.
  - Jan To Budget `300000 - 250000 = 50000`.
  - Had `Paycheck` stayed in a second income group `Earnings`, the budget sheet would count 0 of it toward total income, and Jan To Budget would be `0 - 250000 = -250000`, which is `50000 - (-250000) = 300000` wrong.
- **YNAB-E14 No income category in the file (YNAB-5.2, YNAB-D11).** No record anywhere has the RTA category. CHK has two positive records, none a starting row, neither with a transfer marker: 01-05 `Employer`, category `Side jobs` in group `Earnings`, `+30000`, and 01-06 `Gift`, empty category, `+5000`. Only the first carries a source category, so the step blocks and lists `Side jobs`.
  - **(a) The user picks "None of these is income".** `Side jobs` is created in group `Earnings` as an expense category. The `Employer` row is CLS-4 row 13, `expense`, with a positive amount. YL19 reads "1 row enters an account and will reduce spending in Side jobs. Choose an income category if this is income." January `expense_total` from that row is `-30000` (CLS-6) and `income_total` is 0. The `Gift` row is CLS-4 row 15 (`expense`, `needs_review`), so `expense_total` is `-30000 - 5000 = -35000`.
  - **(b) The user picks `Side jobs`.** It is created in the Income group (YNAB-5.2) and the `Employer` row is CLS-4 row 12, `income` of 30000. YL19 does not appear, because it was the only listed category. `income_total` is 30000. `expense_total` comes only from `Gift`: `-5000`.
  - **(c) Only the `Gift` record exists.** No positive record carries a source category, so there is nothing to pick and the step does not block. `Gift` is an ordinary uncategorized row, `expense_total` `-5000`, and CHK's balance is `+5000`.
  - **(d) Two listed categories, one picked.** The file has no RTA record. CHK has 01-05 `Employer`, category `Paycheck`, `+200000`, and 01-06 `Client`, category `Side jobs`, `+30000`, both positive, neither a starting row nor a transfer. The step lists both. The user picks `Paycheck`. `Paycheck` is created in the Income group and its record is CLS-4 row 12, so `income_total` is 200000. `Side jobs` stays an expense category, its record is CLS-4 row 13, so `expense_total` is `-30000`, and YL19 reads "1 row enters an account and will reduce spending in Side jobs. Choose an income category if this is income." CHK's balance is `200000 + 30000 = 230000`.
  - In every case CHK's balance is the sum of its rows: `30000 + 5000 = 35000` in (a) and (b), `5000` in (c), `230000` in (d).
- **YNAB-E15 Refused records in both files (YNAB-8.3).** The register file has 5 records after the header, one of them blank. Of the other 4, one has both Outflow and Inflow non-zero and is refused (L1 counts 1), and 3 are imported. `R = 4`, `I = 3`, `F = 1`, and `4 = 3 + 1`. The plan file has one record whose Assigned reads `abc`. It is refused and YL20 reads "1 plan record couldn't be read and was left out." It is not in `R`, `I` or `F`, so the identity still holds. A plan record whose width is wrong is counted in YL20 too, so YL20 would read 2 and `R = I + F` would be unchanged.

## YNAB-12 Test notes: import

- Fixtures: `fixtures/synthetic/providers/ynab/`, hand-written from the formats above with made-up numbers: a TSV and a CSV pair, with and without a BOM, a plan-less register, a zip, a YNAB 4 register (refused), a file with each date order, every header variant (`Assigned` and `Budgeted`), `Transfer :`, `Transfer:`, `Payment :`, `Payment:`, a split in the `Split (i/n)` form, every cleared spelling, every flag color and an unknown one, emoji names, a hostile zip (too many entries, an oversized entry, a name with `../`) and a hostile CSV. `cargo fuzz` covers the reader (D86). Hostile input returns a typed error and never panics (R-REL-7). Nothing under `fixtures/private/` is read.
- Each unverified header, marker, memo form, month label, cleared spelling and flag text has a test that names its source and the date (D86, test strategy). The text `Inflow: Ready to Assign` is one of them.
- A test asserts the YNAB-8.3 row-count identity (YNAB-E15 has refused records in both files, and a register-only fixture with a refused register record also holds), YNAB-E1's closures (Available, To Budget 505000, balances 513500) and the YNAB-E12 findings. A test checks that no category called `VISA` exists after YNAB-E1, that `carryover` is false on every cell, and that no row has `import_source` (YNAB-9.3).
- A test for each case of YNAB-3.1: symbol position, mixed symbols (file refused), symbol against the budget (block and no block), the no-code budget, and every row of the `NumberStyle` table with one accepted and one refused cell.
- A test that the YNAB import never writes a `savings` or `debt_principal` kind, a `tags` row or a balancing row, and that renaming a category in the file changes nothing in classification (CLS-3.4, MIG-1.7).
- A test that the account step's "Accept suggested" writes only Credit card proposals (YNAB-E10).
- **Code requirements, collected for the import:** a multi-file `ImportInput` or a zip-reading provider (YNAB-2.2); `ProviderId` `ynab`; `PlanContent::Budget` to carry staged accounts, groups, categories, cells, the review lists, the checks and the loss lines, since today it carries only `BudgetData` and an origin (`plan.rs`); the CSV-4.9 explicit-mark entry point (`parse_csv_amount`) extended with the `NumberStyle` table and the symbol grammar of YNAB-3.1; and a contract bump (`contract` label) for the FFI request that carries the account, category and transfer choices.

## XPR-1 Rules every export shares (YNAB-compatible CSV and OFX)

- **XPR-1.1** **No network, no environment.** An exporter reads the `BudgetData`, the scope (accounts, start date, end date), the options, **one clock input** and, for the YNAB zip only, the plan figures of YEX-2.1 that the core passes in (YEX-D2, option A). The clock input is an instant, in UTC to the whole second, so a test can fix it. `DTSERVER` is written from it as `YYYYMMDDHHMMSS[0:GMT]`, and "the clock input's date" in OEX-2.4 is its UTC date. It reads no file, no path, no environment variable, no user name or host name, and calls no network. Providers never touch the filesystem (D86 section 1): the app writes the bytes where the user chose. Nothing is written about the tool, its version or the machine. A test fails if the crate gains an HTTP client dependency, and a test searches every output for the home directory, the machine name and the text `fixtures/private`.
- **XPR-1.2** **Fixtures and private data.** Tests build their budgets from `fixtures/synthetic/` and made-up rows. Nothing under `fixtures/private/` is read by a test, an example or an agent. An export contains only what the user's scope selects from their own budget.
- **XPR-1.3** **History is sacred.** Every live row of an exported account is written, whether its category is hidden or archived or its account is closed (EXP-2.1). Tombstoned rows are not part of the books and are left out. An account the scope leaves out is not written.
- **XPR-1.4** **Rows.** One row per live, non-child transaction, sorted by date then id (as the plain CSV export does).
  - **A split is its parent's total as one row.** Children are not written, so each file sums to the account's balance and matches a bank line (EXP-2.4's double count cannot occur).
  - **Starting-balance rows, reconciliation adjustments (CLS-5) and derived valuation rows (VAL-11)** are written as ordinary rows, because neither format can carry the flag. The README and XL4, XL10 and XL11 say so.
  - **A transfer leg** is one row in its own account, with the other account named in the payee as `Transfer to {account}` for a negative leg and `Transfer from {account}` for a positive one (XPR-D1). The payee text is an ordinary string and YNAB or any importer treats it as one. The link is lost (XL3).
  - **What the loss means in YNAB.** YNAB's help says a transfer between two budget accounts needs no category and a transfer between a budget account and a tracking account does (support.ynab.com "Transfer Transactions", primary). A plain outflow row in a budget account therefore needs a category in YNAB, which makes it spending there. An uncategorized inflow row in a budget account may be filed as income (Ready to Assign). YNAB's file-import page does not say which (unverified). The result of importing both legs untouched may be spending and income that never happened. XL3 says the link is lost. In the YNAB zip, XL12 and the README add the consequence in one plain line and tell the user to turn each pair into a transfer in YNAB, or to leave one account's rows out (YEX-D5).
- **XPR-1.5** **Sign and amount text.** Amounts are written from the stored integer by integer arithmetic with exactly 2 decimals, `.` as the mark, no thousands mark, no symbol, in every currency (EXP-1.1, CLS-12.15). Zero is `0.00`, never `-0.00`. A yen row stored `150050` is `1500.50`. Nothing rounds.
- **XPR-1.6** **Identity.** For each file, `balance_before` plus the sum of the signed amounts of its rows equals the account's balance as of the end date `E` (EXP-3, OEX-2.4). `balance_before` is 0 when the scope has no start date, and otherwise the sum of the rows dated before the start date. The exporter reports a failure and writes no plug row. A test fails on 1 cent.
- **XPR-1.7** **File names** are built from the account name.
  - **Cleaning.** Path separators, control characters and leading dots are removed, and leading and trailing spaces are trimmed. A name that is empty after cleaning (an account named `..`) becomes `Account`.
  - **Length.** At most 80 Unicode scalar values before the extension, suffix included. A name that needs a collision suffix is cut first so that the stem plus the suffix is at most 80: for ` 2` the stem is cut to 78, and for ` 10` to 77.
  - **Collisions** are compared ignoring case (macOS and most unzip tools do), after cleaning and cutting. The second file gets ` 2` added before the extension, the third ` 3`, and so on.
  - **Extension** is `.csv` or `.ofx`.

## YEX-1 The zip and the account files

- **YEX-1.1** **What is written.** A zip, `veritas-ynab.zip`, holding `Accounts/{account}.csv` for each exported account, `Veritas Plan.csv` (YEX-2.1) and `README.txt`. Whether the plan file is built is the build-time choice YEX-D2: under option A it is in the zip, and under option B it is not written, and then XL9, the YEX-2.1 test and the plan round trip in XPR-4 are also removed. D86 chose this because YNAB's own file import reads Date, Payee, Memo, Outflow and Inflow from one account's file and cannot take categories, splits or budgets (support.ynab.com "File-Based Import", primary). The zip is not meant to be read back by YNAB-2. Only `Veritas Plan.csv` is, as a loose file (the round trip in XPR-4 pairs it with a hand-written synthetic register).
- **YEX-1.2** **The account files.** Header exactly `Date,Payee,Memo,Outflow,Inflow`, comma delimiter, UTF-8 without a byte order mark, RFC 4180 quoting, LF line ends, one record per row. YNAB matches columns by a dropdown and does not require header names (primary), and the five names are the ones it lists. A file with no rows still has the header.
- **YEX-1.3** **Date** is `YYYY-MM-DD`, civil, no time zone. YNAB's help does not state the formats it accepts (primary silent); one converter guide recommends ISO (unverified). ISO is the one order that cannot be misread.
- **YEX-1.4** **Outflow and Inflow** hold magnitudes.
  - A negative row writes `Outflow` = the magnitude and an empty `Inflow`. A positive row writes `Inflow` and an empty `Outflow`. A zero row writes `Outflow` `0.00` and an empty `Inflow`. Neither column ever has a sign.
  - YNAB reads positive and negative from one column too, and a swap option exists for reversed files (primary), so the user can fix a wrong direction in YNAB.
  - A budget in a comma-decimal currency still gets `.`. YNAB's reading of a `.` mark for such a plan is unverified, and the README says to import into a plan whose number format uses a period (YEX-D4).
- **YEX-1.5** **Memo** is the transaction's notes, unchanged, including any `#tag` text. No Veritas-only field is written. Flags and cleared state cannot be carried (XL1).
- **YEX-1.6** **Text guard.** A payee or memo that starts with `=`, `+`, `-`, `@`, a tab or a carriage return is written with one leading apostrophe, as `csv_export.rs` does (`cell`), so a spreadsheet cannot run it. Amounts never get one. XL5 counts the cells changed (YEX-D1).

## YEX-2 The plan reference file and the README

- **YEX-2.1** **`Veritas Plan.csv`.** Columns `Month`, `Category Group/Category`, `Category Group`, `Category`, `Assigned`, `Activity`, `Available`, then Veritas additions `Hidden` and `Archived`.
  - **Month** is `Mon YYYY` with English names, the layout YNAB-3.6 reads. The file name ends in `Plan.csv`, so YNAB-2.1 matches it, and its headers fit the plan signature of YNAB-2.4 (the two added columns are listed under YL2).
  - **Records.** One record per category and month where any of the three figures is not zero, for **every category in a non-income group** (`is_income = 0`), whatever its kind (`expense`, `savings` or `debt_principal`, CLS-3). Savings and debt-principal envelopes are in the file.
  - **Figures** are the Budget screen's, taken from the core's budget-month read and passed in, never recomputed by the exporter (CLS-7: one place decides).
  - **Hidden and archived** categories are included, and their columns say so. Income categories and To Budget are not in it (XL9).
  - YNAB cannot import it, and the README says so.
- **YEX-2.2** **README wording** follows EXP-4: it defines columns and does not interpret them. It adds the facts a user needs.
  - The budget's currency, and that amounts have 2 decimals.
  - Which row is each account's opening balance (by date and payee text, if any is flagged).
  - Per file, the row count and the net total (`sum of Inflow - sum of Outflow`), so the user can check the result in YNAB.
  - The line of XL12 (what an unlinked transfer row may become in YNAB, and what to do about it).
  - The list of YEX-2.3.
  - It never says a row is spending, income or deductible.
- **YEX-2.3** **What YNAB does with the file** (support.ynab.com "File-Based Import", primary), for the README. The README says these things in a single plain list and does not promise any of them.
  - Imported rows are matched with manual entries when "the amounts are exactly the same and the dates are within ten days".
  - Rows dated more than three days before the most recent reconciled transaction are left out on iOS, and on the web are not imported unless the user ticks the option to include older ones.
  - YNAB does not recommend importing transactions more than one year old.
  - YNAB "will automatically skip imported transactions with the exact same date and amount to avoid duplicates". Two identical purchases on one day are the case a user will hit. The page's rule is about transactions already imported, and it does not say whether it applies inside one file, so the README says the second purchase may be left out.
  - A deleted import cannot come back.

## OEX-1 The file, the statement and the account

- **OEX-1.1** **Version** (OEX-D4). OFX 2.2, the XML form (D86; OFX 2.2 specification, read from the PDF on 2026-12-07).
  - The file is the XML declaration `<?xml version="1.0" encoding="UTF-8" standalone="no"?>`, then `<?OFX OFXHEADER="200" VERSION="220" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>` (all five attributes are required, and `NONE` is the value for one that is not used, section 2.2), then one `OFX` element (a file holds one).
  - No QFX and no `INTU.BID` (D86 decision 5). The spec limits characters to US-ASCII and UTF-8 (section 2.8.3).
  - Apps that read only the older SGML form (`OFXHEADER:100`) may refuse the file. This is unverified for any named app.
- **OEX-1.2** **Required elements.** From the 2.2 specification's own convention, where required elements are set in bold (section 1.5, the bold was read from the PDF's font data). An exporter writes every required element and only the optional ones listed here and in OEX-2.1.

  | Aggregate | Required | Optional, and what Veritas does |
  |---|---|---|
  | `SONRS` | `STATUS` (`CODE` 0, `SEVERITY` INFO), `DTSERVER`, `LANGUAGE` | `FI` not written, `USERKEY` and the rest not written |
  | `STMTTRNRS` / `CCSTMTTRNRS` | `TRNUID`, `STATUS` | `CLTCOOKIE` not written |
  | `STMTRS` / `CCSTMTRS` | `CURDEF`, `BANKACCTFROM` / `CCACCTFROM`, `LEDGERBAL` | `BANKTRANLIST` written when there are rows; `BANKTRANLISTP`, `AVAILBAL`, `BALLIST`, `MKTGINFO` never written, and for a card `CASHADVBALAMT`, the `INTRATE...` elements and `REWARDINFO` never written |
  | `BANKACCTFROM` | `BANKID` (A-9), `ACCTID` (A-22), `ACCTTYPE` | `BRANCHID`, `ACCTKEY` not written |
  | `CCACCTFROM` | `ACCTID` | `ACCTKEY` not written |
  | `BANKTRANLIST` | `DTSTART`, `DTEND` | |
  | `STMTTRN` | `TRNTYPE`, `DTPOSTED`, `TRNAMT`, `FITID` | `NAME` (A-32), `EXTDNAME` (A-100), `MEMO` (A-255) written when present; `DTUSER`, `DTAVAIL`, `CHECKNUM`, `REFNUM`, `SIC`, `PAYEE`, `CURRENCY` never written |
  | `LEDGERBAL` | `BALAMT`, `DTASOF` | |

  `TRNUID` is `0` (any string). `LANGUAGE` is `ENG`. `DTSERVER` is the clock input of XPR-1.1, written as an instant in GMT (`YYYYMMDDHHMMSS[0:GMT]`, with no noon rule).
- **OEX-1.3** **Which statement, and which wrappers.** The element names and their order below are from the 2.2 specification, and a test names each section.
  - **A credit card** (label `credit_card`, ST-11.10.1) is a `CCSTMTRS` with `CCACCTFROM`. It sits in `CCSTMTTRNRS` inside `CREDITCARDMSGSRSV1` (section 11.4.3.2 says it "must appear within a `CCSTMTTRNRS` transaction wrapper", and 11.13.1.2.2 lists the credit card response message set). It does not go in `BANKMSGSRSV1` or `STMTTRNRS`.
  - **Every other account** is a `STMTRS` with `BANKACCTFROM`, in `STMTTRNRS` inside `BANKMSGSRSV1` (sections 11.4.2.2 and 11.13.1.1.2).
  - **Order inside the statement,** for both kinds: `CURDEF`, the account-from aggregate, `BANKTRANLIST`, `LEDGERBAL`. A card's list is also named `BANKTRANLIST` (section 11.4.3.2). Inside the wrapper, `TRNUID` then `STATUS` then the statement.
  - **Order inside `STMTTRN`** (section 11.4.4.1): `TRNTYPE`, `DTPOSTED`, `TRNAMT`, `FITID`, `NAME`, `EXTDNAME`, `MEMO`. The specification places `EXTDNAME` after the payee options and before the account-to options and `MEMO`, so `EXTDNAME` is after `NAME` and before `MEMO`.
  - **`ACCTTYPE`** is `SAVINGS` for `savings`, `CREDITLINE` for `line_of_credit`, and `CHECKING` for every other label or no label. It is only a routing label for the receiving app and decides no number. The account's side and budget flag are not exported.
  - Loans, houses, brokerage and other off-budget accounts are exportable by this mapping, with the same row rules (XPR-1.4). The OFX export of an account can be refused only by OEX-3.1.
- **OEX-1.4** **Account identity without a real bank** (OEX-D1).
  - `BANKID` is the fixed text `VERITAS`. `ACCTID` is `VA` followed by the first 20 lowercase hexadecimal characters of the SHA-256 of the account's id, 22 characters, so it fits A-22 and is the same in every export of that account. The real account number is never held, so none is written.
  - No identity is invented. No `FI`, `ORG`, `FID`, user id or app id is written.
  - **Code requirement:** the digest needs SHA-256, which `veritas-providers` does not have. The only implementation in the repo is the hand-written `sha256` in `crates/veritas-session/src/migration/fingerprint.rs:134`, with published test vectors, and providers cannot depend on the session crate. Move it into a crate `veritas-providers` can use (for example `veritas-domain`, which it already depends on), keep its tests, and add no dependency. This is not a decision.

## OEX-2 Rows, amounts, dates and balance

- **OEX-2.1** **Rows.** `TRNTYPE` is `CREDIT` for a positive amount, `DEBIT` for a negative one and `OTHER` for zero. The type does not change the effect on the balance (section 11.4.4.1: the effect is by the sign of `TRNAMT`), and IMP-2.2 gives `OTHER` no sign expectation.
  - **`FITID`** is the Veritas transaction id (D86), at most 255 characters (A-255), unique within the account and the same in every export of that row, so a re-import elsewhere dedupes (IMP-6.1).
  - **`NAME`** is the payee text, omitted if there is none. **`MEMO`** is the notes, omitted if empty. `CHECKNUM` is never written.
- **OEX-2.2** **Sign and amount.** `TRNAMT` is signed from the account's side: negative leaves the account, positive enters it. This is Veritas's own sign, so no flip. It is also the OFX rule (section 11.4.4: "a credit card payment is positive while a credit card purchase is negative", and amounts "should be signed on the basis of how the account is affected"). Text is XPR-1.5: `-45.99`, `1000.00`. The spec asks for no thousands punctuation and a decimal point or comma (section 3.2.9.1).
- **OEX-2.3** **Dates are written at noon GMT** as `YYYYMMDD120000[0:GMT]`: `DTPOSTED`, `DTSTART`, `DTEND` and `DTASOF` (OEX-D2).
  - A date with no time means 12:00 AM GMT (section 3.2.8.2), which an app that converts to its own zone moves to the previous day in the Americas, and the specification itself warns that zone errors lead to actions on a different date (section 3.2.8.4).
  - Noon GMT is the same civil day in every zone from UTC-12 to UTC+11:59. A zone of UTC+13 or UTC+14 reads the next day, which is the one residual risk.
  - Veritas reads these back as the first 8 digits (IMP-2.4).
- **OEX-2.4** **Ledger balance.** `LEDGERBAL` `BALAMT` is the account's balance as of the end date `E`: the sum of every live non-parent row dated on or before `E`, including rows before the start date (EXP-3).
  - `E` is the scope's end date, or, with none, the later of the latest row date of the account and the clock input's UTC date, so every live row, future-dated included, is in it (IMP-5.4). `DTASOF` is `E`.
  - A card that owes money has a negative balance, which is the OFX convention (section 3.2.9.2) and Veritas's own sign.
  - `DTSTART` is the scope's start date or the earliest row date, `DTEND` is `E`. With no rows, `BANKTRANLIST` is omitted.

## OEX-3 Currency, text and files

- **OEX-3.1** **Currency** (OEX-D3). `CURDEF` is the budget's currency code (ISO 4217 text). A budget with no currency code is refused with "Choose the budget's currency before exporting to OFX." It is never defaulted to USD. Amounts are written in that currency's major unit with 2 decimals (XPR-1.5).
- **OEX-3.2** **Text.** `&`, `<` and `>` are escaped as the XML predefined entities. A character XML 1.0 cannot hold (a control character other than tab, line feed and carriage return) is replaced by a space and counted (XL7).
  - **Lengths** count Unicode scalar values (Rust `char`), the way the specification counts characters and not bytes (section 1.5). They do not count grapheme clusters, because that needs a segmentation library and Veritas adds no dependency for it.
  - **Cut points.** `NAME` is cut to its first 32 scalar values. If the payee is longer, the full text, up to 100 scalar values, is written in `EXTDNAME`. `MEMO` is cut to 255 scalar values. Longer text is cut and counted (XL6).
  - **Known limit.** A cut can fall inside an emoji sequence or between a letter and its combining mark. The receiving app then shows the part before the cut. Nothing numeric is affected, and the full payee is in `EXTDNAME` up to 100 scalar values.
- **OEX-3.3** **Files.** One file per account. One account is a single `.ofx` file. More than one is a zip, `veritas-ofx.zip`, of `.ofx` files named by XPR-1.7. YNAB's help allows several OFX files at once (primary).
- **OEX-3.4** **What is lost** is XL2 to XL4, XL6, XL7, XL8, XL10 and XL11. Categories, splits (written as the parent's total), budgets, reconciled and cleared state, and transfer links cannot be carried.

## XPR-2 Export loss list

Counts, shown before the file is saved, and in the README of the YNAB zip. A line with a count of 0 is not shown. Every line that has a count has a plural and a singular form. XL1, XL8, XL9 and XL12 are fixed text. XL1, XL9 and XL12 apply to the YNAB zip, XL8 to OFX.

| Id | Line (plural / singular) | Source |
|---|---|---|
| XL1 | "Categories, splits, budgets, flags and cleared state can't go into YNAB by file. Only date, payee, memo and amount do." | YEX-1.1 |
| XL2 | "{n} split transactions are written as one row with their total." / "1 split transaction is written as one row with its total." | XPR-1.4 |
| XL3 | "{n} transfer rows are written as ordinary rows, with the other account in the payee. The link between them is lost." / "1 transfer row is written as an ordinary row, with the other account in the payee. The link is lost." | XPR-1.4 |
| XL4 | "{n} opening-balance rows are written as ordinary rows." / "1 opening-balance row is written as an ordinary row." | XPR-1.4 |
| XL5 | "{n} text cells began with = + - @, a tab or a carriage return and got a leading apostrophe." / "1 text cell began with = + - @, a tab or a carriage return and got a leading apostrophe." | YEX-1.6 |
| XL6 | "{n} payee names or notes were longer than OFX allows. They were shortened." / "1 payee name or note was longer than OFX allows. It was shortened." | OEX-3.2 |
| XL7 | "{n} characters that XML can't hold were replaced with a space." / "1 character that XML can't hold was replaced with a space." | OEX-3.2 |
| XL8 | "Categories, splits and budgets can't go into an OFX file. Reconciled and cleared state and transfer links can't either." | OEX-3.4 |
| XL9 | "The plan file has the categories of expense groups only, which means every group that isn't an income group. Income and To Budget aren't in it, and YNAB can't import it." | YEX-2.1 |
| XL10 | "{n} reconciliation rows are written as ordinary rows." / "1 reconciliation row is written as an ordinary row." | XPR-1.4 |
| XL11 | "{n} valuation rows are written as ordinary rows." / "1 valuation row is written as an ordinary row." | XPR-1.4 |
| XL12 | "YNAB asks for a category on an outflow in a budget account and may file an uncategorized inflow as income. In YNAB, turn each transfer pair into a transfer, or leave the rows out." Shown in the YNAB zip and its README when XL3 has a count. | XPR-1.4 |

## XPR-3 Worked examples: exports (tests, amounts in cents)

- **YEX-E1 The CSV for CHK.** Rows: 01-01 start `+100000` payee `Starting Balance`; 01-05 `-4599` payee `Grocer & Sons`, notes `bulk #food`; 01-15 `+300000` `Employer`; 01-20 split parent `-10000` `Costco` (children `-7000` Groceries and `-3000` Dining); 01-25 `-20000` transfer to SAV. File `Accounts/CHK.csv`:
  ```
  Date,Payee,Memo,Outflow,Inflow
  2026-01-01,Starting Balance,,,1000.00
  2026-01-05,Grocer & Sons,bulk #food,45.99,
  2026-01-15,Employer,,,3000.00
  2026-01-20,Costco,,100.00,
  2026-01-25,Transfer to SAV,,200.00,
  ```
  - **Identity.** Inflow total `100000 + 300000 = 400000`, outflow total `4599 + 10000 + 20000 = 34599`, net `400000 - 34599 = 365401`. The account's balance is `100000 - 4599 + 300000 - 10000 - 20000 = 365401`. They are equal, and with no start date `balance_before` is 0 (XPR-1.6).
  - **The children are not written.** Writing them as well would add `7000 + 3000 = 10000` of outflow, outflow `44599`, net `400000 - 44599 = 355401`, which is `365401 - 355401 = 10000` less than the account holds. That is the double count of the split.
  - **Counts.** A payee `=SUM(A1)` is written `'=SUM(A1)` and XL5 counts 1. XL2 counts 1 split, XL3 1 transfer row, XL4 1 opening row.
- **YEX-E2 Zero and yen.** A zero row: `Outflow` `0.00`, empty `Inflow`. A yen row stored `-150050`: `Outflow` `1500.50`.
- **YEX-E3 Unlinked transfer legs (XPR-1.4, YEX-D5).** CHK and SAV are both on budget and both in the export. On 01-25 CHK sends `20000` to SAV.
  - `Accounts/CHK.csv` has `2026-01-25,Transfer to SAV,,200.00,` and `Accounts/SAV.csv` has `2026-01-25,Transfer from CHK,,,200.00`. The two rows sum to `-20000 + 20000 = 0`, and each file closes against its own balance.
  - Imported into YNAB untouched, the outflow needs a category, say Groceries, so Groceries shows Activity of `-20000` that was never spent. The inflow may be filed as income, so Ready to Assign may rise by `20000`. The user's net money is unchanged (`-20000 + 20000 = 0`) while the envelopes and income are both wrong by 20000.
  - XL3 counts 2 rows for this pair, and XL12 and the README carry the consequence line.
  - Illustration only, because Ryan chose option A. Under YEX-D5 option B (omit both legs), the omitted legs would be added to the left side of XPR-1.6 and named in the README, and `Accounts/CHK.csv` of YEX-E1 loses the transfer row. Its rows are `400000` in and `4599 + 10000 = 14599` out, net `400000 - 14599 = 385401`. The omitted leg is `-20000`, and `385401 - 20000 = 365401` is the account's balance, so the README states the omitted leg and the identity still closes (XPR-1.6).
- **OEX-E1 OFX for CHK, to 2026-01-31.** Clock 2026-02-01 12:00:00 UTC. The file (account id text made up):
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
- **OEX-E2 A date range.** The same account with start 2026-01-15: rows listed are `+300000`, `-10000`, `-20000`, summing to `300000 - 10000 - 20000 = 270000`. `balance_before` is `100000 - 4599 = 95401`. `LEDGERBAL` is still `3654.01` (365401): `95401 + 270000 = 365401`. `DTSTART` is `20260115120000[0:GMT]`.
- **OEX-E3 A card (OEX-1.3).** VISA rows: 01-10 `-45000` `Grocer`, 01-15 `-2500` `Diner`, 01-20 `+30000` `Payment`. Clock 2026-02-01 12:00:00 UTC, end date 2026-01-31, account id text made up. The statement is a `CCSTMTRS` in `CCSTMTTRNRS` in `CREDITCARDMSGSRSV1`, with `CCACCTFROM` and its `ACCTID` only (22 characters):
  ```
  <?xml version="1.0" encoding="UTF-8" standalone="no"?>
  <?OFX OFXHEADER="200" VERSION="220" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
  <OFX><SIGNONMSGSRSV1><SONRS><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><DTSERVER>20260201120000[0:GMT]</DTSERVER><LANGUAGE>ENG</LANGUAGE></SONRS></SIGNONMSGSRSV1>
  <CREDITCARDMSGSRSV1><CCSTMTTRNRS><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS>
  <CCSTMTRS><CURDEF>USD</CURDEF>
  <CCACCTFROM><ACCTID>VA89abcdef0123456789ab</ACCTID></CCACCTFROM>
  <BANKTRANLIST><DTSTART>20260110120000[0:GMT]</DTSTART><DTEND>20260131120000[0:GMT]</DTEND>
  <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260110120000[0:GMT]</DTPOSTED><TRNAMT>-450.00</TRNAMT><FITID>c1</FITID><NAME>Grocer</NAME></STMTTRN>
  <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260115120000[0:GMT]</DTPOSTED><TRNAMT>-25.00</TRNAMT><FITID>c2</FITID><NAME>Diner</NAME></STMTTRN>
  <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260120120000[0:GMT]</DTPOSTED><TRNAMT>300.00</TRNAMT><FITID>c3</FITID><NAME>Payment</NAME></STMTTRN>
  </BANKTRANLIST>
  <LEDGERBAL><BALAMT>-175.00</BALAMT><DTASOF>20260131120000[0:GMT]</DTASOF></LEDGERBAL>
  </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>
  ```
  - **Balance.** `-45000 - 2500 + 30000 = -17500`, written `-175.00`: the card owes 175.00, negative as OFX and Veritas have it. The three amounts `-450.00`, `-25.00`, `300.00` are `-45000`, `-2500`, `30000` in cents.
  - **Types** are `DEBIT`, `DEBIT`, `CREDIT` by sign (OEX-2.1).
  - **Tests** name the sections they follow: 11.4.3.2 (`CCSTMTRS` inside `CCSTMTTRNRS`, element order), 11.13.1.2.2 (the credit card message set), and 11.4.4.1 (the order inside `STMTTRN`, with `EXTDNAME` after `NAME` and before `MEMO`).
- **OEX-E4 Text limits** (OEX-3.2). A payee of 40 scalar values: `NAME` is its first 32 and `EXTDNAME` the full 40, so nothing is lost and XL6 does not count it. A payee of 120 scalar values: `NAME` 32, `EXTDNAME` the first 100, XL6 counts 1. Notes of 300 scalar values: `MEMO` 255, XL6 counts 1. A payee with a form feed character: replaced by a space, XL7 counts 1. A payee whose 32nd scalar value is inside an emoji sequence is cut at 32 and counted, and the test pins the known limit.
- **OEX-E5 Zero and no currency.** A zero row: `OTHER`, `0.00`. A budget with no currency code: refused with the OEX-3.1 message. A date-only `2026-01-15` is written `20260115120000[0:GMT]` and read back as 2026-01-15 by IMP-2.4.
- **XPR-E1 File names** (XPR-1.7). Accounts `CHK`, `chk` and `Chk` in one export give `CHK.csv`, `chk 2.csv`, `Chk 3.csv`, because collisions ignore case. An account named `..` gives `Account.csv`. An account name of 85 characters gives a stem of 80 characters. If a second account has the same first 80 characters, its stem is cut to 78 and ` 2` is added, which is 80 again. For a tenth collision the stem is cut to 77 and ` 10` is added, which is 80.

## XPR-4 Test notes: exports

- Fixtures are built from `fixtures/synthetic/` and made-up rows (XPR-1.2).
- A test asserts the XPR-1.6 identity and the OEX-2.4 balance on every example, to the cent.
- **Round trips.**
  - YEX-E1's account file read by the Phase 3 bank CSV mapper (Outflow as debit, Inflow as credit, ISO dates) gives back the same signed amounts and dates.
  - `Veritas Plan.csv` read by the YNAB import (YNAB-2) as a loose file, paired with a hand-written synthetic register file in a USD (`CommaDot`) budget, gives back the same Assigned figures. The register file is not YEX's output, because YEX's account files use a different layout.
  - The OFX file read by the OFX importer gives back the same amounts, dates and `FITID`s. Payee text is not part of the claim, because `NAME` is cut at 32 scalar values (OEX-3.2) and IMP-3.7 reads only `NAME`.
  - A second export of the same budget has identical bytes except `DTSERVER`, when the test fixes the scope's end date. With no end date (OEX-2.4), `DTEND` and `DTASOF` also follow the clock input and are allowed to differ.
- A test for each XPR-1.1 claim: no network dependency, outputs free of the home directory and machine name, `fixtures/private` never opened.
- A test that `Veritas Plan.csv` has a record for a savings-kind and a debt-principal-kind category (YEX-2.1).
- A test that the SHA-256 in its new home keeps the published vectors of the old one (OEX-1.4).
- **Code requirements, collected for the exports:** a clock input and the plan figures supplied to the exporters (YEX-D2), since `ExportProvider::export` takes `&BudgetData` only; the export ids; and the SHA-256 move of OEX-1.4 (an existing function moved into a crate providers can use, no new dependency).

## YNAB-13 Decisions

**Decided by Ryan (2026-12-07): the recommendation in every row below.** YEX-D2 is A if the core can pass in the Budget screen's figures, and B otherwise. Ryan also chose YNAB-7.1's rule that rows in an account typed off budget lose their category, as Actual does. Each rejected option has its upside in one line, so the choice can be weighed. `YEX-D3` was renamed `XPR-D1` (it rules on the shared transfer-leg text of XPR-1.4, which the OFX export also uses), and the id `YEX-D3` is not reused.

| Id | Question | Options | Recommendation |
|---|---|---|---|
| YNAB-D1 | YNAB 4 files (YNAB-2.5) | A. Not in Phase 4, refused by name (D86's table lists only the current export). B. Add a reader later, with its own 13-column layout. Upside of B: reaches people who still hold YNAB 4 files | A. D86 does not list it and its layout is documented only by third parties. Add it when a real file is in hand |
| YNAB-D2 | An on-budget account's starting row with no RTA category, such as a card that opens with debt (YNAB-7.2) | A. File it under Starting Balances, as Actual does for a new account, so To Budget drops by the debt (specified). B. Keep the file's category (none), To Budget stays higher. Upside of B: the row keeps exactly what the file says, with no category the file did not carry | A. B leaves To Budget `100000 - 80000 = 20000` too high in YNAB-E2 until the user acts. Actual's own rule is A |
| YNAB-D3 | Payment categories (YNAB-5.4) | A. Pre-select "Not imported" when the structural test T holds, propose only on name alone (specified). B. Never pre-select. Upside of B: nothing is skipped without the user's click | A. Left as an ordinary envelope, a payment category breaks Available and To Budget. T needs a record, so a name alone is not enough to tick it |
| YNAB-D4 | Splits (YNAB-7.6) | A. Separate rows (D86, specified). B. Rebuild a split parent when records share account and date, carry `Split (i/n)` memos with consecutive i, and all n are present, shown in the review. Upside of B: one row per bank line, with its parts, as the user saw it in YNAB | A. The memo form has one source. Totals and Activity already close with A. Revisit B when a real file confirms the form |
| YNAB-D5 | Account types (YNAB-4.2, YNAB-4.3) | A. No default, evidence shown, "Accept suggested" sets Credit card proposals only (specified). B. Pre-select from evidence. Upside of B: fewer clicks on a file with many accounts. C. Also let Accept suggested set an off-budget label such as Other asset. Upside of C: one click for the common brokerage case | A. The type moves To Budget and every row's classification, and the file has no type. The off-budget evidence cannot tell a brokerage from a mortgage (10 of the 15 labels are off-budget or loan labels), so C would write a wrong label for some accounts |
| YNAB-D6 | Categories with no activity (YNAB-5.3) | A. All visible, a list to hide with nothing ticked (specified). B. Hide automatically. Upside of B: a clean list with no work for the user | A. Hidden state isn't in the file, and hiding is reversible but still unrequested |
| YNAB-D7 | `import_source` on YNAB rows (YNAB-9.3) | A. None, so later bank files can match them (specified). B. Record them like other imports. Upside of B: the batch is recorded as other imports are | A. B double-counts the overlap with the next bank file (YNAB-E9). The cost of A is that the batch isn't recorded, and a whole new budget needs no undo |
| YNAB-D8 | Reconciled rows (YNAB-7.9) | A. `Reconciled` sets reconciled (D86's table, specified). B. Never, as IMP-5.1 says. Upside of B: IMP-5.1 stays true without an exception, and Veritas never marks reconciled what it did not reconcile | A. The user reconciled in YNAB. Dropping it erases that history. It differs from IMP-5.1 deliberately, and IMP-5.1 now names the exception |
| YNAB-D9 | The income category's name (YNAB-5.2) | A. "Income" in group "Income" (specified, editable). B. Keep YNAB's "Ready to Assign". Upside of B: the name the user knows from YNAB | A. Plain noun, and it is where Actual files income |
| YNAB-D10 | YNAB rows into an existing budget (YNAB-9.1) | A. Not in Phase 4 (specified). B. A transaction-import mode with the account and category steps. Upside of B: brings YNAB history into a budget the user already started | A. The whole-budget shape is what D86 chose, and merging needs dedupe, which the file's lack of row ids makes unsafe |
| YNAB-D11 | No RTA category in the file, with positive rows that carry a source category (YNAB-5.2) | A. Block until the user names the income category from the listed source categories, or answers "None of these is income", then show YL19 (specified). A file whose positive rows have no source category does not block. B. Continue, and import every such row as a refund (negative expense), with the YL19 count. Upside of B: a file with no income finishes with no stop | A. Without an answer, a paycheck would reduce spending instead of being income (YNAB-E14 (a) and (b)), and a YNAB file has many such rows. One question is cheaper than a wrong month |
| YEX-D1 | The apostrophe guard on payee and memo in the YNAB CSV (YEX-1.6) | A. Keep it, as the plain CSV does (specified). B. Never, so YNAB shows the text exactly. Upside of B: no stray apostrophe in YNAB | A. A spreadsheet can run `=` text. The cost is a visible apostrophe in YNAB on a rare payee, and XL5 says how many |
| YEX-D2 | `Veritas Plan.csv` (YEX-2.1) | A. Include it, with figures the core passes in (specified). B. Leave it out of Phase 5. Upside of B: a smaller export, and no second place to get envelope figures | A, if the core can supply the Budget screen's figures. If the exporter would have to recompute envelope math, B, because a second place deciding is a blocker (CLS-7) |
| YEX-D4 | Decimals in a currency whose places are 0 or whose mark is a comma (YEX-1.4) | A. Always 2 decimals with `.` (specified, never rounds). B. Whole units when the cents are `00`, and the budget's mark. Upside of B: the file reads like the user's own currency format | A. It is exact and matches EXP-1.1. Whether YNAB reads `1500.00` in a yen plan is unverified and the README says so |
| YEX-D5 | Transfer legs in the YNAB CSV when both accounts are in the export (XPR-1.4, XL3) | A. Keep both legs as plain payee rows and warn in XL3 and the README (specified). B. Omit both legs of a pair when both accounts are in the export. Upside of B: YNAB cannot book the pair as spending and income, and the user adds one transfer by hand. C. Omit only pairs where both accounts are on budget, since YNAB needs no category on those. Upside of C: keeps the legs that YNAB would need categorized anyway (a budget to tracking move) | A. Dropping rows breaks the file-to-bank match and the XPR-1.6 identity unless the README states the omitted legs (YEX-E3), and a user who imports and converts the pair loses nothing. B and C would add a loss line and a README sentence for the omitted rows |
| XPR-D1 | Transfer legs as text in the YNAB CSV and OFX (XPR-1.4) | A. `Transfer to {account}` and `Transfer from {account}` as plain payee text (specified). B. YNAB's `Transfer : {account}`. Upside of B: if a YNAB import converts such payee text into a transfer, the user does not have to link the pair | A. YNAB's help does not say a file import turns payee text into a transfer, so B would suggest a link that may not exist |
| OEX-D1 | The account identity (OEX-1.4) | A. `BANKID` `VERITAS`, `ACCTID` `VA` plus 20 hex of the SHA-256 of the id (specified). B. All zeros and the raw id. Upside of B: no hashing, and a re-import maps back to the id directly | A. B breaks A-22 for a 36-character id, and A is stable across exports. Quicken may validate a routing number (unverified) |
| OEX-D2 | Dates (OEX-2.3) | A. Noon GMT, `[0:GMT]` (specified). B. Date only. Upside of B: no zone text, so an app that does not read zones cannot mis-parse it | A. B means midnight GMT and an app that converts to local time shows the previous day in the Americas. Residual risk at UTC+13 and +14 |
| OEX-D3 | A budget with no currency (OEX-3.1) | A. Refuse (specified). B. Ask the user to pick for this export. Upside of B: fewer stops, the export finishes in one pass | A. The budget's currency is a fact the user set, so the fix belongs in the budget |
| OEX-D4 | OFX version (OEX-1.1) | A. OFX 2.2 XML only (D86, specified). B. 2.2 plus an SGML 1.0.2 choice in the export dialog (`OFXHEADER:100`, `DATA:OFXSGML`, leaf elements with no end tag). Upside of B: reaches apps that read only 1.x. C. SGML 1.x only. Upside of C: widest reach among old apps | A. D86 fixed 2.2 and no named app is known to refuse it (unverified). B costs a second writer, its own escaping rules and its own tests, so add it if a real app refuses 2.2. C would drop the current standard |

## YNAB-14 Sources

All read on 2026-12-07 unless noted. Anything not marked primary is secondary, and what depends on it says unverified in the text.

- YNAB, "How to Export Plan Data", support.ynab.com/en_us/how-to-export-plan-data-Sy_CouWA9.md (primary: two files, CSV or TSV, no targets or notes, file name start, memo tags in search; no headers).
- YNAB, "File-Based Import", support.ynab.com/en_us/file-based-import-a-guide-Bkj4Sszyo.md (primary: five fields, Outflow and Inflow or one column, swap option, ten-day matching, the three-day rule against the last reconciled transaction with a web option to include older rows, the same-date-and-amount skip, the one-year recommendation, no categories or splits; it does not say where imported inflows are filed).
- YNAB, "When the Month Rolls Over", "Handling Credit Card Overspending", "Credit Card Activity", "Credit Card Payments", "How to Handle Imported Credit Card Payments", "Transfer Transactions", "Split Transactions" and "YNAB Glossary" (primary): support.ynab.com/en_us/when-the-month-rolls-over-a-guide-rkyyd6qC9.md, `credit-card-overspending-an-overview-HkMGpSbJs.md`, `credit-card-activity-an-overview-Sk2mLluA9.md`, `credit-card-payments-a-guide-r1_506Q1j.md`, `how-to-handle-imported-credit-card-payments-SkXcoodci.md` (the "Credit Card Payments" section of the category list), `transfer-transactions-a-guide-HJOsZz4Jj.md`, `split-transactions-a-guide-SJLEKwY0q.md`, `ynab-glossary-a-guide-BJd80SORq.md`. The pages say nothing about the export's columns, and the glossary page was not found to confirm the text `Inflow: Ready to Assign`.
- `parse-ynab-export` (npm), via cdn.jsdelivr.net/npm/parse-ynab-export/README.md (secondary: both header lines, `Split (1/2)` memo, `Transfer : ` payee, `Jun 2019` months, day-first dates, euro TSV).
- A Plan and Register to Firefly script, gist.github.com/StephenBrown2/1d1cdf5710a917d7ef1c09314d097fe3 (secondary: `Assigned` header, `Transfer : ` marker).
- A Register to Firefly script, gist.github.com/bernikr/98a8526bf59494dc6ce35d2cb166f6db (secondary: TSV with BOM, `R` for reconciled, `D.M.YYYY`, a `/ Transfer :` payee form).
- beancount.io, "YNAB CSV to Beancount", beancount.io/tools/csv-to-beancount/ynab.md (secondary: unused side is zero, day-first for comma plans, 13-column YNAB 4 register).
- YNAB API specification, docs.rs/crate/ynab-api/2.0.0/source/data/spec-v1-swagger.json (secondary here: `cleared`, `uncleared`, `reconciled`, flag colors, milliunits; it describes the API, not the file).
- PocketSmith, "Importing accounts and transactions from YNAB", learn.pocketsmith.com/article/555-importing-accounts-transactions-from-ynab (secondary: zip with two files, Register.csv).
- OFX 2.2 specification, financialdataexchange.org/wp-content/uploads/2025/12/OFX-2.2.pdf (primary, 2017-11-26 edition): section 1.5 (required elements are bold), 2.2 (header attributes), 2.8.3 (encodings), 3.2.3 (`FITID` A-255), 3.2.6 (`MEMO`), 3.2.8.1 to 3.2.8.4 (dates and zones), 3.2.9.1 and 3.2.9.2 (amounts and signs), 11.3.1 and 11.3.1.1 (`BANKACCTFROM`, account types), 11.4.2.2 (`STMTRS`), 11.4.3.2 (`CCSTMTRS` and its `CCSTMTTRNRS` wrapper), 11.4.4.1 (`STMTTRN` and its element order, `TRNTYPE` values), 11.13.1.1.2 and 11.13.1.2.2 (bank and credit card response message sets). Bold was read from the PDF's font data, because the text layer loses it. The element order of `STMTTRN` and the card wrappers was re-read from the PDF's text on 2026-12-07.
- Actual (compatibility reference): `docs/actual-format.md` section 4.1 (the server write path: a row in an off-budget account gets `category = null`, on insert and on update) and section 5.4, and `reference/actual/packages/loot-core/src/server/budget/envelope.ts:48-72`, `:98-226`; `transfer.ts:25-45` (via CLS-4); `payees.ts:19-29` (via CLS-8 C-3).
