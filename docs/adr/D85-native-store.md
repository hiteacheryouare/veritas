# D85. A Veritas-native store, with Actual as an adapter

- **Status:** accepted by Ryan, 2026-12-05 (answers at the end). Supersedes D3 and D52's storage clause. D4 and D5 stand.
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

### The format

| Option | Round trip | Actual bump cost | Verdict |
|---|---|---|---|
| A. Keep the Actual file as the working file (today) | By construction | Blocks Veritas-made budgets on every bump | Rejected: fails the general-purpose goal (context 1) |
| B. Native schema that models every Actual column and table | Only as good as our model of every column, including ones we never use | Every additive Actual migration becomes native schema work | Rejected: this is the churn we are trying to leave |
| C. Native schema for Veritas's model, plus the imported Actual db kept read-only as an **origin**, and export replays native state onto it | Unknown columns, tables and rule actions survive because nothing ever edits the origin | Native schema never moves with Actual; only the adapter does | **Chosen** |
| D. Native store, Actual export rebuilt from scratch each time | Loses anything Veritas doesn't model (bank-sync columns, CRDT tables, unknown widgets) | Low | Rejected: breaks R-IO-5 |

### Where a budget lives

Ryan's deciding criterion: whatever is easiest to back up and move between devices.

| Option | Back up | Move to another Mac | Sync folders (iCloud Drive, OneDrive, Dropbox) | Verdict |
|---|---|---|---|---|
| Per-budget folder in Application Support (today) | Only through Veritas's own backups; the folder is inside the sandbox container | Export, then import | Not reachable | Rejected: fails the criterion |
| Folder package (`Household.veritas/` with the db, origin and snapshots inside) | Finder shows one item | AirDrop zips it; email needs a manual zip | OneDrive, Dropbox and Google Drive sync a package as a plain folder, file by file, so another Mac can see a new db next to an old origin | Rejected: the torn-package case is the one that loses trust |
| **Single SQLite document file (`Household.veritas`)**, origin stored inside it, saved atomically | Copy the file. Time Machine, a USB stick and any sync client see one ordinary file | Copy, AirDrop or email one file | A sync client uploads whole files; an atomic save gives it one complete new file each time | **Chosen** |

## Decision

### 1. The document file

- A budget is one file, `<name>.veritas`, wherever the user saves it: Documents, iCloud Drive, a OneDrive folder. It is a SQLite database in the native schema (section 2), and opens through the standard document flow, so the sandbox grants access to the file the user picked (`files.user-selected.read-write`, app-scope bookmarks for Open Recent).
- **Everything needed to use the budget is inside the file:** the native tables, the Actual origin (section 3) as a content-addressed BLOB table, and a `document` row with the budget id, a save generation, the parent generation, the saving device's name and the save time.
- **The file on disk is never edited in place.** Veritas edits a working copy in its container (WAL, `synchronous=FULL`, one action = one SQLite transaction, R-REL-1). After a commit it saves the document by `VACUUM INTO` a temp file next to the document, sets `journal_mode=DELETE` on it, fsyncs it, then replaces the document atomically through `NSFileCoordinator`. Saves are debounced: about 2 seconds after the last commit, at most 30 seconds apart while editing continues, and always on close, quit and before an export.
- **So any copy is consistent.** The document is always a complete, checkpointed, single-file database in rollback-journal mode. No `-wal`, `-shm` or `-journal` file sits next to it at any time, open or closed, because Veritas never opens the document itself for writing.
- **Durability.** The working copy has every committed action. The document can lag it by the debounce window. After a crash, the next launch finds the working copy one or more generations ahead and saves it before anything else. The only loss window is a Mac that dies outright while only the document survives elsewhere: at most the last 30 seconds.
- **Snapshots stay on this Mac**, in the container, keyed by budget id (R-REL-3, unchanged retention). They are local history, not part of the document. The daily Actual zip and a copy of the `.veritas` file go to the backup folder (section 5).

