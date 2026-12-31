# Tax buckets (R-REP-8, D13)

Status: draft for Gate 0. Owner: Fred. Builds on classification.md (CLS-n).

Scope (D13): a summary export that helps hand clean numbers to tax software or an accountant. Veritas does not map to form lines, does not estimate liability, and does not say that anything is deductible or taxable. This file contains no dollar limits, rates or thresholds on purpose. If one is ever added, it must name its tax year and cite a primary source (IRS or equivalent) that was actually read.

## TAX-1 Definitions

| Term | Meaning |
|---|---|
| Bucket | A fixed label for a group of amounts the user wants totaled (TAX-2). |
| Tax year | The calendar year of the row's `date` (civil date). Year-end is Dec 31, not a fiscal year. |
| Category bucket | `veritas_category_meta.tax_bucket`, set on a category. Applies to every row in it. |
| Transaction tag | A tag in the row's own `notes`, parsed exactly as Actual's `extractTagsFromText` (`reference/actual/packages/loot-core/src/shared/tags.ts:34-48`): every match of `(?<!#)#([^#\s]+)`. A tag ends at whitespace or the next `#`, so `#medical#rx` is two tags. `##x` is an escape and is not a tag. Case-sensitive. Words without `#` are not tags (`extractTagsForFilter` at `:6-19` is a different function, for filters, and is not the parser here). The tag text excludes the `#`. |
| Tag mapping | `veritas_tax_tag(tag, bucket)`: which tags mean which bucket. A tag with no mapping is ignored. |
| Counted amount | A row's signed contribution to a bucket total (TAX-4). |

## TAX-2 Bucket list

| Bucket id | Label | Direction |
|---|---|---|
| `w2_income` | W-2 income | inflow |
| `interest_income` | Interest income | inflow |
| `business_income` | Business income | inflow |
| `business_expense` | Business expenses | outflow |
| `charitable` | Charitable giving | outflow |
| `medical` | Medical | outflow |
| `education` | Education | outflow |
| `hsa` | HSA contributions | outflow |
| `retirement_contribution` | Retirement contributions withheld | outflow |
| `taxes_withheld` | Taxes withheld from pay | outflow |
| `none` | No tax bucket (override only) | - |

`taxes_withheld` holds income tax and payroll tax withheld from paychecks (CLS-10). The category name in the detail file shows which kind. `retirement_contribution` holds pre-tax retirement deductions. Both are new buckets beyond the PLAN's example list. "Business" is split into income and expense so each total has one natural direction. Labels say what the user tagged, never what is deductible. `none` is an override: a tag mapped to `none` removes a row from its category's bucket.

## TAX-3 Which rows count, and precedence

1. Only rows with `leg != mirror` and kind `income`, `expense`, `debt_principal` or `savings_contribution` are eligible. Rows of kind `internal_transfer`, `starting_balance` and `adjustment` are never counted, even if tagged. (An HSA contribution is a transfer to an off-budget account with a `savings` category, so it is eligible through its on-budget leg. Its mirror leg is skipped, so nothing is double counted.)
2. A split parent is never counted. Each child is evaluated on its own category and its own notes. Tags on the parent's notes do not flow to the children.
3. **Precedence for one row:**
   1. Transaction tags: collect the mapped buckets of every tag in the row's notes. If any tag maps to `none`, the row is excluded, whatever the other tags say (an explicit exclusion beats everything).
   2. Otherwise, if exactly one distinct bucket, that is the row's bucket (`source = tag`). If two or more distinct buckets, the row is a **conflict**: excluded from totals, listed under "Needs a decision" in the PDF and as rows in the detail CSV with `bucket = conflict`.
   3. Otherwise the category's bucket (`source = category`).
   4. Otherwise not counted.
