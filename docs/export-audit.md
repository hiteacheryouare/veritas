# Export audit

Status: research, 2026-12-26. No app code has changed. Read from `origin/dev` at `e799385b9`, `ws/budget-r4` at `50fbf1ae3`, `ws/bills-r4` at `ba878a0ed`, `ws/reports-r4` at `f8da3631f` and `ws/gift-cards` at `e19bde0dd`. Actual is the pinned `50f3cd0`.

**The question.** For every piece of data in Veritas: does it come back after an export, and can someone see it in Actual?

**How sure this is.** Everything here comes from reading code, specs and tests. No build or test was run for it. Where a claim rests on an existing test, the test is named.

Rules this document adds are numbered **EXA-n**. Paths: `lc/` is `reference/actual/packages/loot-core/src/`, `dc/` is `reference/actual/packages/desktop-client/src/`, `va/` is `crates/veritas-actual/src/`, `vs/` is `crates/veritas-session/src/`, `vp/` is `crates/veritas-providers/src/`. Suggested wording is a draft; content-writer has the last word on copy.

## 1. The short answer

- **Veritas to Actual to Veritas keeps everything stored in the budget file.** Each Veritas-only fact travels in a `veritas_*` table inside the zip.
- **It also survives an edit in Actual.** Actual copies the whole database when it exports and deletes only its own cache (`lc/server/cloud-storage.ts:145-190`). `veritas_rows_survive_actuals_reexport_of_an_edited_budget_r_io_6` (`crates/veritas-actual/tests/edited_export.rs:374`) proves it for all 18 tables on dev, though most of them are empty in that test.
- **The real gaps are elsewhere:**
  - Some things a person writes are kept outside the budget file, so no export has them.
  - Some edits made in Actual are ignored or misread when the file comes back.
  - Much of what travels can't be seen in Actual, and the export never says so.

One correction to the brief: Actual does not drop `veritas_*` tables. "Reset sync" removes deleted rows from Actual's own tables only (`lc/server/sync/reset.ts:45-65`). Only another tool that rebuilds the file would lose them.

## 2. How the Actual export works now

The working file is Veritas's own format, not an Actual database (D85 replaced D3).

1. Take the Actual file the budget came from, or the pinned template for a budget made in Veritas (`va/native.rs:229-250`).
2. Create any missing `veritas_*` table or column (`va/schema.rs:10`, `:74`).
3. Write every difference between that file and the budget (`va/replay.rs:56`, `:244`).
4. Read the result back. If anything differs from the budget, refuse the export and write nothing (`va/native.rs:266-278`).
5. Zip it with the original `metadata.json` plus `resetClock: true` (`va/export.rs:31`).

The dated automatic backup writes the same Actual zip through the same function (`vs/backup.rs:934`, `:1004`). Every rule here applies to it too, but nobody sees a review for it.

**If Actual is signed in to a sync server, importing the zip uploads it** (`lc/server/importers/actual.ts`, last lines; `lc/server/cloud-storage.ts:296`). The `veritas_*` tables go with it. The review has to say so.

## 3. Gaps, by what a person would lose or miss

| # | Gap | What happens to the person | Kind |
|---|---|---|---|
| 1 | **Statement pages and notes live on this Mac only.** Prefaces, custom pages and statement notes are in the app's settings, keyed by file path (`BookmarkedBudgetSettings.swift:136-145`; `StatementPacket.swift:53-56`) | Text they wrote is missing from every export, and from the `.veritas` file. **Renaming the budget in Veritas loses it too:** the rename changes the path, and only the recent list follows it (`WorkspaceModel.swift:678-706`). So does moving the file, or opening it on another Mac | Lost |
| 2 | **Renaming a tag in Actual drops its tax bucket.** `veritas_tax_tag` is keyed by the tag's text. Actual's rename changes the tag and every note (`lc/server/tags/app.ts:115`) | The tax report quietly stops counting those rows | Wrong after an edit |
| 3 | **Changing a goal's `#goal` amount in Actual does nothing.** The stored target wins on return, and the next target change in Veritas overwrites their edit (`vs/goals.rs:342`, `crates/veritas-engine/src/goals.rs:201`) | Their edit is ignored with no word about it | Wrong after an edit |
| 4 | **Unhiding an archived envelope in Actual doesn't unarchive it.** Veritas clears `archived_on` when you unhide it here (`vs/categories.rs:245-250`), but an import doesn't. A closed goal has the same problem | A visible envelope that reports still treat as archived | Wrong after an edit |
| 5 | **Exporting to Actual shows no loss list.** YNAB and OFX show one first (`ExportPanel.swift:20-42`). Actual goes straight to the save panel (`:55-63`) | They find out in Actual that goal dates, loan terms and pictures aren't there. They aren't told that suggestions and pictures are in the file | Unannounced |
| 6 | **Bank ids don't reach Actual.** D86 rules that `external_id` goes to Actual's `financial_id` (`docs/adr/D86-import-export-providers.md:74`) and that Actual's ids stop a repeat import (`:71`). Neither is built | Importing the same bank file in Actual has only date and amount to match on, so duplicates are likelier (`lc/server/accounts/sync.ts:843-985`) | Ruled, not built |
| 7 | **The export carries the budget's old name.** The metadata is the original's. A rename is kept in the working folder (`vs/native.rs:266`) and the export ignores it (`vs/native.rs:81-87`) | "Household 2027" opens in Actual as whatever it was called when it was imported | Wrong |
| 8 | **A goal's date can't be seen in Actual.** Neither can its icon, color or whether it's reached. An adopted goal's target can't either, unless a box was ticked | In Actual the goal is an envelope with, at most, an amount | Invisible |
| 9 | **Veritas's JSON export has no way back in.** The reader exists (`vp/json.rs:1055`), but the app only accepts transactions from it (`vs/import.rs:49-52`). It leaves out suggestions without saying so (`vp/json.rs:744`). It never includes the original Actual file, because the app never passes it (`crates/veritas-ffi/src/imports.rs:451`, `vp/lib.rs:124-131`) | The one format meant to hold everything can't be restored | Lost |
| 10 | **Bills have no name in Actual.** A tidied name is stored for Veritas only (MIG-6.5). Actual lists an unnamed schedule as "None" (`dc/components/schedules/SchedulesTable.tsx:226-232`) | A list of bills all called "None" | Invisible |
| 11 | **Loan rate, payment, due day and lender can't be seen in Actual** | They'd look them up again | Invisible |
| 12 | **The other loss lists are short.** CSV has one sentence (`vp/csv_export.rs:308-312`). YNAB and OFX never mention goals, bills, rules, envelope notes, tax buckets, loans or pictures | They think a CSV has more than it does | Unannounced |
| 13 | **No test fills every `veritas_*` column and checks the whole trip** (section 9) | A new column can be lost and nobody notices | Untested |

The rename in gap 1 is a bug on its own, without any export. The same rename also drops the budget's own backup folder and schedule, how long its snapshots are kept, its pins, collapsed groups and column widths. All are keyed by path (`BookmarkedBudgetSettings.swift:215`). This is from reading the code; nobody has reproduced it in the app yet.

Two smaller ones:

- `created_at` on goals and widget overrides, and `applied_at` on upgrade records, are set to the time of the export, because the working file doesn't keep them. Nothing reads them. Leave them.
- An Actual file first used by an older Veritas keeps that version's `CHECK` rules, because an existing table is never rebuilt. A value allowed later could make the export fail. EXA-12 covers it.

## 4. Rules for the mapping

### 4.1 What an export may write

- **EXA-1** An export never changes a figure Actual computes. It writes no `#template`, no `#cleanup`, no budget amount and no transaction that isn't already in the budget.
- **EXA-2** An export never changes a name, a note's existing text or an order that the person set in Actual. It fills a native field only when that field is empty.
- **EXA-3** Every Veritas-only fact stays in its `veritas_*` table, even when it also gets a native place. The native place is for reading. The table is for coming back.
- **EXA-4** What can't be carried, or is carried but can't be seen, is named before the person picks where to save.

### 4.2 Who wins when the two disagree

