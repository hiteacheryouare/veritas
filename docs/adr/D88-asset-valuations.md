# D88. Assets whose value moves on its own

- **Status:** accepted by Ryan, 2026-12-05 (answers at the end). The finance rules are Fred's, in `docs/finance/valuations.md` (VAL-1 to VAL-17). Fred wrote that spec, so an independent Fred instance signs it off (D49). Where this ADR and the spec disagree, the spec wins.
- **Date:** 2026-12-05
- **Depends on:** D85 for the native `asset_valuation` table and the Actual adapter mapping. D86 for statement import (OFX investment statements, brokerage CSV).

## Context

Investments, a house and a car change value without a transaction. Today the only way to show that is a hand-typed transaction in an off-budget account, which CLS-4 row 11 classifies as an `adjustment` with source `offbudget_revaluation` and the equity statement reports as E5 (statements.md ST-4). There is no value history, no reminder and no statement import.

Ryan picked, 2026-12-05:

1. **Update value.** Type today's value; Veritas books the difference as a change in asset value, never income or spending, and keeps a value history.
2. **Staleness nudges.** A per-account cadence; overdue assets get a gentle badge and one "Update all values" sheet.
3. **Import a statement.** A brokerage CSV or OFX sets the value.

## Options considered

| Question | Options | Choice |
|---|---|---|
| What is stored | Adjustment transactions only (today) / a fixed adjustment entered once / valuations as the record, adjustment derived from them | Derived (VAL-3). A fixed adjustment stops matching the typed value as soon as a contribution is back-dated |
| Which accounts | Any account / off-budget asset accounts only | Off-budget assets only (VAL-2.1, VAL-2.2) |
| Between two valuations | Steps / straight line | Steps (VAL-6). A line between valuations is an invented number and breaks the equity identity |
| Forecast | Zero growth / trend from past valuations | Zero growth (VAL-7). Few points, mixed with contributions, no error measure |
| What Actual gets | A Veritas-only table / balance-adjustment rows / both | Both (VAL-11): rows so Actual's balances match, the table so a re-import restores the history |
| The word on screen | "Unrealized gain or loss" / "Changes in asset value" | "Changes in asset value" (Ryan) |

## Decision

### Fred's rulings

| # | Topic | Ruling | Spec |
|---|---|---|---|
| 1 | Derived adjustment | `A_i = V_i - B_i`, where `B_i` is the balance at the end of the valuation date without that row. So the balance on a valuation date always equals the typed value, except at Actual import, where the file's balance sets the value first. Editing a valuation moves only its own adjustment and the next one, in opposite directions. Deleting one merges its adjustment into the next, except the opening value: deleting it keeps that amount as a real starting-balance row on the same date (the prompt says so), so opening wealth never turns into a change in value. A first valuation on an account with no rows is a `starting_balance` (E3), so a newly entered 300,000.00 house is not a 300,000.00 gain | VAL-3, VAL-4.2 |
| 2 | Net Profit, Net cash flow, Income statement | Never appear. No label or note there | VAL-5 |
| 3 | Sankey | Excluded. ST-8's invariants hold (statements.md X-11) | VAL-5 |
| 4 | Statements | Balance sheet shows the value as of D with a muted "Updated {date}". Closing a valued account with a non-zero balance first asks for its value on the closing date (0 if gone), so the close never leaves a stale value. E5 is labeled "Changes in asset value", one line, by account on drilldown. Cash flow statement: absent (off budget). R-REP-7 still closes to the cent with no plug | VAL-5, ST-4 |
| 5 | Charts | Steps on the valuation date, flat between. Since D93 the account graph eases into each change, and the values are unchanged | VAL-6 |
| 6 | Forecasts | Values held at the last update. The screen says "Asset values are held at their last update. No change in value is assumed." | VAL-7 |
| 7 | Money in and out | A contribution stays `savings_contribution`. A withdrawal or sale to checking is the same rule reversed. For a sale, record the transfer first, then the value after it (0 if the asset is gone), because a valuation states the end of its date. Reinvested dividends and fees charged inside the account have no rows; the next value contains them. Cash dividends to checking are income; fees paid from checking are expenses | VAL-8 |
| 8 | On-budget accounts | Refused: "Budget accounts take their balance from transactions. Use Reconcile." An account with valuations can't be switched to on budget, and can't take a Loan label (VAL-2.3, VAL-2.8). The first valuation on an account with kind unset sets it to Asset in the same step; if that account's balance is negative, Veritas refuses with "Set the account type first." so a valuation can't erase a debt (Ryan) | VAL-2.1, VAL-2.2, VAL-2.3, VAL-2.8 |
| 9 | Statement import | The statement's total value, cash included, becomes a valuation on its end date and always wins. Deposits and withdrawals import as deduped transfer legs. Activity inside the account is skipped, with no toggle in v1 | VAL-10 |
| 10 | Realized vs unrealized | Calling every difference "unrealized" isn't honest: dividends kept in the account and fees taken inside are realized, and Veritas has no lots or cost basis. Labels say "Changes in asset value". A car's depreciation is a negative change in value, never an expense. Valuations never reach a tax bucket | VAL-9, VAL-14 |
| 11 | Round trip to Actual | See below | VAL-11 |
| 12 | Cadence | Brokerage monthly, Retirement quarterly, House yearly, Vehicle yearly, Other asset yearly (the labels of statements.md ST-11.10.1), chosen from the label at creation and never recomputed. Existing and imported accounts start `off` | VAL-12 |
| 13 | Wrapped and Mo Nee | Wrapped's net-worth breakdown uses the same "Changes in asset value" line. Mo Nee gets no valuation tool in v1 and never calls a valuation income, spending or a return | VAL-13 |

### Storage (D85)