4. The same bucket reached through two tags counts once.
5. Tag over category, always: a pharmacy purchase in Groceries tagged `#medical` counts as medical, and the category has no bearing.
6. **Unknown bucket ids.** A bucket id that is not in TAX-2, in a tag mapping or in a category's `tax_bucket`, is ignored as if it were not set. What happens to the row:
   - Tag mapped to an unknown id: that tag is treated as unmapped. Precedence continues with the row's other tags, then the category's bucket. If nothing else gives it a bucket, the row is not counted.
   - Category with an unknown `tax_bucket`: the category has no bucket. A mapped tag can still give the row one. Otherwise the row is not counted.
   - An unknown id never makes a row a conflict and is never counted as a bucket of its own.
   - The audit (R-REL-2) reports every unknown id so the user can fix it. The report is informational only: it never makes the budget read-only and never blocks an export (only corruption refuses).

7. **Merged categories.** The category of a row is the row's category resolved through `category_mapping` (CLS-1). Its bucket is the bucket of that resolved category. A merged-away category's own `tax_bucket` plays no part, and nothing is copied or written on a merge. A category deleted with no transfer target keeps its own bucket, because it resolves to itself (CLS-1).

## TAX-4 Sign convention

`amount` is Actual's signed value. `counted_cents`:

| Bucket direction | counted_cents |
|---|---|
| inflow | `amount` |
| outflow | `-amount` |

Positive counted means "adds to this bucket". A refund in an outflow bucket is negative counted and reduces the total. Bucket total = sum of `counted_cents` for the tax year. A total may be negative. It is shown as negative with a note, never clamped to 0. The note sits under the bucket's total, in a neutral tone (never the overspent tone, ST-10.4), and reads "Refunds and reversals add up to more than what was counted." It is the same for inflow and outflow buckets. The CSV is unchanged: `total_cents` stays negative. Example, in cents: purchases of -5000 tagged `#medical` count +5000, and a refund of +6500 tagged `#medical` counts -6500, so `medical` reads -1500, shown as `-15.00` with the note.

## TAX-5 CSV (UTF-8, no BOM, LF line endings, RFC 4180 quoting, header row)

**Summary file** `veritas-tax-summary-<year>.csv`, one row per bucket that has at least one counted row, sorted by bucket id:

| Column | Content |
|---|---|
| `tax_year` | `2027` |
| `bucket` | bucket id |
| `direction` | `inflow` or `outflow` |
| `total_cents` | integer, signed |
| `total` | same value as a decimal string, formatted from the integer (never from a float), `-` prefix if negative. It has 2 decimal places for every currency, because every stored amount has 2 implied decimals (CLS-12.3, CLS-12.15) and a CSV never rounds. A 2-place budget: `13000` is `130.00`. A 0-place budget: `50000` is `500.00` (the screen shows `¥500`) |
| `transaction_count` | number of counted rows |

**Detail file** `veritas-tax-detail-<year>.csv`, one row per counted or conflicting row (split children, not parents), sorted by bucket, then date, then id:

| Column | Content |
|---|---|
| `tax_year` | year |
| `bucket` | bucket id, or `conflict` |
| `source` | `tag` or `category` |
| `date` | `YYYY-MM-DD` |
| `account` | account name |
| `payee` | payee name after payee mapping. For a transfer row, the other account's name, as Actual's `v_payees` shows it |
| `category` | the mapped category's plain name, with no prefix (hidden, archived and deleted categories are shown as-is) |
| `category_status` | empty for an active category, otherwise `hidden`, `archived` or `deleted`, so the label is kept without changing the name |
| `amount_cents` | Actual-signed integer |
| `counted_cents` | per TAX-4 (empty for conflicts) |
| `notes` | the row's notes |
| `transaction_id` | the row's id |
| `parent_id` | split parent id, or empty |

For text columns only, a cell that begins with `=`, `+`, `-` or `@` is written with a leading single quote so spreadsheets do not run it as a formula. Numeric columns are never altered.

PDF copy: the title is "Tax summary". The PDF opens on a Veritas cover with the title, the tax year and the entity, and closes on a back page that reads "Organized from your own envelopes and tags. Not tax advice." once, in place of a footer on every page. No line uses "deductible", "taxable" or "owed".

## TAX-6 Invariants