| Data | Wins on return | Why |
|---|---|---|
| Hidden, closed, on or off budget, names, order, notes, budget amounts, schedule dates and completion | Actual's column | It's what they last saw and changed |
| `archived_on`, when Actual says the envelope is visible | Actual. Clear `archived_on` | Same rule as unhiding it in Veritas |
| A closed goal whose envelope was hidden at export and is visible now | Actual. Reopen the goal | Same as Reopen (`vs/goals.rs:295`). An envelope that was already visible at export changes nothing. EXP-6.2 |
| Goal target, when the `#goal` amount differs from what we last wrote | The `#goal` line | Only a person or another app could have changed it. EXP-6.1 |
| Goal target, when the `#goal` line was removed | Veritas. Keep the target and don't write the line back until the target changes | Removing a line isn't giving up a goal |
| Tax bucket of a renamed tag | The tag's id decides. The bucket follows the new name | It's the same tag. EXP-6.3 |
| Bank id already in Actual | Actual's | Never overwrite |
| A paused bill that Actual says isn't completed | Actual. Clear `paused` | They restarted it there. A summary line says so |
| Bill name, when `schedules.name` was edited in Actual after we filled it | Actual's becomes the display name | They renamed the bill |
| Goal date, loan terms, kinds, tax buckets on envelopes, pictures, scenarios, report cards | `veritas_*` | Actual has no field that could disagree |
| An edited or removed `Veritas:` note line (4.3) | The table keeps the fact. The line is theirs now | Reading a date back out of free text would be a guess |

- **EXA-5** Each of these is reported once in the import summary, by name: "Actual shows Camping as visible, so we unarchived it."
- **EXA-6** `veritas_goal` gains `goal_line_cents`: the `#goal` amount as of the last export. Without it we can't tell an edit in Actual from an adopted goal whose target was always different. More than one `#goal` line, or one we can't read, changes nothing.
- **EXA-7** `veritas_tax_tag` gains `tag_id`. On import, a row whose id is live under another name moves to that name. If that name already has a bucket, keep the one it has and report it.

### 4.3 Note lines, for facts Actual has no place for

Actual shows a category's note on the budget and an account's note in the sidebar (`dc/components/sidebar/Account.tsx:122`) and the account header (`dc/components/accounts/Header.tsx:699`). That's the only place a goal date or a loan rate can be read there.

| Where | Line |
|---|---|
| Goal's envelope | `Veritas: goal of 5000.00 by June 2028`, or `Veritas: goal date June 2028` when Actual already shows the target (EXP-6.6) |
| Loan account | `Veritas: loan, rate 6.25%, lender Harbor Bank, payment 410.00, payment day 5` (EXP-6.7) |
| Envelope with a tax bucket or a savings or debt paydown kind | `Veritas: savings; tax bucket HSA contributions` (EXP-6.5) |
| Gift or transit card account | `Veritas: gift card, printed date June 2028`. Not built, waits for the Wallet |

- **EXA-8** One line per note at most, with every fact on it. It goes last, after a blank line. The blank line matters because Actual reads a plain line directly above a `#template` as that template's description (`lc/server/budget/template-notes.ts:85-105`).
- **EXA-9** The line never contains `#`. A name with `#` in it is left off the line. So it can't become a tag, a `#goal` or a `#template`.
- **EXA-10** The line exists only in the exported copy. `veritas_export_note (note_id, line, before, declined)` records exactly what was written, and whether the note was missing, empty or had text before.
- **EXA-11** What happens on return:

  | In Actual, the person | On import | On the next export |
  |---|---|---|
  | left the line alone | We remove it and restore the note as it was | Written again from current facts |
  | edited around it | We remove the line and keep their text | Written again |
  | edited the line | It stays, as their own text | Not written for that note |
  | deleted the line | Nothing to remove | Not written for that note |

  Only an exact match is removed, so the line is never added twice and never mistaken for theirs. The export builds the whole note from the person's text plus the line, so running it twice gives the same text.
- **EXA-12** The self-check reads the produced file, removes the lines as an import would, and compares that with the budget. Not built: checking that every value fits the file's own `CHECK` rules, and rebuilding an older `veritas_*` table when one doesn't. No list of allowed values has grown since the tables were first made, so nothing needs it yet.

Amounts and dates in a line come from the core, with two decimals, as `#goal` does (DEBT-8.2).

### 4.4 Rejected

| Idea | Why not |
|---|---|
| `#template 5000 by 2028-06` for a goal's date | Applying templates in Actual budgets money for it |
| `#goal` on an envelope that already has a `#template` | It replaces the template's own goal figure (`lc/server/budget/category-template-context.ts:465-473`) |
| Emoji in front of category, account or bill names | Changes names. Actual matches schedules in templates by name (`lc/server/budget/schedule-template.ts:51-73`) |
| Tax buckets as tags on transactions | Rewrites every note |
| Account kinds as account groups | Changes the person's own grouping and order |
| Report cards as Actual cards | Actual's would show a different number, which report-cards.md forbids |
| Reading a `Veritas:` line back in | Free text. An edited line would have to be guessed |

## 5. Everything we store

How to read it. **In Actual**: can someone see it there? **Direct**: does it survive Veritas to Actual to Veritas? **After an edit**: does it survive being opened, edited and exported by Actual? "Yes*" means only the writer is tested for it, not the whole trip from one Veritas file to another. **YNAB** and **OFX** are those exports, **CSV** the plain CSV one. JSON has everything in 5.1 to 5.9 except where it says otherwise.

### 5.1 The budget itself

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Name: working folder's `metadata.json` | `metadata.json` `budgetName` | Original's name kept (`va/export.rs:31`) | Old name | Old name | Old name | File name | No | File name | **Fix.** Write the current name when it was changed here |
| Currency, number format, decimals, symbol: `budget` | `preferences` | Written when changed (`va/write.rs:1413`) | Yes, the currency behind an Actual experiment (`dc/hooks/useFeatureFlag.ts`) | Yes | Yes, Actual wins | No | Currency code | No | None |
| Envelope or tracking budget: `budget.budget_type` | `preferences.budgetType` | Kept | Yes | Yes | Yes | n/a | n/a | No | None |
| Budgeted amounts, carryover: `budget_cells` | `zero_budgets`, `reflect_budgets` | `va/write.rs:1042` | Yes | Yes | Yes | Plan file | No | Amounts, no carryover | Name carryover in the CSV list |
| Money held for next month: `holds` | `zero_budget_months` | `va/write.rs:1097` | Yes | Yes | Yes | No | No | No | Name it in the CSV list |
| Notes on months, envelopes, accounts: `notes` | `notes` | `va/write.rs:1124` | Yes | Yes | Yes | No | No | No | Name them in all three lists. Better: a `notes.csv` |
| Move budget history | Lines in the month's note, as Actual writes them | Part of notes | Yes | Yes | Yes | No | No | No | None |
| Statement entity name: `settings` `entity_name` | None | `veritas_meta` (`va/write.rs:1475`) | No | Yes | Yes | No | No | No | Name it in the list |
| Amount scale mark: `amount_scale` | None | Same | No | Yes | Yes | n/a | n/a | n/a | None. It's bookkeeping |
| Statement pages and notes: **this Mac's settings** | None | **Not exported** | No | **No** | **No** | No | No | No | **Fix.** Section 7.1 |

### 5.2 Envelopes

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Groups and envelopes, order, hidden, merged ids: `category_groups`, `categories`, `category_mapping` | Same tables | `va/write.rs:749`, `:768`, `:1139` | Yes | Yes | Yes | Names in the plan file | No | Names, no order | CSV: add `sort_order` |
| Kind: savings, debt paydown: `category_meta.kind` | None | `veritas_category_meta` (`va/write.rs:1190`) | No | Yes | Yes. Merged away in Actual: stays on the old envelope and the audit reports it | No | No | No, and the list says so | Note line, in EXP-6.5's words |
| Tax bucket: `category_meta.tax_bucket` | None | Same | No | Yes | Same | No | No | No | Note line. Name it in every list |
| Archived: `category_meta.archived_on` | `categories.hidden` shows it's hidden | Both | As hidden | Yes | **Unhidden: wrong** | Hidden column | No | `archived_on` | **Fix.** 4.2 |
| Closing an envelope (`ws/budget-r4`) | Budget moves, month note, hidden | Existing writes. No new table | Yes | Yes | As archived | As above | No | As above | None beyond the row above |
| Emoji: `category_emoji` | None | `veritas_category_emoji` (`va/write.rs:1286`) | No | Yes | Yes | No | No | No | List only. A name isn't ours to change |
| Actual's templates: `category_templates` | `goal_def`, `template_settings` | Never written. A difference refuses the export | Yes | Yes | Yes | No | No | No | None |

