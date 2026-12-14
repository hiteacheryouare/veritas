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
- **Everything needed to use the budget is inside the file:** the native tables, the Actual origin (section 3) as a content-addressed BLOB table, and a `document` row with the budget id, the generation, the lineage, the saving device's name and the save time.
- **Generations are random, never counted.** Every save mints a fresh UUIDv4 generation id. The `lineage` column holds the last 64 generation ids that file has carried, newest first, the current one included. A counter would let two Macs that both saved from generation 7 each write "8" and pass for each other. File F **descends from** generation g when g is in F's lineage. A lineage that no longer reaches back far enough to decide (more than 64 saves elsewhere) counts as diverged, which only costs the user one extra choice.
- **The file on disk is never edited in place.** Veritas edits a working copy in its container (WAL, `synchronous=FULL`, one action = one SQLite transaction, R-REL-1). After a commit it saves the document by `VACUUM INTO` a file in `FileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: documentURL, create: true)`, a system temp directory on the document's volume, sets `journal_mode=DELETE` on it, fsyncs it, then swaps it in with `FileManager.replaceItemAt(_:withItemAt:)` inside an `NSFileCoordinator` write with `.forReplacing`, and removes the temp directory. Nothing is written next to the document, which the sandbox would refuse: a user-selected file grants that file, not its folder. Apple's DTS calls a sporadic error 513 from this swap on Dropbox and other synced items a system bug, raised in cleanup after the swap has landed. On that error Veritas re-reads the on-disk generation id: if it is the id this save just minted, the save landed; otherwise it retries once after a second from a fresh copy, as DTS suggests, and that retry runs the every-save check below against the last saved id like any save. Saves are debounced: about 2 seconds after the last commit, at most 30 seconds apart while editing continues, and always on close, quit and before an export.
- **So any copy is consistent.** The document is always a complete, checkpointed, single-file database in rollback-journal mode. No `-wal`, `-shm` or `-journal` file sits next to it at any time, open or closed, because Veritas never opens the document itself for writing.
- **Durability.** The working copy has every committed action. The document can lag it by the debounce window. After a crash, the next launch finds commits in the working copy that the document lacks and saves them first, through the same check as any save. The only loss window is a Mac that dies outright while only the document survives elsewhere: at most the last 30 seconds.
- **Snapshots stay on this Mac**, in the container, keyed by the working-copy binding below (R-REL-3, unchanged retention). They are local history, not part of the document. The daily Actual zip and a copy of the `.veritas` file go to the backup folder (section 5).
- **Identity.** The `document` row's budget id is minted fresh by every new budget, every import (importing the same Actual zip twice gives two budgets), every Save As and every Duplicate. A copy made outside Veritas (Finder duplicate, a backup restored next to the original) keeps the id it was copied with, so the id alone never decides which file a working copy belongs to.
- **A working copy is bound to one file**, not to an id: the binding holds the budget id, a security-scoped bookmark to the file it was loaded from, the last generation id it saved or loaded, a pending id while a save is in flight, and a lineage. Loading a file adopts that file's lineage; each save appends its new id to it. Apple says a bookmark follows a file through renames; it does not say whether one survives `replaceItemAt`, so Veritas keeps the URL it holds open and refreshes the bookmark after every save. On open, Veritas resumes a working copy only when the bookmark resolves to the file being opened and that file's generation is the one the working copy last saw. A file whose generation moved on without this working copy is an external change (section 4). A file with a known budget id at a path the bookmark doesn't point to is judged by lineage. If its generation is in the working copy's lineage, it holds nothing this Mac hasn't seen (a Finder duplicate, a restored backup): Veritas says "This is a copy of {name}. It becomes a separate budget." Accepting gives the new working copy a new budget id at once, written to the file on its first save, so two open budgets never share snapshots, a lock or a D87 bridge folder. Otherwise it holds saves this working copy never saw, such as another Mac's work renamed to a conflicted copy, and the conflict flow in section 4 runs against the bookmarked file.
- **Every save checks first.** Inside the coordinated write, Veritas reads the on-disk document's generation id, opening it with `mode=ro&immutable=1` so SQLite creates nothing next to it. If it isn't the id this working copy last saved or loaded, the save stops and the conflict flow in section 4 runs. Nothing is overwritten without the user choosing. Before the swap, the new id is recorded as pending in the binding. On relaunch, an on-disk id equal to the pending one means this Mac's own save landed before a crash: Veritas adopts it as the last saved id instead of reporting a conflict.
- **Opening, creating and deleting (Ryan, 2026-12-13).** Open Budget keeps its in-app sheet, which lists the `.veritas` files this Mac has opened, most recent first, from their bookmarks; a file that no longer resolves is shown as missing, or dropped when it's gone from a connected drive. The sheet's Open Other… button shows an open panel filtered to `.veritas`, and File › Open Recent lists the same files. The app exports the `app.veritas.budget` type (extension `veritas`, conforming to `public.database` and `public.data`), so a double-click in Finder or a drop on the Dock opens a budget. New Budget and every import (an Actual zip, YNAB, a CSV, onboarding) ask where to save at once with a save panel, defaulting to Documents and named after the budget; cancelling makes nothing. Delete… moves the file to the Trash with `FileManager.trashItem` and removes this Mac's working copy, binding, lock and snapshots, and its confirmation says the file goes to the Trash. There is no "Made by an earlier Veritas" listing: the app no longer lists or creates budgets in the old container budgets folder, and never modifies or deletes that folder or anything in it.