1. For each bucket, `total_cents` equals the sum of `counted_cents` of its detail rows. This is the §10 acceptance test.
2. Detail rows with a non-conflict bucket appear exactly once. A mirror leg never appears.
3. Reclassifying a category's kind (CLS-3) never changes a tax total unless it changes which rows are eligible under TAX-3.1.

## TAX-7 Worked examples (tax year 2027)

| Case | Rows | Expected |
|---|---|---|
| T-1 Category bucket and refund | Category "Donations" bucket `charitable`: -10000, -5000, +2000 (refund) | `charitable` total 13000, count 3 |
| T-2 Tag over category | Groceries (no bucket) row -3000 with notes `#medical`, mapping `medical` | `medical` total 3000, `source = tag` |
| T-3 Tag removes a category's bucket | "Donations" row -4000 with notes `#notax`, mapping `none` | Row not counted. `charitable` unchanged |
| T-4 Conflict | Row -2500, notes `#medical #education` | Not in any total. Detail row `bucket = conflict`, `counted_cents` empty |
| T-5 Same bucket twice | Notes `#medical #rx`, both map to `medical`, amount -1000 | `medical` +1000, counted once |
| T-6 HSA transfer | CHK -20000 transfer to off-budget HSA, `savings` category, notes `#hsa` | `hsa` total 20000. The HSA account's +20000 mirror row is absent from the detail |
| T-7 Interest income | CHK +1234 in income category "Interest", bucket `interest_income` | `interest_income` total 1234 |
| T-8 Year boundary | Donations -5000 on 2027-12-31, -7000 on 2028-01-01 | 2027 `charitable` 5000. 2028 `charitable` 7000 |
| T-9 Split | Parent -10000: child -6000 category "Donations", child -4000 Groceries, parent notes `#medical` | `charitable` 6000. Parent tag ignored. Nothing in `medical` |
| T-10 Negative total | Donations only +2000 (refund) in the year | `charitable` -2000, shown negative |
| T-11 Starting balance and adjustment | Tagged rows of those kinds | Not counted (TAX-3.1) |
| T-13 Tag grammar | Notes `#medical#rx`, mapping `medical` only | Two tags, `medical` and `rx`. `rx` has no mapping and is ignored. Counted in `medical`. Notes `##medical` has no tag |
| T-14 `none` beats other tags | Notes `#medical #notax`, `notax` maps to `none` | Excluded, not a conflict |
| T-15 Gross paycheck (CLS-10 example C-16) | Gross +400000 (category bucket `w2_income`), federal -50000, state -20000, FICA -30600 (category bucket `taxes_withheld`), 401k transfer -40000 (`retirement_contribution`), HSA transfer -10000 (`hsa`), premium -15000 (no bucket) | `w2_income` 400000. `taxes_withheld` 100600. `retirement_contribution` 40000. `hsa` 10000. Premium not counted. The 401k and HSA mirror rows (+40000, +10000) are not counted |
| T-12 Business | Income category "Freelance" `business_income` +80000. Category "Supplies" `business_expense` -15000, +1000 refund | `business_income` 80000. `business_expense` 14000. No netting between them |

## TAX-8 Known limits, shown to the user