### 5.3 Goals

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Target: `goals.target` | `#goal` line, `zero_budgets.goal` and `long_goal` | A goal made here writes both, for months that exist (`crates/veritas-engine/src/goals.rs:201`). An adopted goal doesn't unless asked (MIG-4.5) | Only with Actual's goal templates turned on. The note is always visible | Yes | **An edited `#goal` is ignored** | No | No | No | **Fix.** 4.2 and EXA-6. Also fill months created later |
| Date: `goals.target_date` | None | `veritas_goal` (`va/write.rs:1491`) | **No** | Yes | Yes | No | No | No | Note line |
| Icon, color | None | Same | No | Yes | Yes | No | No | No | List only |
| Status, reached and closed months, where the money went | Hidden, for a closed goal | Same | As hidden | Yes | **Unhidden: wrong** | No | No | No | **Fix.** 4.2 |
| What you've been shown: `activity_seen_*`, `close_month_dismissed_available` | None | Same | No | Yes | Yes | No | No | No | None. Not worth a line to the person |

### 5.4 Accounts and loans

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Accounts, groups, order, on budget, closed, last reconciled | `accounts`, `account_groups` | `va/write.rs:721`, `:736` | Yes | Yes | Yes | One file each | One statement each | No groups or last reconciled | Name those two in the CSV list |
| Kind, label: `account_treatment` | None | `veritas_account_meta` (`va/write.rs:1302`) | No | Yes | Yes | No | Account type | No | CSV: add `kind` and `label` |
| Rate, payment, day, lender: `loan_terms` | None | Same | **No** | Yes | Yes | No | No | No | Note line. CSV: add columns |
| Emoji, bank logo, uploaded picture: `account_identities` | None | `veritas_account_identity` (`va/write.rs:1206`) | No | Yes | Yes | No | No | No | List only, saying pictures are in the file |
| Values of a home, car and so on: `asset_valuations` | Ordinary rows (VAL-11) | Rows plus `veritas_asset_valuation` (`va/write.rs:1318`) | Yes, as rows | Yes | Yes, VAL-11 | Rows, XL11 | Rows, XL11 | Rows | None. VAL-11 stands |
| How often to update a value: `valuation_cadence` | None | `veritas_account_meta` | No | Yes | Yes | No | No | No | List only |

### 5.5 Transactions, payees, tags

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Transactions, splits, transfers, cleared, reconciled, starting balance | `transactions` | `va/write.rs:808` | Yes | Yes | Yes | XL1 to XL4 | XL2 to XL4, XL8 | Yes | None |
| Bank id, file and batch: `import_sources` | `transactions.financial_id` | `veritas_import_source` only (`va/write.rs:1222`) | No | Yes | Yes | No | Own `FITID` | No | **Fix.** Section 7.2 |
| Reconcile adjustment: `transaction_meta.adjustment` | The note Actual itself writes (`vs/payees.rs:217`) | Note plus `veritas_transaction_meta` (`va/write.rs:1334`) | As the note | Yes | Yes | XL10 | XL10 | Column | None |
| "May need Actual": `needs_actual` | None | Same | No | Yes | Yes | No | No | No | None. It's about Actual's own work |
| Which part of a loan payment is interest, escrow, fees: `loan_payment_parts` | The split and its envelopes | `veritas_loan_payment_part` (`va/write.rs:997`) | As a split | Yes* | Yes | No | No | Split rows | List only |
| Payees, favorites, learning, merges | `payees`, `payee_mapping` | `va/write.rs:793`, `:1154` | Yes | Yes | Yes | Name | Name | Name | Name payee settings in the CSV list |
| Tags: color, description, hidden | `tags` | `va/write.rs:1031` | Yes | Yes | Yes | Text in the memo | Text in the memo | Text in notes | Name them in the CSV list |
| Tax bucket of a tag: `tax_tags` | None | `veritas_tax_tag` (`va/write.rs:1458`) | No | Yes* | **Lost if renamed** | No | No | No | **Fix.** EXA-7 |

### 5.6 Bills, paychecks and automations

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Schedule, amount, repeat, next date, auto-post | `schedules`, its rule, `schedules_next_date`, `schedules_json_paths` | `va/write.rs:854`, `:939`, `:967` | Yes | Yes | Yes | No | No | No | Name bills in the YNAB and OFX lists |
| A bill's lines, each to an envelope or an account | The rule's split actions | The bill's rule | Yes | Yes | Yes | No | No | No | None |
| One date paid in part or with its own amount: `bill_occurrences`, `bill_payments` | None. The payment is an ordinary row | `veritas_bill_occurrence`, `veritas_bill_payment` | A part-paid date as paid, and the usual amount for a changed one | Yes | Yes | No | No | No | The list says both (XL17, XL18) |
| Rules | `rules` | `va/write.rs:838` | Yes | Yes | Yes | No | No | No | Same |
| Display name: `bills.display_name` | `schedules.name`, when empty | `veritas_schedule_meta` only (`va/write.rs:1015`) | **"None"** | Yes* | Yes | No | No | No | **Fill the empty name.** Section 7.3. Ryan decides |
| Icon, picture | None | Same table | No | Yes* | Yes | No | No | No | List only, saying pictures are in the file |
| Filed as a bill, paycheck or scheduled transaction: `filed_as` | None | Same table | No | Yes* | Yes | No | No | No | List only |
| Paused, as opposed to ended: `bills.paused` | `completed` for both | Same table | As completed | Yes* | Restarted in Actual: reads as live (`crates/veritas-ffi/src/bills.rs:565`), but `paused` stays set | No | No | No | Clear `paused` when Actual says it's live, so ending it there later doesn't read as paused |

### 5.7 Reports

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Custom reports, dashboard pages, Actual's cards | `custom_reports`, `dashboard_pages`, `dashboard` | `va/write.rs:1350`, `:1363`, `:1384` | Yes. Some kinds need an Actual experiment (`dc/components/reports/Overview.tsx:109-125`) | Yes | Yes | No | No | No | None |
| Veritas's version of an imported card: `widget_overrides` | The original card, unchanged (MIG-3) | `veritas_widget_override` (`va/write.rs:1516`) | The original | Yes* | Stale if the card changed, by design | No | No | No | None |
| Veritas report cards: `report_cards` | None that shows the same number | `veritas_report_card` (`va/write.rs:1565`) | No | Yes | Yes. A card whose page is deleted there moves to the first page (`crates/veritas-reports/src/own_cards.rs:77-90`) | No | No | No | List only |
| Net profit, Sankey, Wrapped, statements | Worked out, not stored | n/a | n/a | n/a | n/a | n/a | n/a | n/a | None |

### 5.8 Forecast

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| What-ifs: `scenarios`, `scenario_events` | None | `veritas_scenario`, `veritas_scenario_event` (`va/write.rs:1579`) | No | Yes* | Yes. An event about a deleted envelope or account stays and is reported | No | No | No | List only |

### 5.9 Magic Money, imports and the upgrade

| What, and where | Actual's place | Export today | In Actual | Direct | After an edit | YNAB | OFX | CSV | Change |
|---|---|---|---|---|---|---|---|---|---|
| Suggestions and decisions: `ai_proposals`, `ai_proposal_decisions` | None | `veritas_ai_proposal*` (`va/write.rs:1238`, `:1254`) | No, but the full text is in the file | Yes | Yes | No | No | No | Say they're in the file. JSON has them too |
| Saved CSV column choices: `import.csv.mappings` | None | `veritas_meta` | No | Yes | Yes | No | No | No | List only |
| Upgrade offered, dismissed: `migration.*` | None | `veritas_meta` | No | Yes | Yes | No | No | No | None |
| What Revert puts back: `migration_applied` | None | `veritas_migration_applied` (`va/write.rs:1547`) | No. Can hold an earlier note or name | Yes* | Yes | No | No | No | Say earlier versions of upgraded items are in the file |
| What an AI app may see: **this Mac's settings** `ai.bridge.<budget id>` | None | Not exported | No | No | No | No | No | No | None. Permission to share shouldn't travel in a file |

### 5.10 Settings on this Mac

None of these are in the `.veritas` file or any export.

| Settings | Where | Actual's place | Change |
|---|---|---|---|
| Collapsed groups, register column widths | Per file path | `budget.collapsed`, kept on that computer and not in the file (`lc/types/prefs.ts:97-101`) | None, but they must follow a rename |
| Backup folder, schedule, how long to keep snapshots | Per file path | None | They stay here, but must follow a rename. Today a renamed budget goes back to the defaults |
| Date format, first day of the week | Whole app | `preferences.dateFormat`, `firstDayOfWeekIdx` (`lc/types/prefs.ts:22-23`) | Write them only when Actual has none. Never read them back into the app, because one budget shouldn't change every budget |
| Fiscal year start, sidebar order and start screen, budget view, reminders, celebrations, seasonal, theme, accent, app icon, tour | Whole app | None | One line in the list: "Your Veritas settings stay on this Mac" |

