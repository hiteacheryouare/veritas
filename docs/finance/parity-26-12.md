# Actual 26.12 parity: the money rules (D83, D84)

Status: revised after the independent Fred's D49 review of PR #157 and again for the follow-ups from PRs #161 to #171 (2026-12-02 and 2026-12-03). Ryan ruled FIN-6 and FIN-7 on 2026-12-01. Owner: Fred. Written 2026-12-01 against Actual `v26.12.0`. This file covers every 26.12 change that touches money semantics except the one-scale change, which is `classification.md` CLS-12.15 to CLS-12.22 (D83).

Conventions. Amounts are stored integers with 2 implied decimals in every currency (CLS-12.15), written in cents in examples, USD unless an example says yen. Paths are under `reference/actual/packages/`: `lc/` is `loot-core/src/`, `dc/` is `desktop-client/src/`. Read a file at the tag with `git -C reference/actual show v26.12.0:packages/<path>`. Compatibility is the spec (D4, D73): where a rule below says "as Actual", Actual's result is correct by definition and a builder may not improve it. Where Veritas differs on purpose, the section says so under **Difference** and the decision log names it.

| Section | Gap | Veritas vs Actual |
|---|---|---|
| PAR-1 | G1 Budget months up to 60 ahead, carryover reach | Matches exactly, except when the session's date moves back (PAR-0) |
| PAR-2 | G4 Budget analysis: hidden groups, carry-in | Matches exactly |
| PAR-3 | G6 Sankey card: per-payee netting, transfer cycles, "(No payee)" | Matches exactly on every amount and flow. Two display differences (PAR-0). Retires D73's payee-naming difference |
| PAR-4 | G7 Monte Carlo one-off withdrawals | Matches exactly on every figure (the one place floats are allowed). One refusal and two labels (PAR-0) |
| PAR-5 | G8 Monte Carlo minimum spending cap | Matches exactly |
| PAR-6 | G9 Balance forecast: lines, start today, contributors | Matches exactly on every figure. Labels only: plurals, line 3's colour and the sign on a zero (PAR-0) |
| PAR-7 | G10 What counts as posted | Matches exactly, on the Actual-compatible card only |
| PAR-8 | G14 Non-finite arithmetic | The function matches exactly. Deliberate difference at the entry fields (FIN-7, Ryan) |
| PAR-9 | G15 Goal stored when automations are saved | Matches Actual's behavior. TB-3.3 keeps its rule, and the plan line names its source (PAR-0) |
| PAR-11 | G5 Which category rows a report may list, and the spending card's budget line | Matches exactly on every figure. One ruled refusal for a `matches` pattern Veritas cannot use (PAR-0, Ryan 2026-12-03) |
| PAR-12 | The report editor's date clamp | Matches exactly once ported |

## PAR-0 Every difference from Actual, in one place

Everything not listed here matches Actual exactly. Nothing below changes a stored integer. No row changes a flow or a total except by refusing the input (the FIN-7 row, the regex row and the lump-sum amount row), or, for the clock-moves-back row, by writing carryover rows for a different range of months; no row computes another number.