### 2. The native schema

- `STRICT` tables with `FOREIGN KEY`s and `PRAGMA foreign_keys = ON`. CHECK constraints hold enums such as account treatment and goal status. The invariant audit keeps the rules a foreign key can't express: transfer pairs, split sums, mapping cycles (R-REL-2).
- Encodings stay as the domain already has them: money is `i64` cents at 2 implied decimals (D83), dates `YYYYMMDD` integers, months `YYYYMM` integers. Ids stay UUIDv4 text, and an imported row keeps its Actual id, so the adapter needs no id map.
- Veritas versions its schema in its own `schema_migrations` table with forward-only migrations compiled into the binary. Actual's `__migrations__` never appears in the native file. A document from a newer Veritas opens read-only with an explanation.
- **Phase B mirrors `BudgetData` one table per map**, so the store is a serialization of the model the engine already trusts. Veritas-shaped entities (first-class goals, account treatments, tag colors, valuations, bills) arrive in Phase C, one migration and one adapter mapping at a time.

### 3. Actual becomes an adapter

A new crate, `veritas-actual`, takes everything that knows Actual's physical names: today's `veritas-store` reader, writer, audit, template and starter rows, plus `veritas-interop`'s manifest, zip handling and canonical dump. The rule "only one crate knows Actual column names" (PLAN Appendix C) moves to it unchanged. `veritas-store` becomes the native store.