## 6. What each export says it leaves out

### 6.1 Actual

- **EXA-13** The Actual export uses the review YNAB and OFX already use (`ExportReview`, `WorkspaceModel.swift:27-45`). The core returns the lines, as `ExportedFile.losses` does. A line shows only when the budget has that thing. The automatic backup doesn't ask; Settings, where backups are turned on, says the same things once.

Built in `vp/contents.rs` (`actual_export_review`). A paragraph shows only when the budget has something for it, and it names only what the budget has. No word in a paragraph agrees with the number of things it names, so one item reads as well as nine.

**In the file, but Actual doesn't show it** (`LossKind::NotShownInActual`), with everything there:

> Actual won't show goal targets, dates, icons and colors, tax buckets, which envelopes are for savings or debt paydown, loan details, account types, what-ifs, Veritas's own report cards, statement packets, what you pinned to the sidebar, bill names and icons, what you chose under File As, emoji and bank logos, cards in your Wallet, and the name on your statements. All of it stays in the file and comes back when you import it into Veritas.

The goal item names only the targets, dates, icons, colors and history some goal has, as in "goal dates and history" or "goal history". History is a goal reached or closed in some month, with what it released. A target is named when Actual doesn't show an open goal's own amount (EXP-6.6): its envelope has no single `#goal` line with that amount and, with no such line at all, its latest long-term goal is another amount or none. Turn into Goal leaves it that way unless "Also show this target in Actual" is on. "Bill names and icons" and "emoji and bank logos" name only the half that's there. "What you chose under File As" shows when a bill, paycheck or scheduled transaction has a stored choice (`filed_as`, `docs/finance/bills.md` BL-7). Report cards are named once one is stored and not removed. The first page's own five aren't stored until a card or a page is changed, and every budget has those.

**Left off cards** (`LeftOut`), right after that one because it narrows it, when a gift or transit card is there. The core can't tell from the budget whether a number or PIN was saved, so it's true either way:

> Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted, so after you import it into Veritas, add back any you'd saved.

Veritas can't open a JSON export as a budget (gap 9), so that one says only:

> Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted.

With the note lines switched on (4.3), what they say, such as goal dates, loan details and tax buckets, moves out of that sentence and into this one, which names only what gets a line. The switch is on by default, for this export only, and turning it off puts those details back in the sentence above. An automatic backup writes no note lines.

> We add a line starting with "Veritas:" to the notes on goals, savings and debt paydown envelopes, envelopes in a tax bucket and loans, so you can read those details in Actual. If the file comes back to Veritas untouched, we take the line out again, and if you edit it in Actual, it becomes your own text and we stop adding one to that note.

**In the file, but Actual reads it another way** (`ReadsDifferentlyInActual`), each its own paragraph:

> Actual counts money you move off budget through a savings or debt paydown envelope as spending.

It names only the kinds some envelope has. Actual counts what leaves the budget accounts through an envelope, not what's budgeted to it.

> Actual shows a bill, paycheck or scheduled transaction you've paused as completed, as if it had ended. It comes back paused when you import the file into Veritas.

> We skip a transfer that posts by itself while the account on its other side is closed or deleted, but Actual doesn't. It adds both sides when that account is closed and only one side when it's deleted, on the transfer's date, or as soon as it opens the file if that date has passed.

That one is for a transfer BL-6 rule 11 skips. It has a form for each account alone: "We skip a transfer that posts by itself while the account on its other side is closed, but Actual adds both sides, one of them in the closed account. It does that on the transfer's date, or as soon as it opens the file if that date has passed." and "We skip a transfer that posts by itself once the account on its other side is deleted, but Actual adds only one side, so money leaves or enters an account with nothing on the other side. It does that on the transfer's date, or as soon as it opens the file if that date has passed."

> Actual shows {n} of your bills, paychecks and scheduled transactions without a name, because another one there already has that name or a budget template uses it.

That's for a name an export can't fill in (7.3).

Three more are about bills (`docs/finance/loans.md` LN-6), counted by `read_differently` in `veritas-rules`:

- **XL16**, when a live bill pays a loan: "When Actual posts a bill that pays a loan, it doesn't split out interest or escrow, so they come off the loan's balance too."
- **XL17**, when a date is still owed a rest: "When you've paid part of a bill or received part of a paycheck, Actual counts that date as finished and doesn't show what's left. If another app rebuilds the file, importing it here keeps the payments and next dates but loses what's left, so that date reads as finished in Veritas too."
- **XL18**, when a date to come has an amount of its own that isn't the bill's: "For a coming date you gave its own amount, Actual shows and posts the usual amount instead."

For interest (interest.md INT-13), CSV, OFX and YNAB say XL14 and XL15 (ynab-import-export.md). The Actual export says how many recorded entries are still estimates, to check before a bank sync.

What Veritas keeps about all three comes back when the file is imported. A payment Actual posted as one transfer stays one, and the person can split it.

**In the file, and worth knowing before you share it** (`GoesAlong`):

> Anyone you give this file to also gets {n} suggestions from your AI app, {n} pictures you uploaded, your statement packets, the last four digits and names on your cards, your saved CSV mappings, and the earlier versions that Revert Upgrade can put back. If your Actual syncs to a server, importing the file sends it there too.

Pictures are those of accounts, of bills and of credit and debit cards. With only one of the two on any card, it says "the last four digits of your cards" or "the names printed on your cards". Each count has a singular: "1 suggestion from your AI app", "1 picture you uploaded". The Revert Upgrade item shows only while Revert is offered for something, so not when every upgraded item left is a closed goal (`can_revert`, `migration/revert.rs`).

**Not in the file** (`StaysOnThisMac`), only when this Mac still keeps statement packets for the budget. Opening a budget moves them into it (7.1), so that's one we could only open read-only:

> Your statement packets aren't in the file, and neither are the settings kept on this Mac, like the backup folder and what your AI app can see.

**Settings › Backups, under Back Up Now** (`BackupWords.contents`), always shown, so it holds for a budget with none of these:

> Each backup is a .veritas copy of the budget and an Actual export of it, and both include any suggestions from your AI app, pictures you uploaded, saved CSV mappings, statement packets and the cards in your Wallet. Gift and transit card numbers, PINs and card pictures go only into the .veritas copy, where the numbers and PINs are encrypted. Settings kept on this Mac aren't backed up.

### 6.2 The others

Built in `vp/contents.rs`. CSV, YNAB and OFX each get one line (`LossKind::LeftOut`) in two sentences: things a person set up, then details on envelopes, accounts and months. Each name shows only when the budget has it. Things on deleted envelopes and accounts aren't named, and things on hidden, archived and closed ones are, because the export still has those envelopes and accounts. This holds for the Actual review too.

On a tracking budget the carryover flag carries the whole balance, positive or negative, so the CSV line says "which envelopes roll over their balance" there instead of "which envelopes roll over overspending". In an envelope budget, an income envelope with the flag holds its income for next month automatically (`lc/server/budget/envelope.ts:162-180`), so it counts as "money held for next month", not as rolling over. When one sentence has nothing in it, it's dropped and the other starts the line. With everything there, the CSV line is:

> A CSV export leaves out rules, bills and paychecks, scheduled transactions, goals, what-ifs, report pages and saved reports, statement packets, suggestions from your AI app, and cards in your Wallet. It also leaves out which envelopes roll over overspending, money held for next month, which envelopes are for savings or debt paydown, tax buckets, account groups, account types, loan details, tag colors, emoji and pictures, what you pinned to the sidebar, and notes on envelopes, accounts and months. An Actual export doesn't, though gift and transit card numbers, PINs and pictures stay out of it too.

Without a gift or transit card, it ends "An Actual export doesn't."

Bills, paychecks and scheduled transactions follow the filing of BL-7, so the list uses the names of the pages they're on.

With one thing: "A CSV export leaves out rules. An Actual export doesn't."

