# D86. Import and export providers

- **Status:** accepted by Ryan, 2026-12-05 (answers at the end). Supersedes D53 (first launch).
- **Date:** 2026-12-05
- **Depends on:** D85. Importers write into the native store through the same `Change` path as every command, and exporters read `BudgetData`. Actual export stays the D85 adapter, so it is the one provider that is lossless.

## Context

Ryan, 2026-12-05. Import: YNAB's export (plan and register CSVs), bank files (OFX, QFX, QIF, and CSV with a column mapper), and Monarch, Copilot and Mint transaction CSVs. Export: Actual (lossless), YNAB-compatible CSV, OFX per account, plain CSV, and JSON with a documented schema. Onboarding comes first and import happens inside it. All parsing stays offline, in Rust.

Format facts this ADR relies on (checked 2026-12-05; "unverified" means only third-party sources exist):

- YNAB's "Export plan" writes two files, a plan CSV and a transaction register CSV (TSV for currencies that use a comma), and **does not include targets or category notes** (support.ynab.com, "How to export plan data"). Column headers are not documented by YNAB. Third-party readers see `Category Group, Category, Month, Assigned, Activity, Available` and `Account, Date, Payee, Category Group, Category, Memo, Outflow, Inflow, Cleared, Flag` (unverified). Transfers show as payee `Transfer : <Account>` on both legs. Split structure is not reliably present.
- YNAB's own file import accepts CSV, OFX, QFX and QIF, mapping a CSV to Date, Payee, Memo, Outflow and Inflow. Categories and splits can't be imported (support.ynab.com, "File-based import").
- Mint (shut down 2024): `Date, Description, Original Description, Amount, Transaction Type, Category, Account Name, Labels, Notes`, positive amounts with `debit`/`credit` (unverified). Monarch: `Merchant, Original Statement, Amount, Category, Notes, Tags, Account`, negative is money out (unverified). Copilot documents its fields but not literal headers or signs.
- Quicken may reject a QFX whose `INTU.BID` isn't a registered institution (community reports only).

## Options considered

| Question | Options | Choice |
|---|---|---|
| Where providers live | Swift / a Rust crate behind FFI | Rust crate `veritas-providers`. Parsing stays offline and testable without the app |
| What an importer returns | Domain `Change`s directly / a neutral staging plan the user reviews first | Staging plan (`ImportPlan`). Mapping and dedupe need the user before anything is written |
| Header presets for app CSVs | Trust presets / presets plus the generic mapper as fallback | Presets plus fallback, because most headers above are unverified |
| QFX export | Ship it / OFX only | OFX only (Ryan). QFX files still import, since a QFX is an OFX file with Intuit tags |
| OFX/QIF parsing | Third-party crate / hand-written | Hand-written. The OFX crates found are either libofx wrappers, XML-only or stale; QIF is a small line format. Ryan declined `quick-xml`, so OFX 2.x gets a minimal hand-written XML reader too |
| Legacy text encodings | `encoding_rs` / hand-written | Hand-written (Ryan declined `encoding_rs`): UTF-8 with or without BOM, then Windows-1252 through a 32-entry table for 0x80 to 0x9F, of which Latin-1 is a subset. Any other encoding is refused with its name if the file declares one |

## Decision

### 1. The interface

```rust
pub trait ImportProvider {
	fn id(&self) -> ProviderId;                       // "ynab", "ofx", "qif", "csv", "mint", ...
	fn sniff(&self, input: &ImportInput) -> Sniff;    // Yes, Maybe(reason), No
	fn parse(&self, input: &ImportInput, options: &ImportOptions) -> Result<ImportPlan, ImportError>;
}

pub trait ExportProvider {
	fn id(&self) -> ProviderId;
	fn export(&self, data: &BudgetData, scope: &ExportScope, options: &ExportOptions) -> Result<ExportArtifact, CoreError>;
}
```

- `ImportInput` is bytes plus a file name. Providers never touch the filesystem; the app reads the user-selected file (sandbox: `files.user-selected.read-write`).
- `ImportPlan` holds staged accounts, category groups, categories, payees, transactions (each with an `external_id` when the source has one), budget months, and a `losses: Vec<Loss>` list with counts ("12 split lines merged into their parent"). It also lists the `mapping` decisions still open: which staged account is which existing account, which staged category is which existing one, and unmapped CSV columns.
- The session turns a reviewed plan into `Change`s and applies them as **one action**: one SQLite transaction, one undo step, a `SnapshotReason::Import` snapshot first (R-REL-1, R-REL-3, R-REL-5).
- Two import shapes. A **whole-budget import** (Actual, YNAB, Veritas JSON) creates a new budget. A **transaction import** (OFX, QFX, QIF, CSV, app CSVs) adds to an existing budget, or to the one onboarding is building.
- A saved CSV mapping is stored per account in the native store, so the next file from that bank needs no mapping.