- **Import.** Unzip with today's safety rules (R-IO-1), store the db bytes in the document's origin table by SHA-256, read them with today's reader into `BudgetData`, write that through the native store. Veritas-only data in the file's `veritas_*` tables is read as today, so a Veritas export re-imports with goals, kinds and the rest intact.
- **Export.** Write the origin, or the pinned template for a budget born in Veritas, to a temp file. Read it back into `BudgetData` with the same reader. Diff that against the native `BudgetData` into `Change` deltas and apply them with today's Actual writer: partial updates, tombstones, Actual's insert defaults. Write the Veritas-only data into `veritas_*` tables in that file, as today (D4). Then empty `kvcache`, set `journal_mode=DELETE`, zip, rename (PLAN §6.2's last steps, unchanged).
- **Export self-check.** Before the rename, read the produced file back with the Actual reader and compare its `BudgetData` with the native one on every modeled entity. Any difference refuses the export and names the entity.
- **Origins and Actual versions.** An origin keeps the migration set it was imported with. The writer writes only columns present in the target file (`PRAGMA table_info`), and Actual applies its own missing post-cutoff migrations on load (docs/actual-format.md §3.7). A budget born in Veritas exports onto the current template, so it always targets the current pin.
- **Files from a newer Actual** import read-write when every unknown migration is after Actual's additive-only cutoff, as Actual's own validity rule allows. Their origin keeps the newer migrations, and the writer leaves the columns it doesn't know alone. A file Actual itself would refuse is still refused. This replaces R-IO-7's read-only rule for imports.

### 4. Sync folders and other devices

| Risk | What Veritas does |
|---|---|
| The same budget open on two Macs, both saving | While a document is open, Veritas writes a small lease file `.<name>.veritas.lease` next to it (device name, budget id, heartbeat every 60 seconds) and deletes it on close. A lease left by a crash goes stale after 10 minutes and is removed by the next open. Opening a document whose lease is from another device and less than 10 minutes old shows "Open on {device} since {time}" with Open read-only (default) or Open anyway. Sync delay makes the lease advisory, so the next row is the real guard |
| A sync client makes a conflicted copy ("Household (Ryan's MacBook's conflicted copy).veritas", iCloud's "Household 2.veritas") | Each save records its parent generation. On open, and when `NSFilePresenter` reports a new file in the folder, Veritas looks for other `.veritas` files with the same budget id. Two files whose generations don't descend from each other are a conflict. Veritas shows both (device, save time, transaction counts), the user keeps one, and the other is moved aside, never deleted and never merged |
| The document changes on disk while open (sync brought in another device's save) | If the working copy has nothing unsaved, Veritas reloads from the document. If it does, that's a conflict, handled as above |
| A placeholder or half-downloaded file (iCloud "Optimize Mac Storage", OneDrive Files On-Demand) | Read through `NSFileCoordinator`, which waits for the download. Before adopting, check the SQLite header, `PRAGMA integrity_check` and the `document` row. Refuse a file that fails, with the reason |
| A sync client uploads mid-save | It can't: the document is replaced in one rename, so a client sees the old file or the new one |
| Moving to another Mac | Copy the file and open it. The working copy and snapshots on the old Mac stay there until that Mac deletes them (Settings › Storage lists them) |

### 5. What happens to the reliability guarantees

| Guarantee (PLAN §6.2, §6.6) | After D85 |
|---|---|
| One action = one SQLite transaction (R-REL-1) | Unchanged, on the working copy |
| WAL, `synchronous=FULL`, busy timeout, bundled SQLite | Unchanged for the working copy. `foreign_keys` goes from OFF to ON. The document itself is rollback-journal mode and only ever replaced whole |
| Audit on open and before export (R-REL-2) | Two audits: the native one on open, and today's Actual audit on the produced export file before rename |
| Snapshots via `VACUUM INTO`, retention tiers (R-REL-3) | Unchanged, kept per budget id on this Mac |
| Scheduled Actual zip (R-REL-4) | **On by default, daily.** Onboarding asks for the backup folder. Each run writes the Actual zip and a copy of the `.veritas` file, both atomically |
| Create in a temp folder, rename into place | Becomes: build the document in a temp file next to its destination, then rename |
| Crash harness (SIGKILL during edits) | Extended to saves, imports and exports |
| Single-writer lock (R-REL-6) | Per budget id on this Mac, as today. Across Macs, the lease and conflict detection in section 4 |
| Undo (R-REL-5), no panics across FFI (R-REL-7) | Unchanged |
| "Export is trivial and safe" | **No longer true.** Export is replay plus self-check, proven by the tests below |
| "If Veritas dies, Actual opens the data" | **Holds through the daily Actual zip, not the working file.** The native schema is documented in `docs/native-format.md` and stays plain SQLite. The JSON export (D86) is a second way out |

### 6. Proving the round trip

The canonical dump and the oracle stay the referee. Test families, extending PLAN §6.4:

1. **Round trip (R-IO-3).** `dump(export(import(zip))) == dump(zip)` for every fixture, now through the native store. With no edits the diff is empty, so the export is the origin plus `veritas_*` tables, which the comparison already ignores.
2. **Edit round trip (R-IO-4), new.** A proptest op sequence runs through Veritas (import, native edits, export) and through the oracle's `apply` on the original zip. Raw dumps of both must match on Actual's tables, modulo ids Veritas generates (matched by a recorded id map).
3. **Replay equals today (Phase A only).** For every fixture and op sequence, export by replay must equal today's `VACUUM INTO` export in dump.
4. **Differential math (R-BUD-1, R-RULE-1).** Unchanged: the engine still reads `BudgetData`.
5. **Actual acceptance.** Unchanged, plus one case: an origin imported at pin N-1 exports into a file that Actual at pin N opens cleanly.
6. **Document saves, new.** Kill the process during a save and check the document is the old or the new generation, never a mix. Copy the document at random moments during an editing session and check every copy opens, passes the audit and equals some saved generation. Two copies edited apart are detected as a conflict.
7. **Shadow run.** `cargo xtask shadow` gains the native hop and still prints counts only (counts-only rule for `fixtures/private/`).

### 7. Keeping Actual parity cheap

- `docs/actual-bump.md` keeps its shape. Step 3 touches `veritas-actual` only. The native schema and every crate above it don't change on a bump.
- A bump no longer blocks users. Documents are unaffected, and an export from a newer Actual imports under section 3's rule.
- Fixtures, the template and the manifest regenerate as today.

## Consequences

- **Gains.** No budget is stranded by an Actual release. A budget is one file you can copy, back up and move. Veritas concepts get real tables and enforced references. Actual's quirks stop leaking into new features.
- **Costs.** Two schemas to know. Export becomes code with failure modes. The document carries the origin, so an imported budget is roughly twice the size of its Actual db. Each save rewrites the whole file (tens of MB for the 100k-transaction fixture), off the main thread. Actual can't open the working file.
- **Unchanged.** Budget math parity, rule parity, undo, snapshots, the offline rule, `messages_crdt` and `messages_clock` never touched (D5).

## Migration plan

Every phase leaves Ryan's daily budget working. No phase changes his data in place.

| Phase | Ships | Daily-drivable because |
|---|---|---|
| A. Seam | Split `veritas-actual` out of `veritas-store` and `veritas-interop`. Add export-by-replay behind a test-only path, and family 3 proves it equals today's export | Nothing user-visible changes |
| B. Native document | `.veritas` documents mirroring `BudgetData`, with the working copy, atomic saves, leases and conflict detection. New budgets and imports produce documents. Export by replay with the self-check. Daily Actual zip on by default. Budgets in the old layout are listed as "Made by an earlier Veritas" with one action, Import, which runs the Actual importer on a copy of the old `db.sqlite` and saves a document where the user picks. The old folder is never modified or deleted by the app | Ryan exports from the current build first, then imports. The shadow run on that export must print `all checks pass` before he switches |
| C. Veritas-shaped model | One PR per concept: goals as their own table, account treatment and type, tag colors and hidden, bills, asset valuations (D88). Each lands with its adapter mapping and family 1 and 2 tests | Each concept is a native migration Veritas runs itself, with a snapshot first |
| D. Providers and AI | D86 and D87 build on the native store | Additive |
| E. Cleanup | Remove the old-layout listing once Ryan confirms his budgets moved | Ryan decides when |

Money-safety rules for the move: an Actual zip backup is written before the first import in a new build; the old budget folder is left alone; import refuses on any audit failure (PLAN §6.6) and on any round-trip mismatch the shadow run finds.

## Risks, most serious first

1. **Replay drops or garbles an edit at export.** Mitigations: family 2 on every PR that touches the adapter, the export self-check, and the daily backup being an Actual zip that has passed that check.
2. **Two Macs editing one file through a sync folder.** The lease is advisory because sync is slow, so conflict detection by generation lineage is what keeps both versions. Veritas never merges; the user picks.
3. **Origins at older pins.** Writing into an origin whose schema is older than the pin depends on Actual's post-cutoff migrations staying additive. Family 5 tests it on every bump. A destructive Actual migration stops the bump for a ruling, as `docs/actual-bump.md` already says.
4. **Save cost on large budgets.** A whole-file rewrite every few seconds while editing. It runs off the main thread and is debounced; the 100k fixture gets a benchmark with a budget in `docs/acceptance.md` before Phase B ships.
5. **Mirror first, redesign later, means two migrations of the same data.** Accepted on purpose: a regression then points at either the storage swap or a model change, not both.

## Decisions (Ryan, 2026-12-05)

1. **Where budgets live:** whatever is easiest to back up and move between devices. Decided above: a single `.veritas` document file, saved atomically, with the Actual origin inside it.
2. **Backups:** a daily Actual-format zip, on by default and set during onboarding, with a copy of the `.veritas` file beside it.
3. **Imports from a newer Actual:** read-write when every unknown migration is post-cutoff (section 3).
4. **Mirror first:** Phase B mirrors `BudgetData` before any model redesign.
5. **Ryan's current budgets:** export from today's build and import into the new one. No automatic conversion.