| Export | Line now |
|---|---|
| CSV | As above. Better later: put notes, loan details, kinds and tax buckets in the files and shorten the list |
| CSV, a defect | Fixed. `budget.csv` ends with `category_id`, and the README says "The category's id, matching id in categories.csv." |
| YNAB | XL13: the same line, starting "A YNAB export leaves out", without "which envelopes roll over overspending" and "money held for next month", because XL1 already says budgets can't go |
| OFX | XL13 again, starting "An OFX export leaves out". XL8 covers budgets |
| JSON | "Veritas can't open this file, so for a copy you can bring back into Veritas, use Export to Actual." Then what it leaves off cards, as in 6.1, and "Anyone you give this file to also gets {n} suggestions from your AI app, {n} pictures you uploaded, your statement packets, the last four digits and names on your cards, your saved CSV mappings, the earlier versions kept for Revert Upgrade, and a copy of the Actual file this budget came from." The last item shows only when the budget came from one |

## 7. The fixes that need a design

### 7.1 Statement pages into the document

Built (schema 11).

- The native table `statement_packets (year, content)` holds each year's packet, with `content` as the JSON the app writes. Its twin is `veritas_statement_packet`. The core stores it and never reads into it.
- The sidebar's pins are in `budget_pins (pin, position)`, with the twin `veritas_pin`. A pin is `report:<report>`, `account:<id>` or `goal:<id>`.
- One visit to the packet sheet is one undo step, however often it saved. Pinning, unpinning and moving a pin are a step each.
- Collapsed groups and column widths stay on this Mac. That was chosen on purpose, to match Actual (`Maintenance.swift:80-83`), and nobody loses work with them.
- On first open, what's in this Mac's settings moves into the file as one undo step, then leaves the settings. When the file already has a packet for that year, such as one another Mac moved in, this Mac's pages and notes are added to it and nothing is replaced. A budget open read-only keeps using what's in the settings.
- A chart page points at a dashboard card by id. If Actual removed the card, the page says so, as it must today when a card is deleted.

### 7.2 Bank ids

Built. The rule on import is IMP-6.9.

- After the replay, set `transactions.financial_id` to `external_id` where the column is NULL and the row isn't a split part. Never overwrite.
- Write only ids from the bank (`FITID`). Fingerprints are ours, and mean nothing to Actual.
- Actual uses the same `FITID` when it imports an OFX file (`lc/server/transactions/import/parse-file.ts:284`), so its first check, id and account, then matches.
- On import, a row with a `financial_id` and no `veritas_import_source` gets one, so importing that bank file in Veritas skips it.
- An id can be long and is the bank's own text. It isn't shown in Actual.

### 7.3 Bill names

Built, with Ryan's approval. MIG-6.5 is the rule.

Write `display_name` to `schedules.name` in the export only when all of these are true:

1. The name in Actual is NULL.
2. No other live schedule has that name, ignoring outer spaces. Actual refuses two (`lc/server/schedules/app.ts:295-311`).
3. No envelope note has a `#template schedule` line with that name, and no stored template (`categories.goal_def`) names it. Actual finds schedules by name there (`lc/server/budget/schedule-template.ts:51-73`), so a new match could start budgeting money (EXA-1).

Otherwise leave it and count it (6.1). On return, if the name is still what we wrote, clear it again, unless a template now uses it. If it changed, it becomes the display name. `veritas_schedule_meta.exported_name` records it.

### 7.4 JSON as a real way back

- Built: suggestions and decisions are included, and so is the original Actual file, as D86 says.
- Not built: let New Budget open a Veritas JSON file. The reader and its own round-trip tests exist (`crates/veritas-providers/tests/json_round_trip.rs`).
- Until then, the export says Veritas can't open the file again.

## 8. The Wallet

Money rules: `docs/finance/wallet.md` on `ws/gift-cards`. This section answers what it left to this audit. The core is built, and so is every answer here that belongs to it except the note lines with a printed date (4.3) and the `card_kind` column in `accounts.csv`.

### 8.1 What each card becomes

| Card | Actual | YNAB | OFX | CSV | Coming back |
|---|---|---|---|---|---|
| **Gift** | An on-budget account with its rows. Put away is closed. Note line with the printed date | Its own account file | Its own statement, `CHECKING` | A row in `accounts.csv`, plus a `card_kind` column | The account's id joins it to its card |
| **Transit, balance tracked** | The same | The same | The same | The same | The same |
| **Transit, counted when loaded** | Nothing. Its reloads are ordinary spending | Nothing | Nothing | Nothing | From `veritas_card` alone |
| **Credit** | The credit card account it already is | Its account file | `CREDITCARD`, as today | Its account row | The card's `account_id` |
| **Debit** | The account it already is. The card isn't mentioned | Its account file | As today | Its account row | The card's `account_id` |
| **Set-asides** | Budget amounts and Actual's own movement note | Plan file | Nothing | Budget amounts | `veritas_card_move` |

### 8.2 What is stored where

| Data | Table | Actual zip | JSON | YNAB, OFX, CSV | Shown in Actual |
|---|---|---|---|---|---|
| Kind, account, card envelope, name, design, order | `veritas_card` | Yes | Yes | No | No |
| Uploaded picture, credit or debit card | `veritas_card` | Yes, and the list says so | Yes, and the list says so | No | No |
| **Uploaded picture, gift or transit card** (WAL-6.3a) | `veritas_card`, always null in a file | **Never**, and the list says so | **Never**, and the list says so | **Never** | **Never** |
| Printed date | `veritas_card` | Yes | Yes | No | Note line, gift and transit only |
| Last four, name on the card | `veritas_card` | Yes, and the list says so | Yes, and the list says so | No | **Never in a note** |
| Set-asides | `veritas_card_move` | Yes | Yes | No | As budget amounts |
| **Number, PIN** | **`card_secrets`, native only** | **Never** | **Never** | **Never** | **Never** |
| Password salt and settings | `card_vault`, native only | Never | Never | Never | Never |

### 8.3 Numbers and PINs

- **EXA-14** The encrypted number and PIN go in their own native table, `card_secrets (card_id, nonce, ciphertext)`. They must **not** be columns of `veritas_card`. Settled as WAL-5.1a. Everything in a `veritas_*` table is exported by design, so a secret there would be one forgotten filter away from an Actual zip, and from someone's sync server.
- **EXA-15** `BudgetData` never holds a secret. The Actual writer, the JSON writer, the snapshot and the AI bridge all read `BudgetData`, so none of them can reach one. The session reads `card_secrets` only to unlock a card.
- **EXA-16** On return a gift card is a gift card again, and its number reads "Add the number again". The number stays in the `.veritas` file it was typed into.

Other places a number could get out:

| Place | Risk | What to do |
|---|---|---|
| Automatic Actual backup | Same export path | Covered by EXA-15 |
| `.veritas` files, their backups and snapshots | They hold the encrypted form, by design | Say so where the password is set |
| Erased numbers | SQLite can leave old bytes in the file's free space | `PRAGMA secure_delete = ON` for the document, checked by a test |
| Undo | An undone erase needs the encrypted bytes | Keep them in memory only, or make erasing final and say so |
| Card and account names, payees | A person can type a number there | WAL-6.6 refuses 8 or more digits in a card's name |
| Notes, and text pasted into Magic Money | The person's own text, exported as written | Can't be caught. The Wallet's form should be the easy place to put a number |
| Errors and logs | Names of things only, by id (`va/native.rs:160-206`) | Keep it so for `card_secrets` |

### 8.4 When it was edited in Actual

| In Actual | In Veritas |
|---|---|
| Renamed | The account's name wins |
| Closed | Put away. If it still has a balance, show the balance and say so |
| Reopened | Brought back |
| Moved off budget, or deleted | The card is kept, not applied, and the audit reports it (WAL-8) |
| A purchase added or changed | Counted as it is. Its set-aside isn't redone (GC-2.6) |
| A row with a set-aside deleted, split or moved off its card | The budget stays as Actual shows it. The set-aside is dropped, so a later edit can't undo it twice, and the summary says what to move. EXP-6.4 |

## 9. Tests

What exists: `replay_equals_today.rs` and `store_trait.rs` write rows of nearly every kind. `edited_export.rs` puts a file through the real Actual. Whole trips from one Veritas file to another cover account pictures, emoji, import sources, suggestions and valuations.

What doesn't, as whole trips: goals with every column set, loan parts, tax tags, bill details, widget overrides, what-ifs and upgrade records. No test edits any of gaps 2, 3 or 4 in Actual.