- Totals are only what was recorded. `w2_income` is the sum of the rows in that bucket. If a paycheck is not split into gross and withholding rows (CLS-10), the deposit is counted as recorded.
- The `w2_income` total always carries a note under it, on the Tax page and in the PDF, in TAX-4's neutral tone: it counts what was recorded, a paycheck recorded as one deposit counts at take-home pay, and that is usually less than the wages on a W-2. The CSVs are unchanged.
- Interest earned inside an off-budget account is an `adjustment` (CLS-4 rows 11 and 11b) and is not counted unless it is recorded in an on-budget income category. Interest Veritas records there is listed below the totals, outside them, and is in no bucket (interest.md INT-10.7).
- **Interest income** counts rows recorded in an income envelope with that bucket, in the calendar year of the row's date. Interest still waiting to be added is not counted, and the summary gives how many entries dated in the year are waiting. When counted rows are still our estimate, the summary gives their total.
- **Loan interest** reaches a bucket only when it was paid, as a payment's part whose envelope or tag has one. Interest added to a loan never does, although it is in Expenses (CLS-4 row 11a). A later payment that covers added interest is principal in these books, so in such a year the summary points to the lender's year-end statement for the interest paid.
- A refund counts where it is recorded. A refund of a tagged purchase that carries no tag of its own lands in its category's bucket (or in none), not in the bucket of the purchase. Example: a pharmacy purchase of -3000 tagged `#medical` counts +3000 in `medical`. Its refund of +1000, recorded in Groceries with no tag, counts nothing in `medical`, so `medical` reads 3000 and not 2000. Tag the refund `#medical` to net it (TAX-3.3, TAX-4).
- A merged category's rows follow the target (CLS-1). When a category with a `tax_bucket` is merged into a category with a different bucket or none, the merged rows count under the target's bucket from then on, in every tax year. The source's bucket is not copied (TAX-3.7). Veritas warns when the user confirms the merge: "{Source} is in the {A} tax bucket and {Target} is in {B}, so its history will count in {B}, past years included. Transactions tagged for a tax bucket don't change." When the target has no bucket: "{Source} is in the {A} tax bucket and {Target} isn't in one, so its history will stop counting in {A}, past years included. Transactions tagged for a tax bucket don't change." The last sentence is there because a tag beats an envelope's bucket (TAX-3.3). The warning is informational and never blocks the merge or an export. The user may set the target's bucket before confirming.
- A bucket is a label the user chose. Whether an amount affects a tax return is for the user's tax software or accountant.

## TAX-9 Setting buckets and tags

How the user assigns buckets. Nothing here changes which rows count (TAX-3) or how they are signed (TAX-4).