### 2. Mapping and what is lost, per provider

| Provider | Comes over | Lost or changed, stated in the import summary |
|---|---|---|
| **Actual zip** (import and export) | Everything (D85) | Nothing for Actual's data. `kvcache` is emptied, as Actual does |
| **YNAB plan + register** | Accounts (from register `Account`), category groups and categories, monthly `Assigned` as budget amounts, transactions with payee, memo, cleared state (`Reconciled` sets reconciled), transfers paired from `Transfer : X` legs by date, amount and accounts | **Targets** (YNAB doesn't export them; a "Set goals now" step follows the import, listing categories that look like savings targets). **Category notes**. **Flags** become a `#flag-<color>` tag. **Splits** when the CSV shows only lines. **Credit Card Payment categories** have no Veritas equivalent: their assigned amounts go into a review list, and cards are on-budget as in D8. Starting balances become Veritas starting-balance rows. Veritas recomputes Available with its own (Actual's) math and lists every month where it differs from YNAB's `Available` column, rather than forcing it to match |
| **OFX / QFX** | Per statement: account id and type, transactions (`FITID`, `DTPOSTED`, `TRNAMT`, `NAME`, `MEMO`, `CHECKNUM`), ledger balance for a reconcile prompt. Investment statements feed D88's valuation | `TRNTYPE` beyond debit/credit, `SIC`, payee address, Intuit-specific tags. No categories (rules and payee memory fill them as for a hand-typed row, R-RULE-1) |
| **QIF** | `!Type:Bank`, `Cash`, `CCard`, `Oth A`, `Oth L` records: date, amount, payee, memo, number, cleared, category, `[Account]` transfers, `S`/`E`/`$` splits | `!Type:Invst` (refused with a message), memorized transactions. Classes become tags. Date dialects (`M/D'YY`, `D/M/Y`) need the user to confirm an ambiguous file once |
| **Bank CSV** | What the user maps: date, amount or debit/credit, payee, memo, optional category, optional balance | Anything unmapped. The mapper shows the first rows parsed before import |
| **Mint / Monarch / Copilot CSV** | Account (by name, matched or created), date, payee, original description (kept as imported payee text), amount, category (matched by name or created), tags/labels, notes | Their category hierarchy beyond one level, "excluded" flags, recurring markers, Monarch's `Owner`. Presets are checked against headers; if headers don't match, the generic mapper opens pre-filled |
| **YNAB-compatible export** | Per account, a CSV with `Date, Payee, Memo, Outflow, Inflow`, which YNAB's file import reads. A plan CSV in the export's column layout is included for reference | Categories, splits and budgets can't go into YNAB by file (YNAB's own limit) |
| **OFX export** | Per account and date range: OFX 2.2 statement with transactions and ledger balance. `FITID` is the Veritas transaction id. No QFX | Categories, splits (exported as their lines' total), budgets |
| **Plain CSV** | A zip of `transactions.csv` (split lines flattened with a parent id column), `accounts.csv`, `categories.csv`, `budget.csv` | Rules, bills, goals, reports. A README lists the columns |
| **Veritas JSON** | The whole native model, versioned (`veritas.export/1`), documented in `docs/schemas/export-1.md` with a hand-written `export-1.schema.json` that a test checks against the Rust types and every fixture. It also carries the budget's Actual origin (D85) as a base64 field, on by default, so a JSON export re-imported and then exported to Actual keeps what Veritas doesn't model. Import restores it exactly | Nothing with the origin included. With "Leave out Actual data" checked (a smaller file), the data only the origin holds is lost: unmodeled Actual columns and tables (bank-sync fields, `messages_crdt`, unknown widget types and rule actions, templates), which R-IO-5 otherwise passes through. The export summary says so. Either way this is the non-Actual escape hatch D85 relies on |

### 3. Dedupe on re-import

A native table `import_source(transaction_id, provider, account_id, external_id, fingerprint, batch_id)` records where each imported row came from.

1. **Stable id first.** OFX/QFX `FITID` per account, Actual's `financial_id`, a Monarch transaction id if present. A seen id is skipped.
2. **Fingerprint second**, for sources without ids: `account, date, amount, normalized payee, n`, where `n` is the row's position among identical rows in that file, so two identical coffees on one day stay two rows. Re-importing the same file adds nothing.
3. **Match hand-entered rows.** Ryan types transactions himself, so an imported row that has the same account and amount as an unmatched existing row within ±4 days is shown as "matches your entry" and is not added. Accepting it always takes a click; nothing is matched automatically. Accepting attaches the external id to the existing row. Nothing is merged or deleted without the user seeing it.
4. On Actual export, `external_id` goes to `financial_id`, so Actual's own matching works on the result.

### 4. Onboarding, with import inside it

There is one way in, onboarding, and import is a step inside it. It replaces D53's two equal choices.

1. **Budget basics.** Name, currency and number format (R-IO-0).
2. **"Are you coming from another app?"** Choices: No, starting fresh / Actual / YNAB / Mint, Monarch or Copilot / A bank file (OFX, QFX, QIF or CSV). Picking an app opens a file picker and the core sniffs the file, so a wrong pick is caught ("This looks like a YNAB export").
3. **Map.** Only for an import: match staged accounts and categories to new or starter ones, and map CSV columns where needed. A whole-budget import (Actual, YNAB) skips the starter categories and brings its own.
4. **What won't come over.** The plan's loss list, in counts, before anything is written.
5. **Accounts.** For a fresh start, today's accounts step (D59, D61). For an import, any accounts the file didn't have.
6. **Backups.** Pick the folder for the daily Actual zip, which is on by default (D85).
7. **Import, then land on the Budget screen** with an import report. A YNAB import continues to "Set goals now".

Later imports (a new bank statement, a second app's CSV) use the same map-and-review steps from File › Import, outside onboarding. The flow needs mockups and Ryan's sign-off before UI work (PLAN §5.3).

## Test strategy

- `fixtures/synthetic/providers/<provider>/`: hand-written files built from each format's public description, never from a real account. Each covers sign conventions, encodings (UTF-8 with and without BOM, Windows-1252), CRLF, quoted newlines, empty files, and one hostile file.
- Golden `ImportPlan` snapshots with `insta` (approved dev dependency).
- Round trips: Veritas JSON export then import equals the original model; CSV and OFX export then import equals the original transactions for the fields those formats carry; Actual uses D85's families.
- Dedupe: the same file twice adds 0 rows; overlapping statements add only the new rows; a hand-typed row is offered as a match.
- `cargo fuzz` targets for every parser (approved). Hostile input returns a typed error and never panics (R-REL-7).
- Where a header preset is unverified, a test pins our assumption and names the source, so a real file that disagrees fails one clear test.

## Dependencies (Ryan, 2026-12-05)

| Crate | Version (date) | License | Maintenance | Ruling |
|---|---|---|---|---|
| `csv` | 1.4.0 (2025-10-17) | Unlicense OR MIT | BurntSushi; very widely used | **Approved.** Added to PLAN Appendix B |
| `encoding_rs` | 0.8.44 (2026-10-30) | (Apache-2.0 OR MIT) AND BSD-3-Clause | Mozilla | Declined. Windows-1252 decoding is hand-written |
| `quick-xml` | 0.42.0 (2026-08-22) | MIT | Very active | Declined. OFX 2.x gets a minimal hand-written XML reader: elements, attributes it ignores, the five predefined entities, numeric character references and CDATA; no DTDs, no external entities |
| `schemars` | 1.2.3 (2026-10-12) | MIT | Active | Declined. JSON Schemas are hand-written, and a test checks each one against the Rust types and every fixture |

Never asked for: OFX crates (`ofx` appears to wrap GPL libofx, unverified; `ofx-rs` is XML-only and young; `sgmlish` has had no release since 2021), QIF crates, `rust_decimal` (amounts parse to `i64` cents by hand, never through floats), `strsim`, `chardetng`, any JSON Schema validator (serde types with `deny_unknown_fields` plus a `version` field do the validating). Versions and licenses are from crates.io on 2026-12-05.

## Consequences

- One review step and one undo step for every import, whatever the source.
- Lossiness is shown before the user commits, in counts, per provider.
- Presets for undocumented app CSVs will sometimes be wrong; the fallback mapper keeps that from blocking an import.
- Actual stays the only lossless two-way format besides Veritas JSON.

## Migration plan

| Phase | Ships | Daily-drivable because |
|---|---|---|
| 1 | `veritas-providers` with the trait, `ImportPlan`, Veritas JSON export and import, plain CSV export | Additive. JSON export is a second backup format from day one |
| 2 | OFX/QFX and QIF import with dedupe, into an existing account | Ryan can keep typing by hand and import only when he wants |
| 3 | Bank CSV with the mapper and saved mappings; Mint, Monarch and Copilot presets | Additive |
| 4 | YNAB import as a whole-budget import; onboarding with the import step after Ryan signs off the mockups | First launch changes only after sign-off |
| 5 | YNAB-compatible CSV export, OFX export | Additive |

## Decisions (Ryan, 2026-12-05)

1. **Dependencies:** `csv` approved; `encoding_rs`, `quick-xml` and `schemars` declined (table above).
2. **Match window:** ±4 days, and a match always takes a click.
3. **YNAB targets:** a "Set goals now" step after a YNAB import.
4. **Flags and QIF classes:** kept as tags.
5. **QFX export:** dropped. OFX only.
6. **Onboarding:** one onboarding flow with import inside it (section 4), not two doors.