### 2. The native schema

- `STRICT` tables with `PRAGMA foreign_keys = ON`, and CHECK constraints for enums such as account treatment and goal status.
- **Foreign keys only between tables that exist in Veritas alone.** A table round-trips through Actual when an export writes it to Actual's own tables (accounts, categories, category groups, payees, transactions, schedules, rules and the rest). Rows in those tables can vanish outside Veritas: Actual's Reset sync hard-deletes every tombstoned row in them (`reference/actual/packages/loot-core/src/server/sync/reset.ts`). So no reference into a round-tripping table carries a foreign key, even from a Veritas-native row: a goal's category, a valuation's account (D88), an import record's transaction and account (D86). Re-importing a Veritas export after a category was deleted in Actual and Reset sync ran must still import. Today's reconcile keeps such a goal and reports it (the audit's `orphan-goal` finding, R-IO-6), unchanged. The foreign keys that remain point from one Veritas-only table to another, such as an inbox proposal's per-change rows to their proposal (D87). Each new native table states which of the two kinds each of its references is. A document holds one budget, so nothing points at a budget.
- **References inside the round-tripping tables carry none either.** Actual enforces none, and real files Actual opens fine hold dangling ones: orphan notes (docs/oracle.md, the `all-features` fixture), orphaned payees (docs/actual-format.md §4.1, step 8), and transfer links left by a force-closed account. Those columns (`transactions.acct`, `category`, payee, `transferred_id`, `parent_id`, `payees.transfer_acct`, note ids, mapping targets and the like) keep the id exactly as Actual stored it. The invariant audit reports each dangling one as a finding, as it does today (R-REL-2), and the reports already label them (CLS-1, `(deleted)`). Nothing is dropped, so export writes them back unchanged (R-IO-5).
- **Import refuses only on damage SQLite itself finds** (`integrity_check`, D51). Every other audit finding is reported and the budget is imported, as Actual would open it.
- The audit keeps the rules a foreign key can't express: transfer pairs, split sums, mapping cycles, and every reference into a round-tripping table.
- Encodings stay as the domain already has them: money is `i64` cents at 2 implied decimals (D83), dates `YYYYMMDD` integers, months `YYYYMM` integers. Ids stay UUIDv4 text, and an imported row keeps its Actual id, so the adapter needs no id map.
- Veritas versions its schema in its own `schema_migrations` table with forward-only migrations compiled into the binary. Actual's `__migrations__` never appears in the native file. A document from a newer Veritas opens read-only with an explanation.
- **Phase B mirrors `BudgetData` one table per map**, so the store is a serialization of the model the engine already trusts. Veritas-shaped entities (first-class goals, account treatments, tag colors, valuations, bills) arrive in Phase C, one migration and one adapter mapping at a time.

### 3. Actual becomes an adapter

A new crate, `veritas-actual`, takes everything that knows Actual's physical names: today's `veritas-store` reader, writer, audit, template and starter rows, plus `veritas-interop`'s manifest, zip handling and canonical dump. The rule "only one crate knows Actual column names" (PLAN Appendix C) moves to it unchanged. `veritas-store` becomes the native store.

- **Import.** Unzip with today's safety rules (R-IO-1), store the db bytes in the document's origin table by SHA-256, read them with today's reader into `BudgetData`, write that through the native store. Veritas-only data in the file's `veritas_*` tables is read as today, so a Veritas export re-imports with goals, kinds and the rest intact.
- **Export.** Write the origin, or the pinned template for a budget born in Veritas, to a temp file. Read it back into `BudgetData` with the same reader. Take the native `BudgetData` with every derived row materialized as the transaction it exports to, with its exported id (D88's valuation adjustments are the first such rows). Diff the two into `Change` deltas and apply them with today's Actual writer: partial updates, tombstones, Actual's insert defaults. Write the Veritas-only data into `veritas_*` tables in that file, as today (D4). Then empty `kvcache`, set `journal_mode=DELETE`, zip, rename (PLAN §6.2's last steps, unchanged).
- **Export self-check.** Before the rename, read the produced file back with the Actual reader and compare its `BudgetData` with the native one, derived rows materialized with their exported ids as above, on every modeled entity. Any difference refuses the export and names the entity.
- **Origins and Actual versions.** An origin keeps the migration set it was imported with. The writer writes only columns present in the target file (`PRAGMA table_info`), and Actual applies its own missing post-cutoff migrations on load (docs/actual-format.md §3.7). A budget born in Veritas exports onto the current template, so it always targets the current pin.
- **Files from a newer Actual** import read-write when every unknown migration is after Actual's additive-only cutoff, as Actual's own validity rule allows. Their origin keeps the newer migrations, and the writer leaves the columns it doesn't know alone. A file Actual itself would refuse is still refused. This replaces R-IO-7's read-only rule for imports.
- **Files from an older Actual** are refused with `UpgradeInActualFirst`, the same rule as D82: opening the file in Actual once adds the migrations the reader at the current pin needs. A file whose migration history is out of sync is refused as not an Actual budget, because Actual itself would refuse to open it.

### 4. Sync folders and other devices

| Risk | What Veritas does |
|---|---|
| Seeing the folder | The lease and the conflicted-copy scan need the document's folder, and a picked file grants only itself. The first time a document is opened or saved in a folder Veritas has no grant for, it asks once: "Let Veritas watch this folder for copies made on your other Macs?" Allow opens an `NSOpenPanel` already on that folder. Veritas checks the chosen folder is the one that holds the document; if not, it says "That folder doesn't contain {name}." and asks again. The grant is kept as a security-scoped bookmark per folder (Settings › Storage lists them). Without the grant there is no lease and no scan, and the every-save generation check (section 1) plus iCloud's own conflict versions are the guard. The related-item route (`NSIsRelatedItemType`, a sidecar with the same base name and another extension) was rejected: Apple's DTS advises against relying on it, and it can't list other files anyway |
| The same budget open on two Macs, both saving | With the folder grant, while a document is open, Veritas writes a small lease file `.<name>.veritas.lease` next to it (device name, budget id, heartbeat every 60 seconds) and deletes it on close. A lease left by a crash goes stale after 10 minutes and is removed by the next open. Opening a document whose lease is from another device and less than 10 minutes old shows "Open on {device} since {time}" with Open read-only (default) or Open anyway. Sync delay makes the lease advisory, so the next row is the real guard |
| A sync client makes a conflicted copy ("Household (Ryan's MacBook's conflicted copy).veritas", iCloud's "Household 2.veritas") | Each save appends to the file's lineage (section 1). With the folder grant, on open and when an `NSFilePresenter` on the folder reports a new file, Veritas looks for other `.veritas` files with the same budget id. In iCloud Drive it also asks `NSFileVersion.unresolvedConflictVersionsOfItem(at:)`, which works without the folder grant if the spike below confirms it does without the iCloud entitlement. Two files where neither descends from the other are a conflict. Veritas shows both (device, save time, transaction counts), the user keeps one, and the other is moved aside, never deleted and never merged. The file moved aside gets a new budget id, so the same pair never comes back as a conflict; it opens later as a separate budget. Without the folder grant, the one not kept is saved through a save panel that starts in the document's folder |
| The open document is renamed by sync ("Household (Ryan's MacBook's conflicted copy).veritas") | The bookmark follows the rename, so Veritas shows "{old name} was renamed to {new name} by {sync service}, probably because of a conflict." in the window and runs the conflicted-copy scan if it has the folder grant. Editing continues on the renamed file until the user decides |
| The document changes on disk while open (sync brought in another device's save) | Veritas reloads only when the working copy has nothing unsaved and the new file descends from the generation the working copy last saw. Anything else is a conflict, handled as above. The working copy still holds this Mac's version, so both sides are on hand even when the folder grant was declined and the other side's file was renamed away |
| A placeholder or half-downloaded file (iCloud "Optimize Mac Storage", OneDrive Files On-Demand) | Ask for the download (`FileManager.startDownloadingUbiquitousItem(at:)` for iCloud) and read through `NSFileCoordinator`. Before adopting, check the SQLite header, `PRAGMA integrity_check` and the `document` row. Refuse a file that fails, with the reason |
| A sync client uploads mid-save | It can't: the document is replaced in one rename, so a client sees the old file or the new one |
| Moving to another Mac | Copy the file and open it. The working copy and snapshots on the old Mac stay there until that Mac deletes them (Settings › Storage lists them) |

Apple's documents leave three behaviours open, so a sandbox spike runs before Phase B's design is final: a signed, sandboxed build with only `files.user-selected.read-write` and `files.bookmarks.app-scope` saves a document 1,000 times in Documents, iCloud Drive, a Dropbox folder, a OneDrive folder and an external volume, and checks that (1) every `replaceItemAt` lands and the bookmark still resolves afterwards, (2) `NSFileVersion` reports an iCloud conflict without the iCloud entitlement, (3) a coordinated read of an evicted file waits for the download on each provider, and `startDownloadingUbiquitousItem(at:)` works without the iCloud entitlement. A failure changes this section before code is written. Fallbacks: (1) NSDocument's `writeSafely(to:ofType:for:)` for saves; (2) the folder grant becomes the only conflict signal; (3) the header, `integrity_check` and `document` row check already refuses a file that isn't fully there, so Veritas shows "{name} hasn't finished downloading." and retries when the file presenter reports a change. Sources: Apple's "Accessing files from the macOS App Sandbox" (folder grants, related items), the `FileManager.url(for:in:appropriateFor:create:)`, `replaceItemAt` and `NSFileVersion` references, and developer forum threads 817068 (error 513), 813856 and 780237 (related items).

**Spike results (2026-12-13).** Source in `tools/storage-spike`, raw log in `tools/storage-spike/results-2026-12-13.txt`. The app was ad-hoc signed and sandboxed with only the two entitlements above. Targets on Ryan's Mac: OneDrive with a file grant and a folder grant, iCloud Drive with a file grant and a folder grant (the folder granted was the iCloud Drive root), and the local disk with a file grant. Dropbox and an external volume were not available and are untested.

1. **Saves land and the bookmark survives the swap.** Each save builds the file in `itemReplacementDirectory` and swaps it in with `replaceItemAt` inside an `NSFileCoordinator` write with `.forReplacing`.
   - **Saves:** 1,000 of 1,000 landed in every target, and the new generation read back with `mode=ro&immutable=1` every time.
   - **Bookmarks:** the bookmark made before each swap resolved to the replaced file and read the new generation 1,000 of 1,000 times in every target. For the three file grants it came back `stale` after every swap, so Veritas re-creates the bookmark after every save and whenever one resolves stale. After relaunch every bookmark resolved, and the OneDrive file's came back `stale`.
   - **Side files:** with a folder grant, a listing of the folder after every save never showed a file named `<document>-*` (no `-wal`, `-shm` or `-journal`), and a lease file next to the document wrote and deleted 10 of 10 times. With a file grant the sandbox may refuse to list the folder, so those listings prove nothing.
   - **No writing in place:** with a file grant, opening SQLite read-write at the destination and writing failed in all three file targets ("unable to open database file", code 14). So the first save of a new document also goes through the temp directory and a move, which the spike did successfully in each target.
   - **Trash:** a bookmark follows its file into the Trash (the first run's log, `results-2026-12-13-first-run.txt`, shows a moved test file resolving into the Trash), so Veritas checks whether a resolved document is in the Trash and says so instead of saving there.
   - **Timings:** these runs also resolved and refreshed a bookmark and listed the folder after every save, so they measure more than the save. 1,000 rounds of a 77 KB file took 29 to 39 seconds, except the OneDrive file grant at 478 seconds. Which step is slow on the OneDrive file grant (the swap or the bookmark refresh) was not measured, so the 100k save benchmark times the swap and the bookmark refresh separately, on a OneDrive file grant among others.
2. **`NSFileVersion` without the iCloud entitlement.** `unresolvedConflictVersionsOfItem(at:)` returned an empty array (not `nil`) in every target. No real iCloud conflict was produced (no second device), so whether it reports one is unconfirmed. As the fallback says, the folder grant's conflicted-copy scan and the every-save generation check are the conflict signals, and `NSFileVersion` is an extra check only.
3. **Evicted files.** iCloud Drive files were evicted with `brctl evict`. Then, without the iCloud entitlement, `startDownloadingUbiquitousItem(at:)` succeeded, and a coordinated read waited 0.4 seconds and read the right generation, for both the file grant and the folder grant. The call fails with `NSCocoaErrorDomain` 512 on a file outside a sync provider, so Veritas calls it only when `isUbiquitousItem` is true. OneDrive eviction could not be produced (Free Up Space left the file downloaded), and Dropbox was not available. For those, fallback (3) stands: the header, `integrity_check` and `document` row check refuses a file that isn't fully there.

### 5. What happens to the reliability guarantees

| Guarantee (PLAN §6.2, §6.6) | After D85 |
|---|---|
| One action = one SQLite transaction (R-REL-1) | Unchanged, on the working copy |
| WAL, `synchronous=FULL`, busy timeout, bundled SQLite | Unchanged for the working copy. `foreign_keys` goes from OFF to ON, enforced only between Veritas-only tables (section 2). The document itself is rollback-journal mode and only ever replaced whole |
| Audit on open and before export (R-REL-2) | Two audits: the native one on open, and today's Actual audit on the produced export file before rename |
| Snapshots via `VACUUM INTO`, retention tiers (R-REL-3) | Unchanged, kept per working-copy binding on this Mac |
| Scheduled Actual zip (R-REL-4) | **On by default, daily.** Onboarding asks for the backup folder. Each run writes the Actual zip and a copy of the `.veritas` file, both atomically |
| Create in a temp folder, rename into place | Becomes: build the document in the replacement directory for its destination's volume, then move it to the URL the save panel returned |
| Crash harness (SIGKILL during edits) | Extended to saves, imports and exports |
| Single-writer lock (R-REL-6) | Per working-copy binding (budget id plus file) on this Mac, so a Finder copy of an open budget is not locked out and can't take the original's lock. Across Macs, the lease and conflict detection in section 4 |
| Undo (R-REL-5), no panics across FFI (R-REL-7) | Unchanged |
| "Export is trivial and safe" | **No longer true.** Export is replay plus self-check, proven by the tests below |
| "If Veritas dies, Actual opens the data" | **Holds through the daily Actual zip, not the working file.** The native schema is documented in `docs/native-format.md` and stays plain SQLite. The JSON export (D86) is a second way out |

### 6. Proving the round trip

The canonical dump and the oracle stay the referee. Test families, extending PLAN §6.4:

1. **Round trip (R-IO-3).** `dump(export(import(zip))) == dump(zip)` for every fixture, now through the native store. With no edits the diff is empty, so the export is the origin plus `veritas_*` tables, which the comparison already ignores. "No edits" is judged after materializing derived rows with their exported ids: a Veritas export that carries D88 value-update rows re-imports them as valuations and writes the same rows, with the same ids, again (VAL-11.7).
2. **Edit round trip (R-IO-4), new.** A proptest op sequence runs through Veritas (import, native edits, export) and through the oracle's `apply` on the original zip. Raw dumps of both must match on Actual's tables, modulo ids Veritas generates (matched by a recorded id map).
3. **Replay equals today (Phase A only).** For every fixture and op sequence, export by replay must equal today's `VACUUM INTO` export in dump.
4. **Differential math (R-BUD-1, R-RULE-1).** Unchanged: the engine still reads `BudgetData`.
5. **Actual acceptance.** Unchanged, plus one case: an origin imported at pin N-1 exports into a file that Actual at pin N opens cleanly.
6. **Document saves, new.** Kill the process during a save and check the document is the old or the new generation, never a mix. Duplicate a document, edit the copy, then open the original: the original opens at its own generation and the copy's edits never reach it. Import the same zip twice: two budget ids. Copy the document at random moments during an editing session and check every copy opens, passes the audit and equals some saved generation. Two copies edited apart are detected as a conflict. Two Macs that save from the same generation, with one file renamed to a conflicted copy: the next save on either Mac stops for the conflict flow, and opening the renamed copy runs the conflict flow, not the copy prompt. A 513-style failure injected after the swap is reported as landed exactly when the on-disk id is the new one. Kill the process between the swap and the binding update, relaunch: no conflict is reported and the next save goes through. Export a budget with a goal, delete the goal's category in Actual, run Reset sync, re-import: the import succeeds and the audit reports `orphan-goal`.
7. **Shadow run.** `cargo xtask shadow` gains the native hop and still prints counts only (counts-only rule for `fixtures/private/`).

### 7. Keeping Actual parity cheap

- `docs/actual-bump.md` keeps its shape. Step 3 touches `veritas-actual` only. The native schema and every crate above it don't change on a bump.
- A bump no longer blocks users. Documents are unaffected, and an export from a newer Actual imports under section 3's rule.
- Fixtures, the template and the manifest regenerate as today.

## Consequences

- **Gains.** No budget is stranded by an Actual release. A budget is one file you can copy, back up and move. Veritas concepts get real tables, with foreign keys wherever both sides are Veritas-only. Actual's quirks stop leaking into new features.
- **Costs.** Two schemas to know. Export becomes code with failure modes. The document carries the origin, so an imported budget is roughly twice the size of its Actual db. Each save rewrites the whole file (tens of MB for the 100k-transaction fixture), off the main thread. Actual can't open the working file.
- **Unchanged.** Budget math parity, rule parity, undo, snapshots, the offline rule, `messages_crdt` and `messages_clock` never touched (D5).

## Migration plan

Every phase leaves Ryan's daily budget working. No phase changes his data in place.

| Phase | Ships | Daily-drivable because |
|---|---|---|
| A. Seam | Split `veritas-actual` out of `veritas-store` and `veritas-interop`. Add export-by-replay behind a test-only path, and family 3 proves it equals today's export | Nothing user-visible changes |
| B. Native document | The sandbox spike (section 4) first. Then `.veritas` documents mirroring `BudgetData`, with the working copy, atomic saves, folder grants, leases and conflict detection. New budgets and imports produce documents. Export by replay with the self-check. Daily Actual zip on by default. Budgets in the old layout are not listed (Ryan, 2026-12-13): Ryan exports from the old build and imports, as decision 5 says. The old folder is never modified or deleted by the app. **Part 1 (core) landed:** the native schema, working copy and document primitives in `veritas-store`, import into and export by replay from documents in `veritas-actual`, families 1, 2 and 6's core cases, the shadow run's native hop and the save benchmark ([docs/native-format.md](../native-format.md)). Part 2 is the shell. **Part 2a landed:** the document flow (save panel first, the recent-files sheet with Open Other…, Finder and Dock opens, Delete… to the Trash), the working-copy binding, coordinated atomic saves with the every-save check, pending-id recovery and the 513 rule, the debounce, the save-first after a crash, the stop-and-notice on a changed file, the copy prompt, and the open checks (Trash, download, header, integrity, newer Veritas). Part 2b is folder grants, leases, the conflict flow, the conflicted-copy scan, the rename notice and reload on external change; part 2c is the daily backup, onboarding's backup step and Settings › Storage | Ryan exports from the current build first, then imports. The shadow run on that export must print `all checks pass` before he switches |
| C. Veritas-shaped model | One PR per concept: goals as their own table, account treatment and type, tag colors and hidden, bills, asset valuations (D88). Each lands with its adapter mapping and family 1 and 2 tests | Each concept is a native migration Veritas runs itself, with a snapshot first |
| D. Providers and AI | D86 and D87 build on the native store | Additive |
| E. Cleanup | Nothing left to remove from the shell: there is no old-layout listing (Ryan, 2026-12-13). The old container folder stays until Ryan deletes it himself | Ryan decides when |

Money-safety rules for the move: an Actual zip backup is written before the first import in a new build; the old budget folder is left alone; import refuses on damage SQLite finds (D51, PLAN §6.6) and on any round-trip mismatch the shadow run finds.

## Risks, most serious first

1. **Replay drops or garbles an edit at export.** Mitigations: family 2 on every PR that touches the adapter, the export self-check, and the daily backup being an Actual zip that has passed that check.
2. **Two Macs editing one file through a sync folder.** The lease is advisory because sync is slow, so conflict detection by generation lineage is what keeps both versions. Veritas never merges; the user picks. A user who declines the folder grant loses the lease and the conflicted-copy scan; the every-save check and the lineage test on reload still keep both versions, but a conflicted copy with a new name isn't announced until it is opened, when the lineage test sends it to the conflict flow.
3. **The sandbox behaves differently from Apple's documents.** Three behaviours in section 4 aren't documented. The spike runs before Phase B and has a named fallback for each.
4. **Origins at older pins.** Writing into an origin whose schema is older than the pin depends on Actual's post-cutoff migrations staying additive. Family 5 tests it on every bump. A destructive Actual migration stops the bump for a ruling, as `docs/actual-bump.md` already says.
5. **Save cost on large budgets.** A whole-file rewrite every few seconds while editing. It runs off the main thread and is debounced; the 100k fixture gets a benchmark with a budget in `docs/acceptance.md` before Phase B ships.
6. **Mirror first, redesign later, means two migrations of the same data.** Accepted on purpose: a regression then points at either the storage swap or a model change, not both.

## Decisions (Ryan, 2026-12-05)

1. **Where budgets live:** whatever is easiest to back up and move between devices. Decided above: a single `.veritas` document file, saved atomically, with the Actual origin inside it.
2. **Backups:** a daily Actual-format zip, on by default and set during onboarding, with a copy of the `.veritas` file beside it.
3. **Imports from a newer Actual:** read-write when every unknown migration is post-cutoff (section 3).
4. **Mirror first:** Phase B mirrors `BudgetData` before any model redesign.
5. **Ryan's current budgets:** export from today's build and import into the new one. No automatic conversion.

## Decisions (Ryan, 2026-12-13)

1. **Open Budget:** keep the in-app sheet, listing recent `.veritas` files from their bookmarks, with missing ones shown as missing or dropped, plus an Open Other… button. File › Open Recent works too. The `.veritas` type is registered, so Finder and the Dock open budgets.
2. **New budgets and imports:** ask where to save at once, with a save panel defaulting to Documents and named after the budget.
3. **Delete…:** moves the file to the Trash and removes this Mac's working copy, binding, lock and snapshots. The confirmation says the file goes to the Trash.
4. **The old layout:** no "Made by an earlier Veritas" listing. Veritas stops listing or creating budgets in the old container budgets folder and never modifies or deletes anything in it.

## Part 2a stand-ins

Part 2a ships these in place of behaviour part 2b or 2c settles. Each is replaced by the part named.

1. **A conflict at save** (replaced by 2b's conflict flow): saving stops, the window says "{name}.veritas changed on disk, so Veritas stopped saving to it.", and nothing is written to the file again. The stop is kept in the binding, so a relaunch says it again. 2a offers no way out of it.
2. **Opening a file of a known budget at another path that holds saves this Mac never saw** (replaced by 2b's conflict flow against the bookmarked file): Veritas opens this Mac's working copy of the bookmarked file, with saving to it stopped, and says "{copy}.veritas has changes saved on another Mac, so Veritas stopped saving to {name}.veritas." No second binding is made. The stop is kept in the binding, and a stop kept there wins over every window's save, including one that already had the budget open.
3. **Commits the document lacks** (replaced by 2b's leases): the binding's `closedCleanly` flag. It is false from the moment a window opens the working copy for writing until it closes with every commit in the file, including when saving stopped. A binding left unclean is saved first on the next open when saving can resume, and is never reloaded over.
4. **Opening a file from Finder or the Dock while a budget is open** (a UX choice, not in the ADR before 2a): the front window closes its budget, saving it first, and opens the file.
5. **Recent files:** kept under a new key, so recents from before 2a are dropped (pre-alpha, no upgrade path).
6. **A read-only import** (a tracking budget): the file is written once to the place chosen, then opened read-only like any other file. An import whose working copy fails its integrity check is refused with that reason and saves nothing: the document would carry the damage, and opening it would refuse it.
7. **Delete… on a file that can't be found** (orphan cleanup is 2c's Settings › Storage): nothing is removed, and Veritas says "{name}.veritas can't be found, so it wasn't moved to the Trash."