| Test | Fails when |
|---|---|
| **The guard** (below) | Someone adds a column with no line in section 12 |
| **Every column comes back.** Fill every column of every `veritas_*` table with a value that isn't its default, export, import, compare. The list of columns comes from the schema, so an unfilled one fails too | A column is written and not read, or read and not written |
| **The same, through Actual.** Add those rows to `edited_export.rs` | Actual changes one |
| **Edits in Actual.** Rename a tag, unhide an archived envelope and a closed goal, change and remove `#goal`, edit and remove a note line, rename a bill, restart a paused one, close a gift card | A rule in 4.2 breaks |
| **Figures don't move.** Export with note lines, names and ids, apply templates in Actual, and compare every budget cell with an export without them | EXA-1 breaks |
| **Twice is the same as once.** Export, import, export | A note line doubles |
| **The list is complete.** For a budget with one of everything, each `veritas_*` table that isn't empty has a line in the review or is marked "no line" in section 12 | A loss goes unsaid |
| **No secret gets out.** A card with a known number, PIN and ciphertext; search the unzipped bytes of every export, the snapshot and the bridge for all three | WAL-6.3 breaks |

### The guard

`crates/veritas-actual/tests/export_audit.rs`:

1. Run `contracts/veritas-schema-v1.sql` and every file in `crates/veritas-store/src/schema/` in memory.
2. List each `table.column` with `pragma_table_info`, and each `SettingKey::ALL` id.
3. Read section 12 of this file. A line in 12.1 and 12.2 is `` - `table`: `column`, `column` → answer ``. In 12.3 the names are setting ids.
4. Fail on a column with no line, naming it: "`veritas_goal.photo` isn't in docs/export-audit.md. Say what happens to it on export." Fail on a line with no column unless it says `(to add)`, on a stored column still marked `(to add)`, and on a column listed twice.

It needs no new dependency. Settings kept by the Swift app can't be reached from Rust. A small Swift test can hold the list in 12.4 against the keys the app declares.

## 10. The work, in chunks

Each is one branch.

| Chunk | What | Size | Gaps |
|---|---|---|---|
| **A. Tests first** | The guard, every column, the same through Actual | Small. Tests only | 13 |
| **B. The review** | Loss lines from the core for Actual, the review before saving, longer lists for CSV, YNAB and OFX, `category_id` in `budget.csv` | Medium. Core, bridge, one screen that exists, copy | 5, 12 |
| **C. Coming back right** | Tag ids, unhide, `#goal`, paused, bank ids, budget name, date settings, import summary lines | Medium. Core only, two new columns. **Fred reviews** | 2, 3, 4, 6, 7 |
| **D. Statement pages into the file** | 7.1. The rename fix can go first, by itself, and is small | Medium. New native tables and a schema version, then the app's settings code | 1 |
| **E. Readable in Actual** | Note lines, bill names | Medium to large. The most rules, so after A | 8, 10, 11 |
| **F. JSON** | 7.4 | Small for the export half. Medium with opening one | 9 |
| **G. The Wallet** | Section 8 | Part of building the Wallet, not after it. `card_secrets` and the secret test come first | |

Order: the rename fix from D, then A, C, D, B, E, F. A small first version of B, the list with today's behavior, could ship before the rest. C and D each need a new schema number, and `ws/bills-r4` has 8 and `ws/reports-r4` has 9, so they start after those merge. Both branches also edit `contracts/veritas-schema-v1.sql`.

## 11. Decisions

**Settled on 2026-12-26.** Ryan said yes to the note lines with a switch on the export screen (1, 2), filling in empty bill names (3), keeping suggestions, pictures and saved CSV columns in the Actual file and saying so first (5, 8), and moving statement pages and pins into the `.veritas` file (6). Rows 4, 7 and 9 follow the recommendation. Fred's six rulings are EXP-6 in `docs/finance/import-export.md`. Where they differ from the tables below, EXP-6 wins.

### Ryan

| # | Question | Recommendation |
|---|---|---|
| 1 | Add a `Veritas:` line to notes in an Actual export (4.3)? It's the only way a goal date or loan rate can be read there, and it does put text in people's notes | **Yes, on by default**, named in the review, with a switch there. The switch is a new setting, so it's yours to approve |
| 2 | Should that line cover tax buckets and savings or debt paydown envelopes too? That could be a line on many envelopes | **Yes for tax buckets and kinds a person set.** Say no if it feels like clutter |
| 3 | Fill in a bill's empty name in Actual (7.3)? It changes MIG-6.5 | **Yes**, with the three checks |
| 4 | Write `#goal` for adopted goals too? MIG-4.5 made that a box, off by default | **Keep it off, and put the target on the note line** with the date. That changes no goal display in Actual |
| 5 | Suggestions, saved CSV columns, pictures and Revert records are in the Actual file today. Keep them in? | **Keep them**, and say so. You asked for lossless, and leaving them out would lose them |
| 6 | Move statement pages and pins into the `.veritas` file (7.1)? Statement pages were kept out on purpose | **Yes**. They hold text people wrote |
| 7 | Open a Veritas JSON file in the app? | **Yes**, after the rest. Until then, say it can't be opened |
| 8 | Last four digits and name on a card: in the Actual and JSON files? | **Yes, in the table and named in the review.** Never in a note, CSV, YNAB or OFX |
| 9 | Write your date format and first day of the week to Actual when it has none? | **Yes** |

### Fred confirmed, as EXP-6

| Question | Recommendation |
|---|---|
| A `#goal` edited in Actual becomes the target. Does a reached goal go back to active? | Yes to both. D71 already does that for a target changed here |
| Making a closed goal's envelope visible in Actual reopens the goal | Yes, as Reopen does. What it released stays where it went |
| A tag renamed in Actual keeps its tax bucket | Yes |
| The words for kinds and tax buckets on a note line | Use the names the app shows. Claim nothing about tax |
| A gift card row deleted in Actual: drop its set-aside and leave the budget | Yes |
| The number and PIN in their own table, changing WAL-5.1 | Yes. No figure depends on them |

## 12. Every column

The guard test (section 9) reads this list. Add a line here with the column. `(to add)` after the names means the column isn't in the schema yet. "List only" means the review names it and nothing else is done.

### 12.1 In the export: `veritas_*`

