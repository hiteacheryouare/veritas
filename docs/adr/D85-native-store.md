# D85. A Veritas-native store, with Actual as an adapter

- **Status:** proposed, waiting on Ryan. Supersedes D3 and D52's storage clause once accepted. D4 and D5 stand.
- **Date:** 2026-12-05
- **Depends on:** nothing. D86, D87 and D88 build on it.

## Context

Ryan, 2026-12-05: Veritas stops being "a better Actual" and becomes a general-purpose budgeting app. "It doesn't have to use [Actual's] format under the hood, it can use its own optimized format, as long as it can export to those formats relatively losslessly as we are today."

Today the working file is Actual's SQLite schema plus 14 `veritas_*` tables (PLAN §6.2, D3, D52). That costs us three things a general-purpose app can't carry:

1. **Every Actual release can strand a budget made in Veritas.** Veritas never writes `__migrations__`, so after a pin move a budget created under the old pin is "made by an older Actual" and must be opened in Actual first (D82, `CoreError` text in `veritas-domain/src/error.rs`). A user who has never installed Actual has no way forward.
2. **Veritas's own concepts are split across Actual's encodings.** A goal is a category, a `#goal` note line, per-month `zero_budgets.goal` rows and a `veritas_goal` row (D36). Account treatment lives in `accounts.offbudget`, `accounts.type` and `veritas_account_meta`. Nothing enforces references: Actual declares no foreign keys, so the audit does that job after the fact.
3. **The schema moves when Actual moves**, about once a month, whether or not Veritas cares about the change.

What already exists and makes a change affordable:

- The engine, rules, reports and forecast read an in-memory `BudgetData` (`veritas-domain/src/model.rs`), not SQL (PLAN §6.5).
- Every write is a list of `Change { before, after }` deltas applied through the `veritas_domain::Store` trait (`veritas-store/src/store_trait.rs`). The Actual writer behind it already does partial-column updates, tombstones and Actual's defaults.
- The canonical dump, the oracle and the shadow run already prove a round trip byte for byte (`docs/oracle.md`, `contracts/canonical-dump.md`, `docs/cutover.md`).

## Options considered

| Option | Round trip | Actual bump cost | Verdict |
|---|---|---|---|
| A. Keep the Actual file as the working file (today) | By construction | Blocks Veritas-made budgets on every bump | Rejected: fails the general-purpose goal (context 1) |
| B. Native schema that models every Actual column and table | Only as good as our model of every column, including ones we never use | Every additive Actual migration becomes native schema work | Rejected: this is the churn we are trying to leave |
| C. Native schema for Veritas's model, plus the imported Actual file kept read-only as an **origin**, and export replays native state onto it | Unknown columns, tables and rule actions survive because nothing ever edits the origin | Native schema never moves with Actual; only the adapter does | **Chosen** |
| D. Native store, Actual export rebuilt from scratch each time | Loses anything Veritas doesn't model (bank-sync columns, CRDT tables, unknown widgets) | Low | Rejected: breaks R-IO-5 |

## Decision

### 1. The working store

- One SQLite file per budget, `budget.sqlite`, in a Veritas-owned schema. Bundled SQLite as today.
- Tables are `STRICT`, declare `FOREIGN KEY`s, and run with `PRAGMA foreign_keys = ON`. CHECK constraints hold enums such as account treatment and goal status. The invariant audit keeps the rules a foreign key can't express: transfer pairs, split sums, mapping cycles (R-REL-2).
- Encodings stay as the domain already has them: money is `i64` cents at 2 implied decimals (D83), dates `YYYYMMDD` integers, months `YYYYMM` integers. Ids stay UUIDv4 text, and an imported row keeps its Actual id, so the adapter needs no id map.
- Veritas versions its schema in its own `schema_migrations` table with forward-only migrations compiled into the binary. Actual's `__migrations__` never appears in the native file.
- **Phase B mirrors `BudgetData` one table per map**, so the store is a serialization of the model the engine already trusts. Veritas-shaped entities (first-class goals, account treatments, tag colors, valuations, bills) arrive in Phase C, one migration and one adapter mapping at a time. The model is not redesigned in the same step as the storage swap.

Layout:

```
~/Library/Containers/<bundle id>/Data/Library/Application Support/Veritas/budgets/<id>/
  budget.sqlite          native store (WAL)
  origin/<sha256>.sqlite Actual db as imported, read-only, never opened for writing
  snapshots/             VACUUM INTO copies of budget.sqlite
```

### 2. Actual becomes an adapter

A new crate, `veritas-actual`, takes everything that knows Actual's physical names: today's `veritas-store` reader, writer, audit, template and starter rows, plus `veritas-interop`'s manifest, zip handling and canonical dump. The rule "only one crate knows Actual column names" (PLAN Appendix C) moves to it unchanged. `veritas-store` becomes the native store.

- **Import.** Unzip with today's safety rules (R-IO-1), copy the db into `origin/` by content hash, read it with today's reader into `BudgetData`, write that through the native store. Veritas-only data in the file's `veritas_*` tables is read as today, so a Veritas export re-imports with goals, kinds and the rest intact.
- **Export.** Copy the origin, or the pinned template for a budget born in Veritas, into a temp file. Read it back into `BudgetData` with the same reader. Diff that against the native `BudgetData` into `Change` deltas and apply them with today's Actual writer: partial updates, tombstones, Actual's insert defaults. Write the Veritas-only data into `veritas_*` tables in that file, as today (D4). Then empty `kvcache`, set `journal_mode=DELETE`, zip, rename (PLAN §6.2's last steps, unchanged).
- **Export self-check.** Before the rename, read the produced file back with the Actual reader and compare its `BudgetData` with the native one on every modeled entity. Any difference refuses the export and names the entity. This catches a replay bug before a bad file exists.
- **Origins and Actual versions.** An origin keeps the migration set it was imported with. The writer writes only columns present in the target file (`PRAGMA table_info`), and Actual applies its own missing post-cutoff migrations on load (docs/actual-format.md §3.7). A budget born in Veritas exports onto the current template, so it always targets the current pin and is never stranded.

### 3. What happens to the reliability guarantees

| Guarantee (PLAN §6.2, §6.6) | After D85 |
|---|---|
| One action = one SQLite transaction (R-REL-1) | Unchanged: same `Store` trait, native writer |
| WAL, `synchronous=FULL`, busy timeout, bundled SQLite | Unchanged. `foreign_keys` goes from OFF to ON |
| Audit on open and before export (R-REL-2) | Two audits: the native one on open, and today's Actual audit on the produced export file before rename |
| Snapshots via `VACUUM INTO`, retention tiers (R-REL-3) | Unchanged for `budget.sqlite`. Origins are content-addressed and shared by every snapshot, never pruned while a snapshot or the live store references them |
| Create in a temp folder, rename into place | Unchanged. Import adds one step: write and fsync the origin, then build the native file in the temp folder |
| Crash harness (SIGKILL during edits) | Extended to import, export and origin writes |
| Single-writer lock (R-REL-6), undo (R-REL-5), no panics across FFI (R-REL-7) | Unchanged |
| "Export is trivial and safe" | **No longer true.** Export is replay plus self-check, proven by the tests below |
| "If Veritas dies, Actual opens the data" | **Now holds through backups, not the working file.** Actual can't open `budget.sqlite`. The scheduled Actual zip (R-REL-4) and the documented JSON export (D86) are the escape hatches. The native schema is documented in `docs/native-format.md` and stays plain SQLite |

### 4. Proving the round trip

The canonical dump and the oracle stay the referee. Test families, extending PLAN §6.4:

1. **Round trip (R-IO-3).** `dump(export(import(zip))) == dump(zip)` for every fixture, now through the native store. With no edits the diff is empty, so the export is the origin plus `veritas_*` tables, which the comparison already ignores.
2. **Edit round trip (R-IO-4), new.** A proptest op sequence runs through Veritas (import, native edits, export) and through the oracle's `apply` on the original zip. Raw dumps of both must match on Actual's tables, modulo ids Veritas generates (matched by a recorded id map). This is the test that proves replay.
3. **Replay equals today (Phase A only).** For every fixture and op sequence, export by replay must be byte-identical in dump to today's `VACUUM INTO` export. This retires the old path with evidence.
4. **Differential math (R-BUD-1, R-RULE-1).** Unchanged: the engine still reads `BudgetData`.
5. **Actual acceptance.** Unchanged, plus one case: an origin imported at pin N-1 exports into a file that Actual at pin N opens cleanly.
6. **Shadow run.** `cargo xtask shadow` gains the native hop and still prints counts only (counts-only rule for `fixtures/private/`).

### 5. Keeping Actual parity cheap

- `docs/actual-bump.md` keeps its shape. Step 3 touches `veritas-actual` only. The native schema and every crate above it don't change on a bump.
- A bump no longer blocks users. Native budgets are unaffected, and an export from a newer Actual imports as long as its unknown migrations are post-cutoff (open question 3).
- Fixtures, the template and the manifest regenerate as today.

## Consequences

- **Gains.** No budget is stranded by an Actual release. Veritas concepts get real tables and enforced references. Actual's quirks (payee id in `description`, mapping tables) stop leaking into new features.
- **Costs.** Two schemas to know. Export becomes code with failure modes. Disk use grows by one origin per imported budget. A working file is no longer something Actual can open.
- **Unchanged.** Budget math parity, rule parity, undo, snapshots, the lock, the offline rule, `messages_crdt` and `messages_clock` never touched (D5).

## Migration plan

Every phase leaves Ryan's daily budget working. No phase changes his data in place.

| Phase | Ships | Daily-drivable because |
|---|---|---|
| A. Seam | Split `veritas-actual` out of `veritas-store` and `veritas-interop`. Add export-by-replay behind a test-only path, and family 3 proves it equals today's export | Nothing user-visible changes |
| B. Native mirror | `budget.sqlite` mirroring `BudgetData`. New budgets and imports go native with an origin. Export by replay with the self-check. Budgets in the old layout are listed as "Made by an earlier Veritas" with one action, Import, which runs the Actual importer on a copy of the old `db.sqlite` (it is an Actual db with `veritas_*` tables, so Veritas-only data comes along). The old file is never modified or deleted by the app | Ryan exports from the current build first, then imports. The shadow run on that export must print `all checks pass` before he switches |
| C. Veritas-shaped model | One PR per concept: goals as their own table, account treatment and type, tag colors and hidden, bills, asset valuations (D88). Each lands with its adapter mapping and family 1 and 2 tests | Each concept is a native migration Veritas runs itself, with a snapshot first |
| D. Providers and AI | D86 and D87 build on the native store | Additive |
| E. Cleanup | Remove the old-layout listing once Ryan confirms his budgets moved | Ryan decides when |

Money-safety rules for the move: an Actual zip backup is written before the first import in a new build; the old budget folder is left alone; import refuses on any audit failure (PLAN §6.6) and on any round-trip mismatch the shadow run finds.

## Risks, most serious first

1. **Replay drops or garbles an edit at export.** This is the new failure mode. Mitigations: family 2 on every PR that touches the adapter, the export self-check, and the scheduled backup being an Actual zip that has passed that check.
2. **Origins at older pins.** Writing into an origin whose schema is older than the pin depends on Actual's post-cutoff migrations staying additive. Family 5 tests it on every bump. A destructive Actual migration stops the bump for a ruling, as `docs/actual-bump.md` already says.
3. **Mirror first, redesign later, means two migrations of the same data.** Accepted on purpose: it keeps the storage swap separate from model changes, so a regression points at one of them.
4. **Recovery without Veritas now needs a backup.** If backups are off, the newest copy Actual can open is the last manual export. See open question 2.

## Open questions for Ryan

1. **Where budgets live.** Keep per-budget folders in Application Support (recommended for now), or move to a user-visible document file such as `Household.veritas`?
2. **Backups.** Should onboarding turn on the scheduled Actual zip by default, since the working file is no longer Actual-readable? Recommended: yes, daily, plus a native copy next to it.
3. **Imports from a newer Actual.** Accept them read-write when every unknown migration is post-cutoff, as Actual's own rule allows (recommended), or keep R-IO-7's read-only rule?
4. **Mirror first.** Approve Phase B mirroring `BudgetData` before any model redesign (recommended), or redesign while swapping?
5. **Your current budgets.** Is "export from today's build, import into the new one" acceptable for your working copies, with no automatic conversion (recommended, given pre-alpha)?