| Difference | Kind | Section | Reason |
|---|---|---|---|
| Typed text that is not a clean number or a formula that evaluates (`1/0`, `(5`, `5+`) is rejected, the old value kept, D37 hint shown, never a digit fallback. Actual's `fromEdit` fields store the digits (10.00 for `1/0`, 5.00 for `(5`). The same refusal covers text Actual reads by ignoring what is left over: `12abc` (12.00), `5)` (5.00), `1.5.5` (15.50) and `5000 JPY` (5000.00), in the register as well, which Actual's own register also reads that way | Result, ruled by Ryan (FIN-7, 2026-12-01) | PAR-8 | Silently turning a division by zero into 10.00 is a data-entry hazard. Rejecting writes nothing, so files stay compatible |
| A Monte Carlo one-off withdrawal amount that is not finite (Infinity or NaN) is refused through `setWidgetConfig` and nothing is written. Actual's clamp `Math.min(MAX_AMOUNT, Math.max(0, value))` (`MonteCarloLumpSums.tsx:252-255`) would store Infinity as 100,000,000,000,000 and NaN as NaN, but 26.12's parser never hands the clamp a non-finite value (PAR-8), so no typed text reaches this case. Every finite amount is clamped as Actual clamps it | Result, refusal (FIN-7, 2026-12-01) | PAR-4 | FIN-7 rejects unreadable input rather than turning it into a number. Rejecting writes nothing |
| Sankey percent labels are computed from integer flows in tenths of a percent, half up. Actual uses `toFixed(1)` on a float, which can round an exact tie the other way | Display | PAR-3 rule 5 | Money rules forbid floats for sums and comparisons. A last-digit difference on an exact tie is not a parity failure |
| The single all-accounts Sankey node is named "All accounts". Actual names it "Income" (`sankey-spreadsheet.ts:1066-1074`) | Label | PAR-3, ST-10.10 | ST-10.10: "Income" is reserved for classified income |
| The Monte Carlo card's popover adds a sentence saying it simulates the plan, not recorded transactions, and one about one-off withdrawals | Label | PAR-4, ST-10.10 | Veritas's own words, no number. The first is Ryan's ruling of 2026-12-03, which keeps Actual's Income and Spending words on the card |
| Plurals in the forecast contributors panel: Veritas reads "1 other bill" and "1 internal transfer occurrence has no net effect" for a count of one. Actual's strings are fixed plural templates ("Other 1 schedules", "1 internal transfer occurrences have no net effect") | Label | PAR-6 rule 4 | Grammar only. No number differs |
| The third comparison line of the balance forecast is drawn in a category colour. Actual draws line 3 in `reportsRed` (`ForecastSeriesKey.tsx:33-42`) | Label (colour) | PAR-6 rule 1, ST-10.4 | ST-10.4 reserves the overspent tone for a negative Net profit, a negative Net cash flow and the ST-4 notice, so a plain third line may not wear it. The dash pattern still tells the lines apart |
| Oracle fixtures for the Sankey card must avoid exact percent ties. Where a label lands on an exact tie of tenths of a percent, Veritas rounds half up and Actual's `toFixed(1)` on a float may round the other way | Test rule, display | PAR-3 rule 5 | A fixture that compared labels on a tie would fail on the rounding rule, not on a money rule. Amounts and flows are compared on every fixture |
| The Monte Carlo lump-sum detail names the tax as "20% tax" (flat model, the rate clamped to 0 through 0.75), "60% taxable" (bands model, the taxable fraction clamped to 0 through 1) or "Untaxed" (nothing taxed). Actual has no such label | Label | PAR-4, ST-10.10 | Veritas's own words. The percentage shown is the clamped value the run actually used, never the raw stored text |
| When the session's date moves back (the machine's clock set earlier mid-session), Veritas restarts from the range for that earlier date. Actual's open session keeps every created month | Result (carryover rows written in that session) | PAR-1 rule 2 | A date earlier than the session's is a different session in tests and journeys, and the effect is bounded by the 12 to 60 month range |
| A category-filter `matches` pattern Veritas cannot use is refused, and the card or report shows a problem. Two cases: a pattern JavaScript rejects (Actual's `try/catch` returns `false` for every category, so its card or report lists no rows), and a pattern JavaScript accepts that the Rust regex port cannot reproduce (lookaround, backreferences, octal escapes, `[^]`, characters outside the BMP), where Actual would match as JavaScript does | Result, refusal, ruled by Ryan (2026-12-03) | PAR-11 rule 5 | A silently empty report reads as no spending. No stored integer changes |
| The To Budget plan lists where each figure came from (the goal in the automations, TB-3.3). Actual's "Underfunded" action has no such line | Label | PAR-9, TB-3.3 | Every plan line names its source. No amount differs |
| The forecast contributors panel shows "+" on positive amounts only. Actual's `financial-with-sign` also puts "+" on zero (`numericValue >= 0`), so a 0 opening balance or a 0 amount reads `+0.00` in Actual and `0.00` in Veritas | Label | PAR-6 rule 4 | A zero has no direction, so a sign on it says nothing. No number differs |
| The CLS-12.20 notice, its audit finding and the TB-2.7 preview exist | Veritas addition | CLS-12.20, TB-2.7 | Actual has no equivalent. Tones, goals and states: see CLS-12.18 rule 7 |

Stale text outside these files: none known. The earlier items (`contracts/ffi.md`, `docs/oracle.md`, the code comments that cited CLS-12.8 to 12.14, D63, D74 and D77) were fixed by #162, and `docs/actual-format.md` section 5.2 now gives the 26.12 range with a pointer to PAR-1.

## PAR-1 Which budget months exist, and how far carryover reaches (G1)

**Source.** `lc/server/budget/base.ts:18-20` (`MIN_MONTHS_AHEAD` 12, `MONTHS_AFTER_LATEST_ALLOCATION` 3, `MAX_MONTHS_AHEAD` 60), `getBudgetRange` at `:27`, `getLatestAllocatedMonth` at `:66-72`, `createAllBudgets` at `:468` and its `lastMonth` loop at `:495`. `docs/actual-format.md` §5.2 describes the part that did not change (the start month).

**Definitions.**

- `current` is the month of today. `earliest` is the month of the oldest non-child transaction, or `current` when there is none. `start = min(earliest, current) - 3 months`, unchanged.
- `latest` is the month of the largest month in `zero_budgets` (envelope budgets) among rows whose category is live (`categories.tombstone = 0`) and whose `amount` is not 0. For a tracking budget the same query reads `reflect_budgets` (`base.ts:66-72`). Veritas draws tracking budgets read-only (D6) and uses that table for a tracking file's range, so the range is right when one is opened. Only `amount` counts. A carryover flag, a goal, a hold or an amount of 0 does not. A hidden category counts. A negative amount counts.
- `plannedEnd = latest + 3 months`. `cap = current + 60 months`.

**Rule 1: the end of the range.** `end = current + 12 months`, unless `plannedEnd` is later than that, in which case `end = plannedEnd`, held to `cap`. In one line: `end = max(current + 12, min(plannedEnd, cap))`. With no allocation at all, `end = current + 12`.

**Rule 2: when it is computed.** Veritas computes the range when a budget opens, each time the Budget screen opens, and after every commit, undo, redo or incoming sync that changes budget amounts, transactions, categories or the budget type, as Actual's desktop does: `dc/sync-events.ts:21-31` lists the tables (`zero_budgets`, `reflect_budgets`, `transactions`, `categories`, `preferences`) and `:134-141` invalidates the bounds query on any of them, which covers local edits, undo and incoming sync, and `getBudgetBounds` then runs `createAllBudgets`. A write that touches none of those leaves the range alone. Within a session the range only grows: a month once created stays reachable, even if the allocation behind it is cleared or the write is undone, as `createAllBudgets` keeps `createdMonths` (`base.ts:495-501`). There are two exceptions. The first is a change of budget type (envelope to tracking or back), which is one of the commits above: `setType` resets `createdMonths` to an empty set (`base.ts:512`) and the range is rebuilt from the other table's allocation, so it can shrink then. Clearing the allocation shrinks the range the next time the budget opens. A carryover action computes its months from the range as it stands and then writes (Rule 4), so only the commit after it can grow the range. A budget row is never deleted or hidden because it fell outside the range: history is sacred, and the rows stay in the file and in every historical report (R-REP-3). Rows outside `[start, end]` do not feed the envelope math, as today (`docs/actual-format.md` §5.2). The second exception: if the session's date is earlier than the latest date it has seen, Veritas starts again from the range for that date, as if the budget were opened that day. Actual's open session would keep every created month. This differs only when the machine's clock moves back mid-session, and no budget row is touched.

**Rule 3: how far carryover reaches.** The envelope formulas chain month to month through every created month (`lc/server/budget/envelope.ts`, unchanged: `leftover = budgeted + spent + (prev carryover ? prev leftover : prev leftover-pos)`, and To Budget's `from-last-month`). A positive balance, a rolled-over overspending and To Budget therefore reach `end`, which can now be up to 60 months ahead. Nothing is projected past `end`, and `end`'s own carry-out appears nowhere.

**Rule 4: carryover flags are written to the latest created month, and no further.** Setting "rollover overspending" from a month writes one `zero_budgets` row per month from that month through the latest created month (`actions.ts:102-110` `getAllMonths`, `:761` `setCategoryCarryover`). Months created later have no row and read as no carryover. So Veritas must compute `end` with Rule 1 before it writes the flag rows, or the file would hold fewer rows than Actual's own would, and Actual 26.12 would read the missing months differently. "Copy to the end of the year" is unchanged: it stops at December of the month's year or the latest created month, whichever is earlier.

**Examples.** Today is 2027-03-10 (`current` 2027-03), the first transaction is in 2027-01, so `start` is 2026-10, and the 12-month end is 2028-03. The cap is 2032-03.

| Case | Setup | Expected |
|---|---|---|
| P1-1 Nothing past the year | `latest` 2027-06, so `plannedEnd` 2027-09 | `end` 2028-03, as in 26.11 |
| P1-2 Planned past the year | `latest` 2028-09, so `plannedEnd` 2028-12 | `end` 2028-12. The month range grows by 9 |
| P1-3 One month past | `latest` 2028-01, so `plannedEnd` 2028-04 | `end` 2028-04 (one month more than before) |
| P1-4 Capped | `latest` 2033-06, so `plannedEnd` 2033-09, past the cap | `end` 2032-03. The 2033-06 row is outside the range and feeds nothing |
| P1-5 Only a flag | 2029-01 has `amount` 0 and a carryover flag, a goal of 50000 and a hold of 10000 | No extension. `end` 2028-03 |
| P1-6 A negative amount | 2028-09 has `amount` -500 | Extends exactly as `latest` 2028-09 (P1-2) |
| P1-7 A deleted category | The only row after 2028-03 belongs to a tombstoned category | No extension |
| P1-8 Cleared allocation | P1-2, then the 2028-09 amount is set to 0 | The session keeps `end` 2028-12. On the next open `end` is 2028-03 again, and the 2028-09 row stays in the file |
| P1-9 Carryover across the new months | P1-2. Car is budgeted 10000 in 2028-02 and has a purchase of -13000 that month, so its 2028-02 balance is -3000. The user turns on rollover from 2028-02 | 11 rows are written, 2028-02 through 2028-12, each with `carryover` 1. 2028-03 balance is 0 + 0 + (-3000) = -3000, and it stays -3000 through 2028-12. Without the flag, 2028-03's Car balance is 0 and the -3000 lands in 2028-03's To Budget as last month's overspending. Under 26.11's range only 2 rows (2028-02, 2028-03) would be written |
| P1-10 A flag does not cover months created later | After P1-9 an allocation of 100 appears in 2029-06 (from a sync or an API client), so the next open extends `end` to 2029-09 | 2029-01 onward have no carryover row. 2029-01 still carries -3000 in (2028-12's flag is 1). 2029-02 does not: 2029-01's own flag has no row, so it reads false and the balance resets to 0 |
| P1-11 Growth after a write | The PAR-1 setup (today 2027-03-10, no allocation past 2028-03, so `end` is 2028-03). Car is budgeted 10000 in 2028-02 with a purchase of -13000 that month. The Budget screen is open. The user budgets 5000 for Gym in 2028-09, then, without reopening, turns on rollover for Car from 2028-02 | The Gym write is a commit that touches budget amounts, so `end` becomes 2028-12 at once. The carryover action then writes 11 rows, 2028-02 through 2028-12, each with `carryover` 1, and Car's 2028-03 balance is 0 + 0 + (-3000) = **-3000**. A range that did not grow would write 2 rows (2028-02, 2028-03), and there would be no carryover flag from 2028-04: 2028-04 still carries -3000 in from 2028-03's flag, but 2028-04's own flag is missing, so 2028-05 resets to 0. Undoing the Gym write keeps `end` at 2028-12, and a carryover set after the undo still writes 11 rows |
| P1-12 Date moves back | The PAR-1 setup. The session sees today 2027-03-10, and an allocation in 2028-09 grew `end` to 2028-12. The allocation is then set to 0, and the session is asked for 2027-02-10 | The range restarts from that date's own range by Rule 1: `current` is 2027-02 and nothing is allocated past it, so `end` is 2028-02, not 2028-12. The 2028-09 row stays in the file with `amount` 0, and no budget row changes |

## PAR-2 Budget analysis: hidden groups and the overspending carry-in (G4)

**Source.** `dc/components/reports/spreadsheets/budget-analysis-spreadsheet.ts:39-48` (`isBaseCategory`), `:209-212` (`hiddenGroupIds`), `:326-339` (the month before the period), `:359` (the balance), `:390` (`finalOverspendingAdjustment`). Release note `fix-budget-analysis-hidden-groups-overspending`.

**Rule 1: the base set.** A category is in the base set when it is not an income category and either "show hidden categories" is on or neither the category nor its group is hidden: `!cat.is_income && (showHidden || !(cat.hidden || group.hidden))`. Hiding a group sets `hidden` on the group only, not on its categories (the file's own comment), so the test must look at the group. Category and group filters then apply to the base set as before.

**Rule 2: the carry-in.** The analysis summarizes the month before the first month of the period with the same included categories. That month gives two figures: `carryoverToNextMonth`, which seeds the running balance (as before), and `overspendingThisMonth`, the sum of its negative balances for categories without carryover. The latter is now the first month's overspending adjustment instead of 0.

**Rule 3: the rest is unchanged.** For each month, `balance = budgeted + spent + runningBalance`. The overspending adjustment is shown beside the balance and is not added to it. The adjustment shown for a month is the absolute value of the previous month's `overspendingThisMonth`. A month with no budget data at all (every `budgeted`, `spent` and balance cell is 0) leaves the running balance as it was, but still sets the next month's adjustment to that month's own `overspendingThisMonth`, which is 0. `finalOverspendingAdjustment` is the last month's `overspendingThisMonth`, negative. Totals sum the months: `totalOverspendingAdjustment` is the sum of the absolute adjustments.

**Example, in cents.** The period is 2027-02 to 2027-03. "show hidden categories" is off. Groceries (group Food, visible, no carryover) and Gym (visible category in a hidden group).

| Month | Groceries | Gym |
|---|---|---|
| 2027-01 (before) | budgeted 50000, spent -60000, balance -10000 | budgeted 3000, spent -1000, balance 2000 |
| 2027-02 | budgeted 50000, spent -40000 | budgeted 3000, spent -1000 |
| 2027-03 | budgeted 50000, spent -55000 | budgeted 3000, spent -1000 |

Gym is left out. From 2027-01: `carryoverToNextMonth` 0 (a negative balance without carryover does not carry), `overspendingThisMonth` -10000. So the running balance starts at 0 and the first adjustment is 10000.

- 2027-02: budgeted 50000, spent -40000, balance 50000 - 40000 + 0 = **10000**, overspending adjustment **10000**. February's own leftover is 10000, so `carryoverToNextMonth` 10000 and `overspendingThisMonth` 0.
- 2027-03: budgeted 50000, spent -55000, balance 50000 - 55000 + 10000 = **5000**, adjustment **0**. Its leftover is 5000, so `overspendingThisMonth` is 0.
- Totals: budgeted 100000, spent -95000, `totalOverspendingAdjustment` 10000 + 0 = **10000**, `finalOverspendingAdjustment` 0.

26.11 would have used a first adjustment of 0 (total adjustment 0) and would have included Gym, giving a first running balance of 2000. With "show hidden categories" on, Gym is included and the running balance starts at 2000.

## PAR-3 The Sankey card: per-payee netting, transfer cycles, "(No payee)" (G6)

This is the dashboard Sankey card (D73, ST-10.10). The Money flow report of ST-8 uses the classification and is not changed.

**Source.** `dc/components/reports/spreadsheets/sankey-spreadsheet.ts`: `fetchCategoryData` `:655`, `aggregateCategoryData` `:722`, `aggregateTransferPairs` `:816`, `cancelTransferCycles` `:866`, `findDirectedCycle` `:106`, `createTransactionsGraph` `:1061` (the "(No payee)" node at `:1170`). Release notes `sankey-bugfix-aggregation` and `sankey-transfer-recursion-error`. Test vectors: `sankey-spreadsheet.test.ts` (`aggregateCategoryData`, `aggregateTransferPairs`, `createTransactionsGraph`).

**Rule 1: group by category, account and payee.** For every category in the card, rows in the range (and through the card's filters) are summed per `(category, account, payee)`. The query is the same for income and expense categories now (26.11 grouped expense categories without the payee). A row with no payee has payee id `''`. The account and the payee of a row are the rows AQL joins, never the raw ids stored on the transaction. AQL compiles every id-reference field into the id of its joined row, in a `groupBy` exactly as in a `select` (`aql/compiler.ts:166-189`: `validateRefs` is on unless a query turns it off, and the Sankey queries do not), and each join is `LEFT JOIN` on the table's view with a tombstone test (`compileJoins`, `compiler.ts:851-880`, with the tombstone test `addTombstone`, `:26-34`; the view for each table is chosen in `schema/index.ts:234-262`). For payees that view is `v_payees` (`schema/index.ts:315-329`), which leaves out a payee that is deleted and a transfer payee whose account is deleted. The joined id is then null, so the group key is null and `payeeId` reads `''` (`sankey-spreadsheet.ts:709`, `row.payeeId ?? ''`). So a row whose payee is deleted, or whose transfer payee points at a deleted account, falls into the same group as the rows with no payee: one entry, and with Group accounts off one flow, not two. The same holds for a deleted account (`accountId` `''`). A live transfer payee is named after its account (`COALESCE(__accounts.name, _.name)`). This settles a question raised on #161: the group is not keyed by the raw `$payee` id, so there is no separate `payeeId ''` group for a deleted row alongside the no-payee one. `value` is the absolute sum and `isNegative` is `sum < 0`. A sum of exactly 0 gives a zero-value entry that draws nothing (`cleanUpNodes` removes zero links and then nodes with no links).

**Rule 2: group accounts nets per category and payee.** With "Group accounts" on, entries are summed again, signed, per `(category, payee)` across accounts, and an entry whose signed sum is 0 is dropped. The surviving entry's account is the single all-accounts node. This is the fix for "mixed deposits and payments for a category across several accounts": 26.11 kept an entry per account and drew each direction. With "Group accounts" off, entries stay per account and no cross-account netting happens.

**Rule 3: how an entry is drawn.**

| Entry | Drawn as |
|---|---|
| Income category, net money in | payee (only if it has a payee id) to income category to account |
| Income category, net money out (a clawback) | account to a clawback node in the category-group layer, labeled by the payee's name or, with no payee, the category's |
| Other category, net money out | account to category group to category |
| Other category, net money in | payee to category to account. With no payee the payee node is a node named "(No payee)", keyed per category (`categoryId + __NO_PAYEE`), so two categories draw two nodes with that name. The category node is named by the category |

Node identity: an income clawback node's key is the category's id plus a negative suffix, so there is one per category. Two payees clawing back in one income category share that node, and its label is the payee name (or the category name) of the first entry read, because the label is never overwritten (`addNodeWithLabel`, `:1212`). The fetch order is the database's, so the oracle and Veritas can differ on that label only. Veritas takes the first entry in its own fixed order, and a test compares the node's value, never its label. The net-money-in source node is one per category as well, with one payee link into it per payee. Netting happens inside one payee, never across payees. Two payees in one category can therefore draw opposite directions in the same card. A net-money-in entry in an other category is drawn on a separate node from the spending-side category node, so the same category name can appear twice, once under its group and once as a source.

**Rule 4: transfers between accounts (not drawn with Group accounts on).** Only transfer rows in on-budget accounts are read, through the card's filters. A leg whose partner is not in the fetched set draws nothing. A pair is read once, from the leg whose account id sorts first (`from.accountId <= to.accountId`, plain string comparison). Its direction is out of the account that has the negative amount on that leg, and its weight is `abs(amount)` of that same leg, not the minimum of both legs. A pair with amount 0 or the same account on both sides is skipped. Weights add up per direction into a weighted graph. Then **cycles are cancelled**: repeatedly find a directed cycle, subtract the smallest edge weight on it from every edge on it, delete edges that reach 0 and nodes with no edges, until no cycle is left. The search is exactly Actual's: sort the node ids ascending (plain string order), depth-first from each unvisited node in that order, visiting each node's children in ascending order, and take the first cycle it closes. Overlapping cycles give different graphs depending on the order, so the order is part of the rule and a builder must port it, not reimplement netting from the description. The remaining edges are listed sorted by from-id then to-id.

**Rule 5: display only.** A node whose incoming flow is 0 or less is sized by its visible outgoing flow (26.11 did this only below 0). Percent labels pool every account node together even when hidden alignment nodes split the accounts across columns (`addPercentageLabels`). Percent labels are display. They are computed from the integer flows, in tenths of a percent, rounded half up, and a last-digit difference from Actual's `toFixed(1)` on an exact tie is not a parity failure.

**Difference.** Amounts and flows: none. Two display differences, listed in PAR-0: the percent labels on an exact tie and the "All accounts" label. D73's earlier difference (a net-money-in category node never carries a payee's name) is retired, because Actual 26.12 names that node by its category too.

**Examples, in cents.** Accounts CHK, VISA, SAV (on-budget), ids sort as `a-chk < b-visa < c-sav`.

| Case | Rows | Expected |
|---|---|---|
| P3-1 Netting inside one payee, Group accounts on | Clothing (group Shopping): Store A -20000 and +12000 in CHK, Store A -5000 in VISA | One entry (Clothing, Store A): -20000 + 12000 - 5000 = -13000. Flow all accounts to Shopping 13000 to Clothing 13000 |
| P3-2 The same, Group accounts off | Same rows | (Clothing, CHK, Store A) = -8000 and (Clothing, VISA, Store A) = -5000: CHK to Shopping 8000, VISA to Shopping 5000, Shopping to Clothing 13000. No cross-account netting |
| P3-3 The aggregation fix | Groceries: payee Market -10000 in CHK, payee Market +4000 in VISA, Group accounts on | One entry -6000: all accounts to Food to Groceries 6000. 26.11 drew 10000 out and 4000 in |
| P3-4 Different payees do not net | Clothing: Store A -13000, Store B +4000 (a refund with no purchase this period), Group accounts on | Two entries. A: all accounts to Shopping to Clothing 13000. B (net money in, other category): payee Store B to a source-side node named "Clothing" to all accounts 4000. There are two nodes named Clothing, one under Shopping holding 13000 and one source node holding 4000, where a per-category net would draw one flow of 9000 |
| P3-5 No payee | Gifts: +3000 with no payee, Group accounts on | Entry (Gifts, no payee) +3000, other category, net money in: "(No payee)" to Gifts to all accounts 3000. With payee Aunt it is Aunt to Gifts to all accounts 3000 |
| P3-6 Income with no payee | Wages (income): +300000, no payee | Wages to account 300000. No payee node and no "(No payee)" node, because only the other-category branch adds one |
| P3-7 Zero net | Groceries: +4000 and -4000 for the same payee, Group accounts on | The entry is dropped. Nothing is drawn |
| P3-8 An unequal cycle | Transfers (Group accounts off): a-chk to b-visa 10000, b-visa to c-sav 10000, c-sav to a-chk 4000 | Cycle a to b to c to a, smallest 4000. Result: a-chk to b-visa 6000, b-visa to c-sav 6000. The Account A balance still falls 6000 (10000 - 4000), B is flat, C rises 6000 |
| P3-9 Reciprocal transfers | a-chk to b-visa 5000 and b-visa to a-chk 5000 | A 2-cycle. Both edges reach 0 and nothing is drawn |
| P3-10 Overlapping cycles, order matters | a to b 10000, b to c 10000, c to a 10000, b to d 5000, d to a 5000. Account ids `a`, `b`, `c`, `d` | The search starts at `a`, goes to `b`, tries `b`'s children in order (`c` first), and closes `a, b, c, a` with smallest 10000. Those three edges reach 0. Result: b to d 5000, d to a 5000. Cancelling `a, b, d, a` first would give b to c 5000 and c to a 5000 instead, which is wrong |
| P3-11 Mirrored amounts differ | A pair where the leg on `a-chk` is -10000 and the leg on `b-visa` is +9000 | Read once from the `a-chk` leg: a-chk to b-visa 10000 |
| P3-12 Group accounts on | Any transfers | No transfer link is drawn |
| P3-13 A deleted payee groups with no payee | Gifts, Group accounts on: a payee that was deleted +3000 in CHK, a row with no payee -500 in CHK. Variant: the +3000 row's payee is a transfer payee whose account was deleted | One entry in either case: (Gifts, `''`) = +3000 - 500 = +2500, net money in, other category: "(No payee)" to Gifts to all accounts 2500. Keying by the raw payee id would draw two entries, 3000 in from a payee node and 500 out to the category |

## PAR-4 Monte Carlo one-off withdrawals (G7)

**Source.** `dc/components/reports/reports/monte-carlo/monteCarloSimulation.ts`: `MonteCarloLumpSum` `:527`, `lumpSumFromMeta` `:1007`, `lumpSums` read at `:1051`, `bandTaxOnSlice` `:1515`, `solveGross` `:1531`, `scheduleByYear` `:1848`, the lump-sum setup `:1915-2060`, the year's settlement `:2603-2700`. Settings type: `lc/types/models/dashboard.ts` `MonteCarloLumpSumMeta`, `meta.lumpSums`. Release note `monte-carlo-one-off-withdrawals`.

**What it is.** A lump sum is one withdrawal taken at one age on top of that year's spending: a house deposit, a pension's tax-free cash. It is extra money the year must deliver. The withdrawal rules, the minimum-spending floor and the planned spending never see it. Its amount is what the user receives, net of tax.

**Rule 1: reading the settings.** Each entry of `meta.lumpSums` has `id`, optional `name`, `age`, `amount` (cents, today's money), `adjustsWithInflation`, `sourcePotId`, `taxRate` and `taxableFraction`. An entry without a finite `age` is dropped, not guessed. Missing fields take Actual's defaults: `amount` 1000000 (10,000.00), `adjustsWithInflation` true, `sourcePotId` none, `taxRate` 0, `taxableFraction` 0 (`createMonteCarloLumpSum`, `:547`). `meta` keys Veritas does not use are kept byte for byte on rewrite (`widget_meta.rs`).

**Rule 2: which year it lands in.** The age is rounded with JavaScript's `Math.round` (a tie goes up: 62.5 is 63, 61.5 is 62). The year is `age - currentAge + 1` when `currentAge` is a whole number. `currentAge` is not rounded, and Actual's `scheduleByYear` (`:1848-1880`) tests each year's age `currentAge + year - 1` against the rounded age with a one-year window, `fromAge = toAge = Math.round(age)`. So with a fractional `currentAge` the lump sum lands only in a year whose age equals the rounded age exactly, which a fractional `currentAge` never does: with `currentAge` 60.4 the year ages are 60.4, 61.4, 62.4 and so on, and an entry at age 62 or 63 lands in no year and has no effect. This is Actual's result and stays (compatibility is the spec). An age outside years 1 to the horizon never lands and has no effect. `amount` is clamped to 0 through `MAX_AMOUNT` (100,000,000,000,000). An amount of 0 or less is skipped. The year's requested net is `flat + adjusted * cumulativeInflation`, where `adjusted` applies when `adjustsWithInflation` is true and `cumulativeInflation` is the price level at that year in the run.

**Rule 3: order inside a year.** After income and contributions settle, and before the regular withdrawal, lump sums are taken in the order they appear in the settings. For each one:

1. **Gross up.** With no tax on the lump sum, gross = net. Under the flat tax model, gross = `net / (1 - taxRate)` with `taxRate` clamped to 0 through 0.75 (`MAX_WITHDRAWAL_TAX_RATE`). Under the bands model, gross solves `gross = net + tax(gross)` by the fixed-point loop `solveGross` (up to 40 iterations, stopping when the change is at most `1e-7 * max(1, next)`), where `tax` is the progressive tax on `gross * taxableFraction` taken on top of the taxable income already used this year, with the thresholds scaled by the run's inflation (`bandTaxOnSlice`).
2. **Cap at what the pots hold.** If gross is more than what the accessible pots still hold, gross becomes that amount and the year is marked a lump-sum shortfall.
3. **Take it.** The chosen pot (`sourcePotId`) is drained first, but only if it is accessible that year and is not the surplus pot. A source pot that does not exist falls back to the withdrawal order. The rest comes out in the normal withdrawal order over what is left.
4. **Stack the tax base.** Under the bands model each lump sum's taxable slice (`gross * taxableFraction`) is added to the year's taxable income base before the next lump sum and before the regular withdrawal, which is then taxed above all of it.

**Rule 4: failure.** A lump-sum shortfall fails the year exactly as unfunded spending does: the accessible pots are emptied, the run is depleted in that year, and the success rate counts the run as failed if it happens within the horizon. A pot emptied to the unit by a lump sum that was fully funded is not a failure by itself.

**Rule 5: the run detail.** The captured run carries, per year: `lumpSumWithdrawal` (the gross taken), `lumpSumTax`, `lumpSumAmounts` (the net each lump sum asked for, in settings order, which on a failure year is what was asked for and not what was delivered), and `potLumpSums` (how much of the gross each pot funded). The balance chain becomes `start + contributions + surplusSaved - withdrawal - lumpSumWithdrawal + growth - fees = end`.

**Rule 6: numbers.** This is a projection and a simulation. It is the one place in Veritas where money is computed in floating point, because compatibility with Actual's own numbers requires the same operation order (D73, `docs/oracle.md`). Nothing the simulation computes is stored. Lump sums draw no random numbers, so the draw order of the existing models is unchanged and the same settings still give the same answer. Outputs are rounded to whole cents where Actual rounds them (`toSafeAmount`, `Math.round` in the captured detail). Success rate, ending balances and the detail must equal Actual's for the same settings and seed, tested against oracle vectors that include lump sums. The popover says the result is a projection, never a promise (ST-10.10).

**Difference.** Amounts, flows and success rates: none. Three differences, listed in PAR-0: a non-finite one-off amount is refused at save (FIN-7), the lump-sum tax labels, and the popover's added sentences.

**Examples, in cents.** One pot of 40000000 ($400,000), accessible from age 60, expected return 0 with no deviation, no fees, inflation off, no income, no tax, withdrawal rule none, no minimum. One spending phase of 2000000 a year from age 60. Current age 60. The horizon is `targetAge - 60`.

| Case | Inputs | Expected |
|---|---|---|
| P4-1 The balance chain | One lump sum: age 62, amount 10000000, no inflation adjustment, no tax, no source pot | Age 62 is year 3. Year 1 ends at 38000000, year 2 at 36000000. Year 3: lump sum gross 10000000 first (26000000), then spending 2000000: ends at **24000000**. Chain: 36000000 - 2000000 - 10000000 + 0 - 0 = 24000000 |
| P4-2 Success moves | The same plan, target age 78 (horizon 18) | Without the lump sum the pot funds 20 years (40000000 / 2000000) and the plan succeeds. With it, 24000000 funds 12 more years: year 15 empties the pot to the unit and funds it, and year 16 (age 75) has nothing, so the run fails in year 16. Success rate **0%**, against 100% without the lump sum. 26.11 logic shows 100% |
| P4-3 Flat tax gross-up | The lump sum asks net 7500000 with `taxRate` 0.25, pots untaxed | gross = 7500000 / 0.75 = **10000000**, `lumpSumTax` **2500000** |
| P4-4 Shortfall | A pot of 12000000, spending 2000000, the lump sum of P4-1 | Year 1 ends at 10000000, year 2 at 8000000. Year 3: gross 10000000 is more than 8000000, so gross is 8000000, the pot is emptied and the run fails in year 3. Without the lump sum the pot funds years 1 to 6 and the first empty year is year 7 |
| P4-5 Age rounding | Age 62.5 | Year `63 - 60 + 1` = 4 |
| P4-5b Fractional current age | `currentAge` 60.4, a lump sum at age 63 | Year ages are 60.4, 61.4, 62.4, 63.4, so no year has age 63 exactly. Never lands. No effect |
| P4-6 No age | An entry with no `age` | Dropped. No effect, no error |
| P4-7 Out of range | Age 99 with a horizon of 18 | Never lands. No effect |
| P4-8 Source pot | Two pots, the lump sum names the second | The second pot is drained first (if accessible and not the surplus pot), then the withdrawal order for the rest. `potLumpSums` shows both |
| P4-9 Inflation adjusted | Amount 10000000 adjusting with inflation at a price level of 1.1025 in year 3 | Net asked 10000000 * 1.1025 = 11025000 |

## PAR-5 Monte Carlo minimum spending is capped at the plan (G8)

**Source.** `monteCarloSimulation.ts:2545-2550` (`minimumFromPots`), with `planned` and `incomeTowardsSpending` at `:2360-2361`. Release note `fix-monte-carlo-minimum-spending-phases`.

**Rule.** The floor never lifts spending above the plan. With `planned` the pot-funded part of the year's planned spending (`totalPlanned - incomeTowardsSpending`, nominal) and `minimumThisYear = minimumSpending * cumulativeInflation`:

`minimumFromPots = min(planned, max(0, minimumThisYear - incomeTowardsSpending))`

The floor still applies only when a withdrawal rule other than "none" is active, `minimumSpending > 0`, `planned > 0` and the rule's withdrawal is below `minimumFromPots`. In that case the withdrawal becomes `minimumFromPots`. Income counts toward the floor, so pots only top the year up.

**Difference.** None.

**Examples, in cents** (inflation off, so `minimumThisYear` is 3000000, a guardrails rule is active):

| Case | Inputs | 26.12 | 26.11 |
|---|---|---|---|
| P5-1 Cheaper phase | Phase plans 2000000, income towards spending 500000, so `planned` 1500000. The rule's cut leaves a withdrawal of 1200000 | `minimumFromPots` = min(1500000, max(0, 3000000 - 500000)) = **1500000**. Withdrawal lifted to 1500000, total spending 2000000, the plan | Floor 2500000. Withdrawal lifted to 2500000, total spending 3000000, 1000000 above the plan |
| P5-2 No cut | The same phase, the rule leaves 1500000 | 1500000 is not below 1500000, so no lift. Spending 2000000 | Lifted to 2500000 |
| P5-3 Full retirement | `planned` 4000000, no income, the rule leaves 2000000 | min(4000000, 3000000) = 3000000, lifted to **3000000** | 3000000 |
| P5-4 Zero-spend phase | `planned` 0 | No floor, nothing taken | Same |

## PAR-6 Balance forecast: compare lines, start today, contributors (G9)

**Source.** `lc/types/models/forecast.ts` (`ForecastSeries`, `recordedAmount`, `occurrenceDate`, `isTransfer`, `isAccountless`), `lc/types/models/dashboard.ts` (`meta.series`, `meta.monthsFromToday`), `dc/components/reports/reports/balanceForecastRange.ts:16-72`, `balanceForecastSeries.ts:11-60`, `dc/hooks/useBalanceForecast.ts:102` (`buildBalanceForecastSeriesRequests`), `dc/components/reports/reports/balanceForecastChartData.ts:163` (scheduled count), `lc/shared/forecast-contributors.ts:14-144`, `BalanceForecastContributors.tsx`, `ForecastContributorsTable.tsx:28-29`. Release notes `compare-balance-forecast-lines`, `balance-forecast-start-today`, `balance-forecast-contributors`.

**Rule 1: comparison lines.**

- `meta.series` is a list of lines `{ id, name, accounts?, conditions, conditionsOp }`. The editor adds at most 4 (`MAX_FORECAST_SERIES`). A file that holds more draws them all, as Actual does. A blank name reads "Line {n}" (n from 1).
- Each line is its own forecast request: its own `accounts` (absent means no account restriction, resolved as `forecast/generate` resolves a request with no account list, with accountless schedules included: `includeAccountlessSchedules = accounts === undefined`), its own conditions and operator. The card's range, granularity and source are shared.
- Lines are aligned by date. A line with no points stays absent for those dates, never zero. The first line's key is `balance`, the others `series1`, `series2`, and so on.
- The card's headline figures (Ending balance, and Low when the lowest point's date differs from the ending point's date, `BalanceForecastCard.tsx:229`) and the scheduled-count footer appear only when there are no lines (`:205`, `:405`: `!series`). With lines, the card shows a compact per-line summary instead (`ForecastSeriesSummary` with `compact`, `:249-253`), which has only the Line and Ending Balance columns: each line's own ending balance, with no figure taken from the first line alone. The full report's summary adds a Lowest visible point column (`ForecastSeriesSummary.tsx:44-55`, shown when not `compact`). The lines are not added together. The contributors panel is hidden too (Rule 4).
- Lines are drawn with Actual's four dash patterns, in the colours Actual lists in `getForecastSeriesStyle` (`ForecastSeriesKey.tsx:33-42`) except line 3, which Veritas draws in a category colour, not Actual's red (PAR-0, ST-10.4).
- On save, the first line is mirrored to the top-level `accounts`, `conditions` and `conditionsOp` so older readers still draw something sensible. Veritas keeps both when it rewrites `meta`.
- Series are ignored for the tracking-budget source, which Veritas draws read-only (D6).

**Rule 2: start today.** `meta.monthsFromToday` is honored only for the schedules source and only when it is an integer above 0. Then the range is `[today, end]` where `end = addMonths(today, months) - 1 day`, with date-fns' `addMonths`, which clamps to the last day of a shorter month. The saved `timeFrame` is ignored, so the range rolls forward each day. Without it the range is the saved time frame, widened to whole months: the first day of the start month through the last day of the end month. Examples (the range is inclusive):

| Today | `monthsFromToday` | Range |
|---|---|---|
| 2027-03-15 | 3 | 2027-03-15 to 2027-06-14 |
| 2027-01-31 | 1 | 2027-01-31 to 2027-02-27 (Jan 31 plus a month clamps to Feb 28, minus a day) |
| 2028-02-29 | 12 | 2028-02-29 to 2029-02-27 (Feb 29, 2028 plus 12 months clamps to Feb 28, 2029) |
| 2027-03-15 | 0, 1.5 or -2 | Ignored. The saved time frame applies |
| 2027-03-15, tracking-budget source | 3 | Ignored. The saved time frame applies |

The editor's "months" read-back (`getForecastRangeMonths`, `balanceForecastRange.ts:25-32`) is `max(1, n)`, where `n = differenceInMonths(end + 1 day, start)` when both bounds are days, and `n = differenceInCalendarMonths(end, start) + 1` when either bound is a `YYYY-MM`. Actual's own rows: `2026-10` to `2027-03` is 6 and `2026-12` to `2027-02` is 3. Both branches are tested against `balanceForecastRange.test.ts`. A day-shaped start means the forecast begins with that day: the opening balance is the balance before it, today's entered rows are in range, and scheduled occurrences run from today on, as ST-10.10 already describes.

**Rule 3: the scheduled count.** The footer, shown only without lines, counts distinct `(occurrenceDate, scheduleId)` pairs among the points inside the shown range, where `occurrenceDate` is the schedule's original date before any rule moved a leg (falling back to the point's date when absent). A transfer's two legs count once, even when a rule moved one of them to another day. 26.11 keyed by the point's own date and counted the moved leg again.

**Rule 4: what drives the forecast (the contributors panel).** Computed from the same daily points as the chart, inside the range `getForecastRange` gives: whole months for Monthly granularity, exact days for Daily with a day-shaped bound. If any point lacks `recordedAmount` (tracking-budget forecasts, older results) or there are no points, there is no panel. The panel is also hidden whenever the card has lines (`BalanceForecast.tsx:846-849`: `!isTrackingBudgetForecast && !activeSeries`), because lines are not added together and the panel explains one forecast. So the panel and the headline figures never appear together with lines.

1. `recordedNet` = sum of `recordedAmount` over the points. That is entered activity, already net of the filters.
2. Each scheduled transaction on a point is keyed `(scheduleId, occurrenceDate or the point's date)`. Legs with the same key are added together, so a transfer between two included accounts nets to 0 and a transfer with one leg included keeps that leg.
3. An occurrence that nets to 0 is not a contributor. If it was a transfer it adds 1 to `internalTransferCount`.
4. The rest are grouped by `(scheduleId, amount > 0)`, so a schedule whose direction a rule changed shows on both sides. A group's amount is the sum and its count is the number of occurrences.
5. Contributors sort by absolute amount, largest first, then by name (locale compare), then by schedule id. Inflows are the groups above 0 and outflows those below 0. The panel shows the five largest of each and "{n} other bills" (Actual's "Other {n} schedules") with their occurrence count, where `n` is the number of remaining groups (`remaining.length`, `ForecastContributorsTable.tsx:125-133`), not of schedules: a schedule that shows on both sides counts twice, and the count column is the sum of the groups' occurrences, and "Show all" (Actual's own strings: "What drives this forecast?", "Opening balance", "Recorded transactions (net)", "Scheduled changes (net)", "Ending balance", "Show top five", "Unnamed schedule" for a blank name, "No account assigned", and "{n} internal transfer occurrences have no net effect."). Veritas words them its own way where the glossary or the casing ruling differs: a schedule is a bill ("Bill changes (net)", "Bill inflows", "Bill outflows", "Unnamed bill", "{n} other bills"), and the buttons read "Show All" and "Show Top Five". Veritas uses the singular for a count of one: "1 other bill" and "1 internal transfer occurrence has no net effect" (a label only, PAR-0). None of the strings uses Income, Expenses, Spending or Net profit (ST-10.10).
6. `openingBalance` = for each account, the balance of its earliest in-range point minus that point's `recordedAmount` minus its scheduled amounts, added across accounts. `endingBalance` = the last in-range point's balance per account, added. `scheduledNet` = the sum of the contributors' amounts.

**The identity, which a test must assert:** `openingBalance + recordedNet + scheduledNet = endingBalance`, to the cent. If it does not close, a leg was netted wrongly. Never plug it.

**Rule 5: a blank schedule name.** The fallback is `''`, not `'Unknown'` (`forecast-schedules.ts:224`). The panel then shows "Unnamed schedule".

**Difference.** The plurals and line 3's colour, both labels (PAR-0). The tracking-budget source stays out of series and contributors, as in Actual.

**Examples, in cents.** Today is 2027-01-10. Range January 2027, Monthly granularity, so 2027-01-01 to 2027-01-31. CHK held 100000 and SAV 50000 before January 1. Entered: groceries -5000 on Jan 5 in CHK. Scheduled and not yet posted: Paycheck +300000 in CHK on Jan 15, Rent -150000 in CHK on Jan 12, "Move to savings" -20000 in CHK and +20000 in SAV on Jan 20, Gym -3000 in CHK on Jan 25.

| Case | Setup | Expected |
|---|---|---|
| P6-1 Both accounts | Accounts CHK and SAV | Inflows: Paycheck 300000 (1). Outflows: Rent -150000 (1), Gym -3000 (1). The transfer nets to 0: `internalTransferCount` 1. `openingBalance` 150000, `recordedNet` -5000, `scheduledNet` 147000, `endingBalance` 292000. Check 150000 - 5000 + 147000 = 292000 |
| P6-2 CHK only | Accounts CHK | Inflows: Paycheck 300000. Outflows: Rent -150000, Move to savings -20000 (a transfer), Gym -3000. `internalTransferCount` 0. `openingBalance` 100000, `scheduledNet` 127000, `endingBalance` 222000. Check 100000 - 5000 + 127000 = 222000 |
| P6-3 A leg moved by a rule | A rule moves SAV's leg to Jan 21 (occurrence date still Jan 20) | Both legs share the key `(Move to savings, 2027-01-20)` and still net to 0. The scheduled count counts it once |
| P6-4 Two lines | Line 1 "All accounts" (CHK and SAV), line 2 "Checking" (CHK) | Line 1 ends at 150000 - 5000 + 147000 = 292000. Line 2 ends at 222000. There is no headline Ending balance and no contributors panel. The card's per-line summary shows the ending balances 292000 and 222000 (the full report adds each line's lowest visible point) and the chart draws both |
| P6-5 A direction change | A schedule has one occurrence at +4000 and one at -1000 after rules | Two rows: inflow 4000 (1) and outflow -1000 (1) |
| P6-6 Tracking source | Source is tracking-budget | No series, no panel, `monthsFromToday` ignored |

## PAR-7 What counts as posted in the Actual-compatible forecast (G10)

**Source.** `lc/server/forecast/forecast-schedules.ts:122-137` (`getPostedScheduleTransactions`), `lc/server/forecast/app.ts:155`, `lc/shared/schedules.ts:90-150` (`getScheduleOccurrenceMatchStartDate`, `isScheduleOccurrencePosted`). No release note names it. The tests are in the `forecast/app.test.ts` additions.

**Rule.** Whether a future occurrence is already posted is decided on every live transaction row that carries the schedule's id, split parents included, in any account, either transfer leg, and not narrowed by the card's accounts, filters or visible legs. The question is asked of the table, not of the rows the forecast draws. An occurrence dated `D` is posted when some such row has `schedule = id` and a date in `[startDate, D]`, where `startDate = D` if the schedule's date condition is `is` or the schedule posts its own transaction, and `D - 2 days` otherwise (a manual schedule with an "about" date). A posted occurrence is not projected. 26.11 searched only the filtered, included-account rows, so an occurrence posted on a split parent, on an excluded account, or on a row the card's filters hid was projected again on top of the row already counted.

**What it does not touch.** Veritas's own forecast (FC-2) does not search rows. It takes Actual's `next_date` as the first unpaid occurrence, so G10 does not apply to it.

**Difference.** None.

**Examples, in cents.** Today is 2027-02-12. Forecast for CHK, February. CHK held 500000 before February 1 and there is no other activity. Schedule "Insurance": -60000, monthly, date condition "about" (so the match window is `D - 2` through `D`), next occurrence 2027-02-14.

| Case | Posted row | Expected ending balance |
|---|---|---|
| P7-1 Split parent | On 2027-02-13 the user posted Insurance as a split parent of -60000 in CHK with children -40000 (Auto) and -20000 (Health). The schedule link is on the parent only | The parent is found (2027-02-13 is in [2027-02-12, 2027-02-14]), so the occurrence is not projected. Entered activity is the two children, -60000. Ending 500000 - 60000 = **440000**. 26.11 projected -60000 again: 380000 |
| P7-2 Outside the window | The same parent dated 2027-02-11 | Not in [02-12, 02-14]. The occurrence is projected: ending 500000 - 60000 - 60000 = **380000** |
| P7-3 Exact-day schedule | Date condition is `is`, the parent dated 2027-02-13 | The window is 2027-02-14 only. Not posted, projected |
| P7-4 A filtered-out row | The card has the filter "cleared is false" and the posted row is cleared | The posted row is found though the filter hides it, so the occurrence is not projected. The cleared row is not in the card's recorded activity either, so the schedule adds nothing: ending **500000**. 26.11 projected the occurrence |
| P7-5 Deleted row | The parent is tombstoned | Not found. The occurrence is projected |

## PAR-8 Non-finite arithmetic (G14)

**Source.** `lc/shared/arithmetic.ts:169` (`Number.isFinite(result) ? result : defaultValue`), release note `fix-non-finite-arithmetic`. The callers: the register's `deserializeTransaction` (`dc/components/transactions/table/utils.ts:73-87`) and `useFormat.fromEdit` (`useFormat.ts:234-265`).

**Rule 1: the function.** `evalArithmetic` returns its default for an empty expression, a syntax error, and any result that is not a finite number: NaN, +infinity and -infinity. 26.11 returned the default only for NaN and let infinity through. A finite result, however large, is returned. Veritas's `eval_arithmetic` returns `None` for all of those, exactly. Its doc comment ("Infinity is returned as is ... callers must check `is_finite`") is deleted and the callers' `is_finite` checks are no longer the only guard. Vectors come from Actual's `arithmetic.test.ts` at the tag, and `actual-arithmetic-vectors.json` is regenerated from 26.12.

**Rule 2: what the callers do with the default.**

- Actual's register amount fields (`deserializeTransaction`) keep the old amount when the text evaluates to the default. `1/0` in a debit field leaves the row unchanged. They call `evalArithmetic` on the raw text and nothing else: no letter stripping and no digit fallback.
- Actual's `fromEdit` (budget cells, goal fields and the other `useFormat` fields) falls back to `currencyToAmount` on the default, which strips the text to its digits. So in Actual 26.12 `1/0` in a budget cell reads the digits `10` and stores 1000 (10.00), `5/0` reads `50` and stores 5000 (50.00), and `0/0` reads `00` and stores 0. That is the quirk NaN already had, and it now covers infinity, which used to be a hard error.

**Ruling (FIN-7, Ryan, 2026-12-01): a deliberate difference from Actual.** Veritas rejects all unreadable input: anything that is not a clean number or a formula that evaluates. That covers a result that is not finite (`1/0`, `-1/0`, `0/0`, `10^400`, `10^400/10^400`) and a syntax error (`(5`, `5+`). The old value is kept and the D37 hint is shown. The text never falls back to its digits. The stored data stays Actual-compatible, because a rejected input writes nothing. Veritas already rejects infinity today. The rule applies to every Veritas field that Actual reads through `useFormat.fromEdit` (`useFormat.ts:234-265`): the budget cell, a hold, a goal target and contribution, the reconcile balance (`Reconcile.tsx:170`), the filter amount (`FiltersMenu.tsx:486`), and the amount fields of the rule and schedule editors (`AmountInput.tsx`, `FinancialInput.tsx`). The register's debit and credit fields now read through the same one parser as every other field (contracts/ffi.md `evaluate_amount`). They keep the old amount and show the D37 hint when the text is rejected, as they always kept the old amount for the default, so the register is no longer a separate case: a register field and a budget cell give the same answer for the same text. **A clean number** (the grammar, `eval_expression` in `arithmetic.rs`; contracts/ffi.md `evaluate_amount` lists examples): a number token is read after any currency symbols at either end are removed and is one of two shapes. (a) Digits with the budget format's thousands separator in valid groups, at most one decimal separator (the format's own) and then digits only. Whitespace (JavaScript's `\s`, including NBSP and U+202F) is removed before the text is read, as Actual's `parse` removes it (`expression.replace(/\s/g, '')`), so spaces never reach this check: in the space-comma format, whose thousands separator is U+202F, group sizes are not checked at all, and in any format spaces between digits are ignored (`1 2 3` reads as 123 in a comma-dot budget). In the apostrophe-dot format both `’` (U+2019) and the ASCII `'` separate thousands. For every other format, valid groups are a first group of 1 to 3 digits and every later group exactly 3 digits (Indian grouping: a first group of 1 or 2 digits, middle groups of exactly 2, the last group 3), or no grouping at all. (b) Actual's own reading of one lone `,` or `.` between digits with 1 or 2 digits after it as the decimal point (`€12,50` in a comma-dot budget). A minus sign is the formula's sign or operator, not part of the token. Nothing may be left over after the formula. So `1,500.50`, `1500`, `.5` and `¥ 3000` are clean in a comma-dot budget, and `1,5,5`, `1.234.567`, `1,50,000`, `12,3456`, `1e5` and `5%` are not. In a space-comma budget `1 50 000,50` reads as 150000.50 (whitespace is removed first), which is Actual's reading and is kept: the digits are unambiguous, so it is not an unreadable input in the sense of FIN-7. A clean number that Actual's own plain-amount reader accepts, such as `1,500.50` or `¥ 3000`, is still read as before. Empty text keeps the old value as before. The public `eval_arithmetic` still returns `None` for every failure, exactly as Actual's does, and the entry points no longer call `currency_to_amount` as a fallback after `None`. No internal parse-versus-non-finite distinction is needed any more.

**Examples.**

| Text | `eval_arithmetic` | Register field (ruled) | Budget cell and the other `fromEdit` fields (ruled) | What Actual 26.12 stores |
|---|---|---|---|---|
| `1/0` | `None` | reject, keep old amount, hint | reject, keep old value, hint | budget cell: digits `10`, stores 1000 (10.00) |
| `-1/0` | `None` | reject, keep old amount, hint | reject | digits `-10`, stores -1000 |
| `0/0` | `None` | reject, keep old amount, hint | reject | digits `00`, stores 0 |
| `10^400` | `None` | reject, keep old amount, hint | reject | digits `10400`, stores 1040000 (10,400.00) |
| `10^400/10^400` | `None` | reject, keep old amount, hint | reject | digits `1040010400`, stores 104001040000 (1,040,010,400.00) |
| `(5` | `None` (syntax) | reject, keep old amount, hint | reject | digits `5`, stores 500 |
| `5+` | `None` (syntax) | reject, keep old amount, hint | reject | digits `5`, stores 500 |
| `5000 JPY` | 5000.0 (the evaluator stops at `J` and ignores the rest) | reject, keep old amount, hint | reject | 500000 (register: leftover text ignored. `fromEdit`: letters stripped first, same result) |
| `12abc` | 12.0 | reject, keep old amount, hint | reject | 1200 (same two routes) |
| `1.5.5` | 15.5 (`currencyToAmount` takes the last `.` as the decimal point and strips the other) | reject, keep old amount, hint | reject | 1550 |
| `5)` | 5.0 (the parser never checks that the whole text was used, so `)` is ignored) | reject, keep old amount, hint | reject | 500 |
| `2*3` | 6.0 | 600 | 600 | 600 |
| `10^300*10` | 1e301 (finite) | rejected later by Veritas's overflow check (`MAX_SAFE_MINOR`) | same overflow rejection | Actual's `safeNumber` rejects the huge integer downstream |

The last column is what Actual's budget cell and the other `fromEdit` fields store. Actual's own register keeps the old amount for every row whose `evalArithmetic` result is the default (`1/0`, `-1/0`, `0/0`, `10^400`, `10^400/10^400`, `(5`, `5+`), because it has no digit fallback, and stores the same value as the last column for `5000 JPY`, `12abc`, `1.5.5` and `5)`, since `evalArithmetic` reads them. Veritas rejects all of them in every field. Tests of the four new rows assert that Actual's evaluator returns the value shown (`eval_arithmetic`) and that the entry point rejects the text.

## PAR-9 A goal stored when automations are saved (G15)

**Source.** `lc/server/budget/goal-template.ts:40-90` (`storeTemplates` with `month`), `:164` (`acceptsTemplates`), `:456` (`getMonthGoal`), `lc/server/budget/category-template-context.ts:465-473` (`runGoal`), the saving call `dc/components/modals/BudgetAutomationsModal/useBudgetAutomationsEditor.ts:167`. Release note `goal-on-automation-save`.

**What changed in Actual.** Saving a category's automations in the editor sends the month being viewed. `storeTemplates` then runs the templates as a dry run for that category and that month and stores the projected `goal` and `long_goal` in `zero_budgets`, without changing the budgeted amount. A category with no templates gets a null goal. Envelope income categories are skipped (`acceptsTemplates`). Before 26.12 the same figure was written only when the templates were applied.

**What it means for Veritas.** The meaning of `goal` is unchanged: it is the amount the category's templates call for in that month, and `long_goal = 1` marks a `#goal` target. Only when it is written changed. Actual itself shows such a category as "Underfunded" at once and offers "Fund goal from To Budget" for it (`BalanceMenu.tsx:41-48`). Veritas's "Assign to underfunded" (TB-3.3) is the same per-envelope action across all envelopes, so funding these goals matches Actual's behavior and is not a bug.

**Ruling.** TB-3.3 keeps its rule and reads the stored `goal` for the displayed month, skipping `long_goal = 1`. `to-budget.md` TB-3.3 adds three things to read it with (the figure is per month, the projection ignores To Budget and TB-2.2's cap decides what is written, every plan line names its source) and TB-8 examples 10 and 11. Veritas never writes this goal figure for any category it does not own (CLS-12.16). **Difference:** none, except that the plan lists where each figure came from, which is a label.

Example, in cents: TB-8 example 10.

## PAR-11 Which category rows a report may list, and the spending card's budget line (G5, spending card)

**Source.** `dc/components/reports/spreadsheets/budgetDataQuery.ts:47-190` (`isSupportedCategoryCondition`, `filterCategoriesByConditions`), `reportCategoryLists.ts` (whole file), `spending-spreadsheet.ts:35-79` (`getSpendingBudgetFilters`), `custom-spreadsheet.ts:100-107` and the `groupByList` totals loop. Compare `v26.11.0` for the old behavior. Veritas: `crates/veritas-reports/src/category_filter.rs` and `report_eval.rs` (`Eligibility`).

**Rule 1: one in-memory category filter.** The filter reads only the plain (no `customName`) conditions on `category` and `category_group`. With none, every category passes. If any such condition is unreadable (an op other than `is`, `isNot`, `oneOf`, `notOneOf`, `contains`, `doesNotContain` or `matches`, or a value of the wrong type), every category passes. `is` and `isNot` compare ids, and a null id means "no category". `notOneOf []` fails every category. `contains` and `doesNotContain` are not a substring test. Actual runs `unicodeLike('%' + normalised needle + '%', normalised name)` (`budgetDataQuery.ts`, `lc/shared/unicodeLike.ts:7-46`), a LIKE pattern: `%` matches any run of characters (including none), `?` matches any one character, `\%`, `\?` and `\\` are literal characters, and every other character is literal, with the match case-insensitive. Both sides are first normalised (`getNormalisedString`: lower case, `ł`, `ø`, `ß` and `œ` mapped, then NFD with diacritics removed). A null name reads as `''`, and `doesNotContain` passes the "no category" row. `matches` is case-sensitive (26.12 dropped the `'i'` flag) and passes for a pattern over 256 UTF-16 units, for that one condition only. Conditions combine with AND, or with OR when `conditionsOp` is `or`.

**Rule 2: report rows.** A row is listed only when it is eligible, whatever its activity, so "Show empty rows" never restores an excluded one. A category is eligible when it is shown (not hidden itself or through its group, unless "show hidden" is on) and passes Rule 1. Under OR with any non-category condition, no category condition can rule a row out, so Rule 1 sees no conditions. Uncategorized needs "show uncategorized" and the null candidate passing. Transfers need "show uncategorized" and the null candidate passing with `category is null` read as `oneOf []`. Off-budget needs "show off budget" and at least one eligible category or a passing null candidate. A group is listed while one of its rows is, and the "Uncategorized & Off budget" entry while any of its three rows is. With no rows the report is empty, with no intervals and totals of 0.

**Rule 3: money in an ineligible row is not shown (Actual's behavior, kept).** A transaction in a category the in-memory filter excludes is left out of that row, the intervals and every total, even when the transaction query selected it. Totals sum only the listed rows, so the report still reconciles to its own rows to the cent. This happens only where the query and the in-memory filter disagree, such as a case-sensitive `matches` against a query that reads the pattern case-insensitively. `reportCategoryLists` decides eligibility with no look at activity (its own comment says so), and compatibility is the spec (D4, D73). A builder must not add the money back. A screen may say in words that some transactions match the filter but belong to a row it excludes only if Ryan decides so, and it may never change a figure.

**Rule 4: the spending card's budget line.** It sums the budgets of the expense categories that pass Rule 1 (income excluded), through the card's category and group conditions only. Hidden categories are not removed. In 26.11, `category is null`, `oneOf [null]` and a case-insensitive `matches` were treated differently (unreadable, so every category was budgeted); 26.12 supports them.

**Rule 5: a pattern that cannot be used (Ryan, 2026-12-03).** Two classes: a pattern JavaScript rejects, and a pattern JavaScript accepts that Veritas's regex port cannot reproduce (lookahead and lookbehind, backreferences, octal escapes, `[^]`, characters outside the BMP, which JavaScript splits into surrogates). For a pattern JavaScript rejects, Actual's `try/catch` returns `false` for that condition, so every category fails it and the report lists no rows. For the second class Actual matches or does not match as JavaScript would. In both cases Veritas refuses the filter and shows a problem (the card or report is reported as unsupported) instead of quietly matching nothing. Ryan ruled so on 2026-12-03: a silently empty report reads as no spending. Recorded in PAR-0, PAR-13 and D84. **The port otherwise follows JavaScript's meaning** (`jsregex.rs`): `\d`, `\w`, `\s` and `\b` are ASCII or JavaScript's own sets (`\w` is `[A-Za-z0-9_]`, `\d` is `[0-9]`), `.` also stops at `\r`, U+2028 and U+2029 and counts UTF-16 units as JavaScript does, a lone `]` or `}` is literal, and character classes treat `&&`, `--` and `[` as plain characters. Where the port cannot give JavaScript's answer, it refuses (above).

**Worked examples, in cents.**

| Case | Setup | Expected |
|---|---|---|
| E1 Budget line | Groceries 50000, Gym 3000 and Rent 120000 budgeted for the month. Spending card filter `category matches "^g"` | 0 (26.11: 53000, case-insensitive). With `"^G"`: 53000. With `category is null`: 0 (26.11: 173000) |
| E2 Empty rows are not restored | Groceries (visible, no activity), Gym (hidden group, spent -1000), Rent. Condition `category oneOf [Groceries]`, "show empty rows" on, "show hidden" off | The only row is Groceries at 0. Rent and Gym are not restored |
| E3 Optional rows | No conditions, "show uncategorized" off, "show off budget" off | The Uncategorized, Transfers and Off budget rows are absent even with "show empty rows" on |
| E4 Excluded with money | `category matches "^g"` and Groceries purchases of -40000 in range | The query fetches the -40000, but "Groceries" fails `^g` in memory, so the row is not listed and `totalDebts` is 0, not -40000 |
| E6 LIKE wildcards | Groceries, Gym, "Save 100" | `contains "g?oc"` lists Groceries (`?` is one character), and not Gym. `contains "g%s"` lists Groceries. `contains "100%"` lists Save 100, because `%` is a wildcard and "%100%%" matches it. `contains "100\%"` lists nothing, because the escaped `%` must be a literal percent sign |
| E7 `\d` is ASCII | `category matches "^\d+$"` and a category named with Arabic-Indic digits | Not matched, as in JavaScript (a plain Rust `\d` would match) |
| E5 A bad pattern | `category matches "("`, and separately `category matches "(?<=a)b"` (valid in JavaScript, not reproducible) | Actual: the first lists no rows, the second matches as JavaScript would. Veritas: both refused as unsupported (PAR-0, Ryan's ruling) |

**Difference.** No result differs except Rule 5's refusal (PAR-0, Ryan's ruling).

## PAR-12 The report editor's date clamp (`boundedRange`)

**Source.** `dc/components/reports/reportRanges.ts:5-118` (`validateStart`, `validateEnd`) and `:173-205` (`boundedRange`), called from `ReportSidebar.tsx:251,688,720` on every date pick in the custom report editor. Ported by #165.

**Definitions.** `earliest` is the date of the earliest transaction and `latest` is the date of the latest one, as `ReportSidebar` receives them. A range is a start and an end, as days (or `YYYY-MM` and `YYYY` keys, which `validateStart` and `validateEnd` first widen to a first or last day).

**Rule 1: the clamp.** After a pick, the range is bounded as follows. For the interval, `latest` is replaced: Daily, Weekly and Yearly use today, Monthly and Quarterly use the last day of today's month, and no interval keeps the latest transaction's date. Then `end` becomes `latest` if it is after it, and `start` becomes `earliest` if it is before it. Nothing else changes: `start` is not clamped to `latest`, and `end` is not clamped to `earliest`, so `start` can end up after `end` (a start pick after today with a Daily interval, for example). Actual does not repair that and neither does Veritas. The result's mode is always `'static'`, so a pick turns a rolling time frame into a fixed one.

**Rule 2: before the clamp.** `validateStart` and `validateEnd` first move the other end when the pick would cross it: if `end` is before the picked start, `end` becomes a fallback (Monthly start plus 180 days, Quarterly the chosen quarter and the three after it ending on a quarter boundary, Yearly 1095 days, Weekly the week end of start plus 180 days, Daily 6 days, otherwise 180 days), and an end pick that falls before `start` moves `start` back to a mirrored fallback (`validateEnd`, same lengths in the other direction). With no interval, `validateStart` hands the end on as a `YYYY-MM` key and `validateEnd` hands the start on that way. Weekly picks run through the week start and end of the firstDayOfWeek preference.

**Why it is money-relevant.** A saved report's dates decide what it sums. An end date in the future is trimmed in Actual's editor and a report that includes future-dated rows would total differently if Veritas kept it.

**Difference.** None.

**Examples.** Today is 2027-03-10, the earliest transaction is 2026-09-04 and the latest is 2027-03-02.

| Case | Pick | Result |
|---|---|---|
| P12-1 Weekly end in the future | Weekly, the end pick is the week of 2027-04-11 | `end` is 2027-03-10 (today), not the week's end |
| P12-2 Monthly end | Monthly, end pick 2027-05 | `dateEnd` 2027-05-31, `latest` 2027-03-31, so `end` is 2027-03-31 |
| P12-3 Start before the first row | Start pick 2026-01 | `start` becomes 2026-09-04 |
| P12-4 No interval | An end pick of 2027-05-20 (after the latest transaction), no interval | `end` becomes 2027-03-02 |
| P12-5 Crossing | Daily, start pick 2027-03-08 with the old end 2027-03-01 | The end falls back to 2027-03-14, then is clamped to today, 2027-03-10 |

## PAR-13 Open questions

PAR-10 is deliberately unused, so the old number is never reused. Do not fill the gap.

None. FIN-6 (notice only, no fix-up) and FIN-7 (reject all unreadable input) were ruled by Ryan on 2026-12-01 and are recorded in `classification.md` CLS-11, D83 and D84. The regex question was ruled by Ryan on 2026-12-03: Veritas refuses a category filter whose `matches` pattern it cannot use, and shows a problem, where the alternative was to match Actual and list no rows (PAR-11 rule 5, PAR-0, D84).