- **Category bucket.** A category's `tax_bucket` is one TAX-2 bucket id or clear. `none` is never stored on a category: `none` is only ever a tag meaning (TAX-2, TAX-3.3.1), so clearing a category's bucket writes no bucket.
- **Tag mapping.** A tag maps to one TAX-2 bucket id, to `none` (exclude the row, TAX-3.3.1), or is removed (the tag is then ignored, TAX-1).
- **Tag text.** The text must be non-empty, contain no whitespace (the `\s` of TAX-1's pattern) and no `#`, and is case-sensitive (TAX-1). One leading `#` the user types is stripped first, so `#medical` is saved as `medical`. `##x` is refused, because `#x` still contains `#`. Example: `Medical` and `medical` are two different tags.
- **Unknown ids are refused when written.** A bucket id that is not in TAX-2 is `Invalid` on write. TAX-3.6 only governs unknown ids found on read (a file from elsewhere), which are ignored and reported by the audit.
- **Direction.** A bucket whose direction is opposite the category's kind is allowed, with a plain note shown when it is set, never a refusal. Example: `charitable` (outflow) on an income category reads "Charitable giving counts money out. This category is income, so its rows count as negative." Tax features organize what the user chose and never judge it.
- **Savings and debt categories.** Every bucket is allowed on a `savings` or `debt_principal` category, because TAX-3.1 makes those rows eligible (an HSA contribution is a `savings` row, T-15). Refuse no combination except an unknown id.
- **Setup view.** The setup lists every category with its bucket and every tag mapping, so the user can see what each total comes from.

## TAX-10 App copy for assigning buckets

Strings the app shows where a person assigns a bucket to an envelope. They follow `.agents/VOICE.md` and TAX-1 to TAX-9. None says that anything is deductible, taxable or owed. In the app a TAX-1 "category" is an "envelope".

**Menus and pickers.** The submenu is titled "Tax Bucket". Its items are the TAX-2 labels in TAX-2 order, then "None". "None" clears the envelope's bucket and writes no bucket (TAX-9). It is checked when the envelope has no bucket. A bucket id that is not in TAX-2 (TAX-3.6) is shown as "Unknown bucket", checks nothing, and can be replaced. Every bucket is offered for every kind of envelope (TAX-9). Archived and hidden envelopes that carry a bucket stay in the choose-envelopes dialog, because their history still counts (TAX-3.7, TAX-6). An archived envelope is labelled "Archived". An envelope that is hidden but not archived, including one in a hidden group, is labelled "Hidden". An envelope that is both is labelled "Archived", because archiving is the stronger state and the one the person has to undo first. The core supplies the archived flag on each setup line (from `CategoryMeta.archived_on`); the app does not infer it from the month sheet. The label changes nothing about the bucket, the totals or the exports.

**One-line descriptions** (picker help and the dialog):

| Bucket | Description |
|---|---|
| W-2 income | Wages and salary from an employer. |
| Interest income | Interest a bank or lender pays you. |
| Business income | Money your business or freelance work brought in. |
| Business expenses | Money spent running your business or freelance work. |
| Charitable giving | Gifts to charities and causes. |
| Medical | Doctor, dentist, pharmacy and other health care costs. |
| Education | Tuition, books and other school costs. |
| HSA contributions | Money you put into a health savings account. |
| Retirement contributions withheld | Retirement savings taken out of your paycheck. |
| Taxes withheld from pay | Income tax and payroll tax taken out of your paycheck. |
| None | Not counted in the tax summary. |

**Tag pickers.** A tag has three states (TAX-1, TAX-9). The picker offers "No effect" (the tag is ignored, and the row counts in its envelope's bucket, TAX-3.3), then the ten TAX-2 labels, then "Leave out" (the tag maps to `none` and excludes the row, TAX-3.3.1). "None" is used only on envelopes, where it means no bucket. A stored meaning Veritas does not know shows as "Unknown bucket", checks nothing, and can be replaced (TAX-3.6). Each tag shows how many transactions carry it, "1 transaction" or "{n} transactions". A mapped tag that no note uses any more stays listed with "0 transactions", so the mapping can be seen and removed. Tags are case-sensitive (TAX-1, TAX-9).

**Dialog.** Button on the Tax screen: "Choose Envelopes and Tags…". Dialog title: "Tax buckets for envelopes and tags". One Save writes the envelope and tag changes as one undo step.

- Section "Envelopes", intro: "Pick a bucket for each envelope. It counts every year, and a tag in a transaction's note overrides it." (Every year, because the bucket sits on the envelope, TAX-1, TAX-3.7. There is no envelope editor, so this intro is where the line lives, and the checked item in the envelope's "Tax Bucket" submenu is the other place the bucket shows.)
- Note under the envelopes: "A bucket counts everything in the envelope. If one envelope mixes both, like doctor bills and gym fees in Health, leave it without a bucket and tag the transactions that belong, or give the others their own envelope." (TAX-3.2, TAX-3.3.5)
- Section "Tags", intro: "A tag in a transaction's note, like #medical, counts the transaction in the bucket you pick. Leave out removes it from every total, and a transaction tagged for two buckets isn't counted until you keep one." (TAX-3.3.1, 3.3.2, 3.3.5)

**Opposite direction** (shown when set, never a refusal, TAX-9): "{Bucket} counts money {in|out}. This envelope is {kind}, so its transactions count as negative." {Bucket} is the TAX-2 label. Inflow buckets say "in", outflow buckets say "out". {kind} is "income", "spending", "savings" or "debt paydown". Example: "Charitable giving counts money out. This envelope is income, so its transactions count as negative."

**Tax screen empty state.** Title "Nothing in a tax bucket in {year}", message "Put an envelope or a tag in a bucket and its transactions total here." It is true because both mappings feed the totals once set (TAX-3.3).

## TAX-11 No total across buckets

The Tax page, the PDF and the CSV never add buckets together. The buckets mix money in and money out (`w2_income` and `taxes_withheld` can come from one paycheck), so a sum means nothing. The page has no summary figures: the list of buckets, each with its TAX-2 label, its total for the named tax year and TAX-4's note when negative, is the totals. No bucket is picked out as a headline. Example: `w2_income` 500000, `taxes_withheld` 80000 and `charitable` 13000 are three rows, and neither 593000 nor 407000 appears anywhere.