- `veritas_account_identity`: `account_id` → key
- `veritas_account_identity`: `emoji`, `logo` → comes back. Not shown in Actual. List only
- `veritas_account_identity`: `image` → comes back. Not shown in Actual. List says pictures are in the file
- `veritas_account_interest`: `account_id` → key
- `veritas_account_interest`: `active`, `posting`, `interest_day`, `paid_every`, `compounding`, `loan_method`, `category_id`, `accrue_from`, `periods_from`, `unpaid_at_start`, `unpaid_asked_on`, `rate_check_months`, `rate_confirmed_on`, `remind_on`, `known_balance`, `known_balance_on`, `earlier_balance`, `earlier_balance_on`, `left_unpaid`, `left_unpaid_on`, `last_paid_on`, `first_due_on`, `interest_included_through`, `set_up_paid_on` → comes back. Not shown in Actual. List says so (INT-13)
- `veritas_account_meta`: `account_id` → key
- `veritas_account_meta`: `kind`, `label` → comes back. Not shown in Actual. List only
- `veritas_account_meta`: `loan_rate_bps` → written at export for loans, today's rate in basis points, only for reading. Read on import when `veritas_account_rate` has nothing for the account (INT-2.3)
- `veritas_account_meta`: `loan_payment`, `loan_payment_day`, `lender` → comes back. Not shown in Actual. Note line (4.3)
- `veritas_account_meta`: `valuation_cadence` → comes back. Not shown in Actual. List only
- `veritas_account_rate`: `account_id`, `effective_from` → key
- `veritas_account_rate`: `rate_e8`, `basis`, `waives_unpaid` → comes back. Actual doesn't show rate history. List says so, and today's rate is in a loan's note line (4.3)
- `veritas_ai_proposal`: `id`, `source`, `received_at`, `text` → comes back. Not shown in Actual. List says suggestions are in the file
- `veritas_ai_proposal_decision`: `proposal_id`, `change_id`, `decision` → comes back. Not shown in Actual. Same line
- `veritas_asset_valuation`: `id`, `account_id`, `date`, `value`, `source`, `note`, `needs_review`, `previous_value`, `release`, `exported_id`, `created_at` → comes back. Actual shows the row it makes (VAL-11)
- `veritas_bill_occurrence`: `schedule_id`, `date` → key
- `veritas_bill_occurrence`: `amount`, `paid_from` → comes back. Actual uses the bill's usual amount and counts a date paid in part as paid. List says so (XL17, XL18)
- `veritas_bill_payment`: `transaction_id`, `schedule_id`, `date`, `through`, `undivided` → comes back. Actual shows the row, and links it by its own `schedule`. No line needed
- `veritas_card`: `id` → key
- `veritas_card`: `kind`, `account_id`, `name`, `design`, `colorway`, `expiry`, `sort_order`, `category_id`, `follows_purchases` → comes back. Not shown in Actual. List only
- `veritas_card`: `put_away_on` → comes back. Actual shows the account as closed, when the card has one. List only
- `veritas_card`: `last_four`, `name_on_card` → comes back. Not shown in Actual. List says they're in the file
- `veritas_card`: `picture` → a credit or debit card's comes back, and the list says pictures are in the file. **A gift or transit card's is never exported** (WAL-6.3a), and the list says so
- `veritas_card_move`: `transaction_id` → key
- `veritas_card_move`: `account_id`, `other_account_id`, `category_id`, `other_category_id`, `month`, `amount`, `owed` → comes back. Actual shows the budget amounts. No line needed
- `veritas_category_emoji`: `category_id`, `emoji` → comes back. Not shown in Actual. List only
- `veritas_category_meta`: `category_id` → key
- `veritas_category_meta`: `kind`, `tax_bucket` → comes back. Not shown in Actual. Note line (4.3)
- `veritas_export_note`: `note_id` → key
- `veritas_export_note`: `line`, `before`, `declined` → the `Veritas:` line an export added to a note, what was there before, and whether the person changed or deleted it since (4.3). Read on import. Nothing to say about it
- `veritas_category_meta`: `archived_on` → comes back. Actual shows it as hidden. Cleared when Actual says visible (4.2)
- `veritas_goal`: `id`, `category_id` → key
- `veritas_goal`: `target_cents` → comes back. Actual shows the `#goal` line when there is one. List only when there isn't. An edit there wins (4.2)
- `veritas_goal`: `target_date` → comes back. Not shown in Actual. Note line (4.3)
- `veritas_goal`: `icon`, `color` → comes back. Not shown in Actual. List only
- `veritas_goal`: `status`, `reached_month`, `closed_month`, `released_to_category_id`, `released_cents` → comes back. Actual shows a closed goal as hidden (4.2)
- `veritas_goal`: `activity_seen_through`, `activity_seen_total`, `close_month_dismissed_available` → comes back. No line needed
- `veritas_goal`: `exported_hidden`, `goal_line_count`, `goal_line_cents` → what the envelope's own hidden flag and `#goal` line were at export, so an edit in Actual can be told apart (EXP-6.1, EXP-6.2). Read on import, never kept
- `veritas_goal`: `created_at` → set at export. Nothing reads it
- `veritas_import_source`: `external_id` → comes back. Also goes to `transactions.financial_id` when empty (7.2)
- `veritas_import_source`: `transaction_id`, `provider`, `account_id`, `fingerprint`, `batch_id` → comes back. Not shown in Actual. No line needed
- `veritas_interest_period`: `account_id`, `period_end` → key
- `veritas_interest_period`: `period_start`, `status`, `transaction_id`, `computed`, `holds_from`, `holds_through`, `took_unpaid` → comes back. Actual shows the row. No line needed
- `veritas_interest_span`: `account_id`, `starts` → key
- `veritas_interest_span`: `until`, `capitalizes_on`, `reason`, `asked_paying` → comes back. Actual shows the interest rows. No line needed
- `veritas_unpaid_figure`: `id`, `account_id`, `never_paid`, `day`, `figure`, `status`, `computed`, `transaction_id` → comes back. Actual shows the entry. No line needed
- `veritas_loan_payment_part`: `id`, `payment`, `line`, `part`, `loan_id`, `computed`, `tombstone` → comes back. Actual shows the split. List only
- `veritas_meta`: `key`, `value` → comes back. `schema_version` is bookkeeping. Keys are in 12.3
- `veritas_migration_applied`: `applied_at` → set at export. Nothing reads it
- `veritas_migration_applied`: `item_key`, `prior` → comes back. Not shown in Actual. List says earlier versions are in the file
- `veritas_pin`: `pin`, `position` → comes back. Not shown in Actual. List only
- `veritas_report_card`: `id`, `page_id`, `kind`, `x`, `y`, `width`, `height`, `name`, `period`, `removed` → comes back. Not shown in Actual. List only
- `veritas_scenario`: `id`, `name`, `sort_order`, `created_at` → comes back. Not shown in Actual. List only
- `veritas_scenario_event`: `id`, `scenario_id`, `kind`, `account_id`, `category_id`, `goal_id`, `amount`, `percent_bp`, `on_date`, `start_month`, `end_month`, `every_months`, `every_weeks` → comes back. Not shown in Actual. List only
- `veritas_schedule_meta`: `schedule_id` → key
- `veritas_schedule_meta`: `paused` → comes back. Actual shows it as completed. List says so. Cleared when Actual says live (4.2)
- `veritas_schedule_meta`: `exported_name` → the name an export gave a schedule that had none, so import can clear it again (7.3). Read on import, never kept
- `veritas_schedule_meta`: `display_name` → comes back. Fills an empty name in Actual (7.3)
- `veritas_schedule_meta`: `icon` → comes back. Not shown in Actual. List only
- `veritas_schedule_meta`: `image` → comes back. Not shown in Actual. List says pictures are in the file
- `veritas_schedule_meta`: `filed_as` → comes back. Not shown in Actual. List only
- `veritas_statement_packet`: `year`, `content` → comes back. Not shown in Actual. List only, and list says packets are in the file
- `veritas_tax_tag`: `tag`, `bucket` → comes back, under the new name when the tag is renamed in Actual (EXP-6.3). Not shown in Actual. List only
- `veritas_tax_tag`: `tag_id` → the tag's id at export, so a rename can be told apart. Read on import, never kept
- `veritas_transaction_meta`: `transaction_id` → key
- `veritas_transaction_meta`: `adjustment` → comes back. Actual shows its own note
- `veritas_transaction_meta`: `needs_actual` → comes back. No line needed
- `veritas_widget_override`: `created_at` → set at export. Nothing reads it
- `veritas_widget_override`: `widget_id`, `native_type`, `native_meta`, `fingerprint` → comes back. Actual shows its own card. No line needed

### 12.2 In the working file

Each line says where the table goes: to a table of Actual's, or to its `veritas_*` twin, whose line in 12.1 is the answer.