- Native table `asset_valuation(id, account_id, date, value, source, note, created_at)`, `source` in `manual`, `statement`, `import`, plus a `needs_review` flag (VAL-11.4). `account_id` carries no foreign key: accounts round-trip through Actual, whose Reset sync can hard-delete a tombstoned account (D85 §2). A valuation whose account is missing is kept and reported by the audit, like an orphaned goal. One valuation per account per date; a second one on the same date replaces the first as one undo step (VAL-2.4).
- `account.valuation_cadence` in `off`, `monthly`, `quarterly`, `yearly`. "Overdue" is computed, never stored (VAL-12.1).
- Derived rows are computed in the core from valuations and real rows. They are classified rows for every report, and never stored as editable transactions in the native store.

### Round trip to Actual (D85 adapter)

- **Export.** Each derived row with a non-zero amount becomes a transaction in the valued account: no payee, no category, cleared, notes `Veritas value update`, a deterministic id from the valuation's id and a release number, so a row moved in Actual never shares an id with the next export's row (VAL-11.5). Every valuation, zero changes included, goes into a `veritas_asset_valuation` side table. The note is deliberately not Actual's `Reconciliation balance adjustment`, which CLS-5 reads as a reconciliation (VAL-11.2).
- **Import.** Rows whose id is in the side table are recognized as value updates. Without the side table, rows are recognized by the note and shape, and their valuations are recreated with source `import` (VAL-11.3).
- **The file's balance wins.** If a value-update row, or any earlier real row, was added, edited, moved or deleted in Actual, the valuation takes the file's balance and is flagged for review with the old value shown, so export, import, export stays identical (VAL-11.4, VAL-11.7).
- **What Actual shows.** Its balances and net worth match Veritas to the cent. Its reports see uncategorized off-budget rows; its budget and To Budget are unaffected (VAL-11.8).
- **What can't survive** if a tool drops the side table: `source`, `note` and zero-change confirmations. No balance is lost (VAL-11.9).
- **Derived rows and D85's comparisons.** Value-update adjustments exist in no transactions table in the native store, but they are real rows in an exported Actual file. D85's export diff, its export self-check and round-trip family 1 therefore compare the native model with every derived row materialized as the transaction it exports to, with its exported id (VAL-11.2). Without that step a no-edit round trip would show the value-update rows as differences.
- Tests: D85 family 1 on a fixture with valuations; family 2 with back-dated edits under a valuation; VT-16 in the spec.

### Statement import (D86)

The OFX importer adds positions and cash into one value for the statement's end date and shows "Value on {date}: {amount}" as an editable field before saving. A brokerage CSV maps its value column once per account through the D86 mapper. A statement in another currency is refused. Importing the same file twice changes nothing (VAL-10).

### Screens

- Account header: **Update value…** opens a sheet with a date (default today) and the value pre-filled; arithmetic works (R-BUD-3).
- Overdue badge: "Last updated {Mon d}". **Update all values…** opens one sheet, "Update values", one row per overdue account with a "Value today" field; blank rows aren't saved (VAL-12.4).
- The register shows derived rows labeled "Value update", read-only. Editing one opens its valuation (VAL-3.9). The account screen charts the value history as steps.
- Mockups and Ryan's sign-off come before UI work (PLAN §5.3).

## Consequences

- Net worth, the balance sheet and the equity statement show market value without inventing income or spending.
- Actual users keep matching balances after export, with less meaning attached to the rows.
- A back-dated contribution under a valuation changes that valuation's adjustment, not the value the user typed. That is intended: the typed value for a date is the fact.
- No percentage change or return is shown for a valued account anywhere (Ryan): not on the valuation, not in the register's change figure (ST-9.7), not in Wrapped's redacted shares. Veritas has no cost basis to compute one honestly, and a balance change that includes contributions would read as a return.

## Migration plan

| Phase | Ships | Daily-drivable because |
|---|---|---|
| 1 | `docs/finance/valuations.md` signed off by an independent Fred; no code | Spec only |
| 2 | Native `asset_valuation`, derived rows and the adapter mapping, after D85 Phase C's account-treatment step. **Landed** with D85 Phase C: native table `asset_valuations` (migration 7), side table `veritas_asset_valuation` ([actual-format.md](../actual-format.md) §3.12) | Existing hand-typed adjustments keep working as CLS-4 row 11 |
| 3 | Update value, the history chart, cadence (defaults by label), and Update all values. **Landed**: the Update value sheet, value history with its cadence, the "Last updated" badge, graph markers, Update all values, the closing value, the balance sheet caption, the Net worth footnote, the forecast note and Wrapped's line | Additive |
| 4 | Statement import through D86. **Landed**: an OFX or QFX investment statement's value fills the Update value sheet for review and saves with source `statement`. Imported through D86, the statement brings its deposit and withdrawal legs and its value in one undo step (VAL-10.5), and a brokerage CSV sets the value from an account or position value column (CSV-4.12) | Additive |

The `veritas_asset_valuation` side table is in `docs/actual-format.md` §3.12 and the schema contract.

## Decisions (Ryan, 2026-12-05)

1. **The word:** "Changes in asset value", on the equity statement and in Wrapped. "Unrealized", "gain" and "loss" are not used in labels.
2. **Account types:** Vehicle and Other asset are offered at setup, off budget, yearly cadence. The picker itself is statements.md ST-11.10.7's, which already offers all fifteen labels.
3. **Statement import:** skips activity inside the account and imports only deposits and withdrawals. No toggle in v1.
4. **Actual's own reconcile rows** in off-budget accounts stay reconciliation adjustments (E4).
5. **Cadence defaults:** as in ruling 12.
6. **Growth what-if:** deferred.
7. **Negative values:** refused in v1.