- `account_groups`: `id`, `name`, `sort_order`, `tombstone` → Actual's `account_groups`
- `account_identities`: `account_id`, `emoji`, `logo`, `image` → `veritas_account_identity`
- `account_interest`: `account_id`, `active`, `posting`, `interest_day`, `paid_every`, `compounding`, `loan_method`, `category_id`, `accrue_from`, `periods_from`, `unpaid_at_start`, `unpaid_asked_on`, `rate_check_months`, `rate_confirmed_on`, `remind_on`, `known_balance`, `known_balance_on`, `earlier_balance`, `earlier_balance_on`, `left_unpaid`, `left_unpaid_on`, `last_paid_on`, `first_due_on`, `interest_included_through`, `set_up_paid_on` → `veritas_account_interest`
- `account_rates`: `account_id`, `effective_from`, `rate_e8`, `basis`, `waives_unpaid` → `veritas_account_rate`
- `account_treatment`: `account_id`, `kind`, `label`, `valuation_cadence` → `veritas_account_meta`
- `accounts`: `id`, `name`, `off_budget`, `closed`, `group_id`, `sort_order`, `tombstone`, `last_reconciled` → Actual's `accounts`
- `actual_account_types`: `account_id`, `type` → Actual's own `accounts.type`. Read only, so it goes back unchanged
- `ai_proposal_decisions`: `proposal_id`, `change_id`, `decision` → `veritas_ai_proposal_decision`
- `ai_proposals`: `id`, `source`, `received_at`, `text` → `veritas_ai_proposal`
- `asset_valuations`: `id`, `account_id`, `date`, `value`, `source`, `note`, `needs_review`, `previous_value`, `release`, `created_at` → `veritas_asset_valuation`
- `bill_occurrences`: `bill_id`, `date`, `amount`, `paid_from` → `veritas_bill_occurrence`
- `bill_payments`: `transaction_id`, `bill_id`, `date`, `through`, `undivided` → `veritas_bill_payment`
- `bills`: `schedule_id`, `paused`, `display_name`, `icon` → `veritas_schedule_meta`
- `bills`: `image`, `filed_as` → `veritas_schedule_meta`
- `budget`: `id`, `budget_type`, `number_format`, `hide_fraction`, `hide_fraction_pref`, `currency_code`, `symbol_position`, `symbol_space` → Actual's `preferences`
- `budget_cells`: `month`, `category_id`, `budgeted`, `carryover`, `goal`, `long_goal` → Actual's `zero_budgets` or `reflect_budgets`
- `card_moves`: `transaction_id`, `account_id`, `other_account_id`, `category_id`, `other_category_id`, `month`, `amount`, `owed` → `veritas_card_move`
- `card_secrets`: `card_id`, `field`, `nonce`, `ciphertext` → **never exported**, encrypted or not (WAL-6.3). No export reads the table
- `card_vault`: `id`, `version`, `salt`, `memory_kib`, `passes`, `lanes`, `nonce`, `wrapped_key` → **never exported**. No export reads the table
- `cards`: `id`, `kind`, `account_id`, `name`, `design`, `colorway`, `expiry`, `sort_order`, `category_id`, `follows_purchases`, `last_four`, `name_on_card`, `put_away_on` → `veritas_card`
- `cards`: `picture` → `veritas_card` for a credit or debit card. **Never exported** for a gift or transit card (WAL-6.3a)
- `categories`: `id`, `name`, `group_id`, `is_income`, `hidden`, `sort_order`, `tombstone` → Actual's `categories`
- `category_emoji`: `category_id`, `emoji` → `veritas_category_emoji`
- `category_groups`: `id`, `name`, `is_income`, `hidden`, `sort_order`, `tombstone` → Actual's `category_groups`
- `category_mapping`: `id`, `target_id` → Actual's `category_mapping`
- `category_meta`: `category_id`, `kind`, `tax_bucket`, `archived_on` → `veritas_category_meta`
- `category_templates`: `category_id`, `goal_def`, `template_settings` → Actual's `categories.goal_def` and `template_settings`. Read only. A difference refuses the export
- `custom_reports`: `id`, `name`, `start_date`, `end_date`, `date_static`, `date_range`, `mode`, `group_by`, `balance_type`, `show_empty`, `show_offbudget`, `show_hidden`, `show_uncategorized`, `selected_categories`, `graph_type`, `conditions`, `conditions_op`, `metadata`, `interval`, `color_scheme`, `tombstone`, `include_current`, `sort_by`, `trim_intervals`, `show_trend_lines` → Actual's `custom_reports`
- `dashboard_pages`: `id`, `name`, `tombstone`, `sort_order` → Actual's `dashboard_pages`
- `document`: `id`, `budget_id`, `generation`, `lineage`, `saved_by`, `saved_at` → about this file, not the budget. Not exported, and a new import gets new ones
- `goals`: `id`, `category_id`, `target`, `target_date`, `icon`, `color`, `status`, `reached_month`, `closed_month`, `released_to_category_id`, `released`, `activity_seen_through`, `activity_seen_total`, `close_month_dismissed_available` → `veritas_goal`
- `account_unpaid_figures`: `id`, `account_id`, `never_paid`, `day`, `figure`, `status`, `computed`, `transaction_id` → `veritas_unpaid_figure`
- `budget_pins`: `pin`, `position` → `veritas_pin`
- `holds`: `month`, `amount` → Actual's `zero_budget_months`
- `import_sources`: `transaction_id`, `provider`, `account_id`, `external_id`, `fingerprint`, `batch_id` → `veritas_import_source`
- `interest_periods`: `account_id`, `period_end`, `period_start`, `status`, `transaction_id`, `computed`, `holds_from`, `holds_through`, `took_unpaid` → `veritas_interest_period`
- `interest_spans`: `account_id`, `starts`, `until`, `capitalizes_on`, `reason`, `asked_paying` → `veritas_interest_span`
- `loan_payment_parts`: `id`, `payment_id`, `line_id`, `part`, `tombstone`, `loan_id`, `computed` → `veritas_loan_payment_part`
- `loan_terms`: `account_id`, `payment`, `payment_day`, `lender` → `veritas_account_meta`
- `migration_applied`: `item_key`, `prior` → `veritas_migration_applied`
- `notes`: `id`, `note` → Actual's `notes`
- `origin`: `bytes` → the Actual file the export starts from
- `origin`: `sha256`, `file` → bookkeeping for the original file
- `payee_mapping`: `id`, `target_id` → Actual's `payee_mapping`
- `payees`: `id`, `name`, `transfer_account_id`, `favorite`, `learn_categories`, `tombstone` → Actual's `payees`
- `report_cards`: `id`, `page_id`, `kind`, `x`, `y`, `width`, `height`, `name`, `period`, `removed` → `veritas_report_card`
- `rules`: `id`, `stage`, `conditions_op`, `conditions`, `actions`, `tombstone` → Actual's `rules`
- `scenario_events`: `position` → not exported. Events are read back in id order (D50)
- `scenario_events`: `scenario_id`, `id`, `kind`, `on_date`, `account_id`, `category_id`, `goal_id`, `amount`, `percent_bp`, `start_month`, `end_month`, `every_months`, `every_weeks` → `veritas_scenario_event`
- `scenarios`: `id`, `name`, `sort_order`, `created_at` → `veritas_scenario`
- `schedule_date_writes`: `seq`, `schedule_id`, `kind`, `next_date` → replayed into `schedules_next_date`
- `schedule_json_paths`: `schedule_id`, `payee`, `account`, `amount`, `date` → Actual's `schedules_json_paths`
- `schedules`: `id`, `name`, `rule_id`, `posts_transaction`, `completed`, `next_date`, `tombstone` → Actual's `schedules` and `schedules_next_date`
- `settings`: `key`, `value` → `veritas_meta`
- `statement_packets`: `year`, `content` → `veritas_statement_packet`
- `tags`: `id`, `name`, `color`, `description`, `hidden`, `tombstone` → Actual's `tags`
- `tax_tags`: `tag`, `bucket` → `veritas_tax_tag`
- `transaction_meta`: `transaction_id`, `adjustment`, `needs_actual` → `veritas_transaction_meta`
- `transactions`: `id`, `account_id`, `date`, `amount`, `payee_id`, `imported_payee`, `category_id`, `notes`, `cleared`, `reconciled`, `split`, `parent_id`, `transfer_id`, `schedule_id`, `starting_balance`, `sort_order`, `tombstone`, `split_error` → Actual's `transactions`
- `widget_overrides`: `widget_id`, `native_type`, `native_meta`, `fingerprint` → `veritas_widget_override`
- `widgets`: `id`, `kind`, `width`, `height`, `x`, `y`, `meta`, `page_id`, `tombstone` → Actual's `dashboard`

`schema_migrations` belongs to the store and holds no budget data.

### 12.3 Settings in the file

- `settings`: `entity_name` → comes back. Not shown in Actual. List only
- `settings`: `migration.offered`, `migration.dismissed`, `amount_scale` → comes back. No line needed
- `settings`: `import.csv.mappings` → comes back. Not shown in Actual. List only
- `settings`: `paycheck.typical_deposit` → retired. A file that has it opens without it

### 12.4 Settings on this Mac

Not in the `.veritas` file, and not in any export.

- About one budget, to move into the file (7.1) → `statementPackets`, `sidebarPins`
- About one budget, staying here → `collapsedBudgetGroups`, `registerColumnWidths`, `backupFolderBookmarks`, `backupSchedules`, `snapshotRetentions`, `setupPendingBudgets`, `dismissedNotices`, `ai.bridge.<budget id>.on`, `ai.bridge.<budget id>.choices`
- To Actual when it has none (5.10) → `dates.format`, `dates.weekStart`
- Whole app → `backupFolderBookmark`, `recentDocuments`, `dates.fiscalYearStart`, `sidebar.order`, `sidebar.hidden`, `sidebar.startScreen`, `budget.defaultMonth`, `budget.lastViewedMonth`, `budget.monthCount`, `budget.showsSpent`, `budget.showsBars`, `budget.showsHidden`, `budget.dense`, `budget.groupsStartCollapsed`, `bills.showDetails`, `billsEndedExpanded`, `nudges.billReminders`, `nudges.billReminderDays`, `celebrate.goalReached`, `celebrate.monthCovered`, `celebrateToBudgetZero`, `seasonal.*`, `experienceLevel`, `details.*`, `appearance`, `accent`, `accentCustom`, `appIcon`, `onboardingSeen`, `tourFinished`, `LaunchSplashDrawnOn`, `bills.recentEmoji`, `reports.lastTab`

The whole app's settings aren't kept by budget, and `ai.bridge`'s go by the budget's id. The rest are kept under the budget's file path. Once a budget is removed from this Mac they wait under its id until its file is opened again. While they move, they're all in `budgetSettingsMoveUnderWay` too, so a crash can't split them.
