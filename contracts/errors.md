# Error taxonomy (contract v3, `CardDetailsError` v81)

Every failure is a typed error. The core never panics across the FFI (R-REL-7). `veritas_domain::CoreError` is the core's type. `veritas_ffi::FfiError` mirrors it one to one, and Swift receives it as a thrown `FfiError`. A panic caught at the boundary becomes `Internal`.

| CoreError / FfiError | When | What the app does |
|---|---|---|
| `NotFound { entity, id }` | A command names a row that doesn't exist or is tombstoned | Refreshes the screen. The row was likely changed elsewhere. |
| `Invalid(message)` | Input fails validation: a bad date, an amount out of range, an impossible schedule | Shows `message` inline next to the field. Messages are written for Ryan, not developers. |
| `ReadOnly(reason)` | A write to a budget opened read-only | Shows the banner for that reason: `NewerActualVersion` (R-IO-7), `TrackingBudget` (R-BUD-2), `OpenElsewhere` (R-REL-6), `AuditFailed` (R-REL-2) or `NewerVeritasSchema` (its `veritas_meta.schema_version` is newer than this build knows). |
| `UpgradeInActualFirst { required }` | Import of a file missing migration ids Veritas expects (R-IO-7) | Explains: "Open this budget in Actual {required} or newer, then export it again." |
| `AuditFailed { violations }` | The invariant audit found problems on open, import or export | Opens the audit report. Nothing is auto-fixed. |
| `NotAnActualBudget(message)` | A zip without `db.sqlite` and `metadata.json` laid out the way Actual's importer accepts (R-IO-1) | Explains what was found instead. |
| `Storage(message)` | SQLite failed; the command rolled back and memory was restored (R-REL-1) | "We couldn't save that change." Try Again is offered when the app can run the same change again; otherwise the alert only closes, and the form behind it keeps its own button. When a page's figures were being read instead, the page shows its error state with Try Again (`design/components.md`, Loading), and a part that fails on a page already showing raises "Part of this page didn't load", so the rest stays up. When the check that adds auto-posted transactions and interest can't run, on open or later, the alert says balances may be missing some of them and that we try again every few minutes, with no Try Again, because the next check is what tries again. It shows once: later checks that fail the same way stay quiet until one works or the budget is opened again, and a different problem alerts once of its own. While a conflict's version is being chosen it waits for the choice, and shows only if the same budget is still open and no later check worked. |
| `Io(message)` | A file or folder problem: disk full, permissions, a missing backup folder (R-REL-4) | Names the file or folder and why, in plain words (`veritas_domain::file_error`): never a temp file, a path or a system error number. Backup failures never block editing. |
| `Overflow` | Money arithmetic left the i64 range | "That amount is too large." |
| `Cancelled` | Long work was cancelled through its `CancelToken`: open, create, import or export when the user closed the sheet, or a report or forecast when they navigated away. A cancelled create, import or export leaves nothing behind, and a cancelled open closes the budget again | Nothing. |
| `Internal(message)` | A bug, including a caught panic | "We couldn't show these figures" when a read failed, "We couldn't make that change" when a change wasn't saved, and "We ran into a bug" when it isn't known. Opening, creating, importing and exporting use their own Storage titles and say what wasn't made. Offers to copy the details, points to Help › Report a Problem…, and says whether the last change was saved when that is known: a read never changes anything, and the core announces every commit before it answers, a panic included, so a command that failed with none announced changed nothing. |

## `CardDetailsError`

Thrown by the card password calls (contracts/ffi.md, Wallet). None carries a card's name, number or PIN.

| Case | When | What the app does |
|---|---|---|
| `Locked` | A number is needed and they are locked, or were locked while the password was checked | Asks for the password. |
| `NoPassword` | The budget has none yet | Asks for a new one. |
| `WrongPassword` | It doesn't open the numbers. An altered file can look the same | Says so beside the field, and offers to erase the numbers when it was forgotten. |
| `PasswordChanged` | It was set, changed or erased while this one was checked | Refreshes and asks again. |
| `NothingSaved` | That card has no number or PIN | Refreshes the card. |
| `Damaged` | One saved number or PIN was altered, or came from another card | Says it can't be read and offers to enter it again. |
| `PasswordDamaged` | What the password is checked against was altered, so no password can work | Says so and offers to erase the numbers and PINs (`eraseCardDetails`), the only way out. Asking for the password again can't help. |
| `PasswordTooShort { least }` | A new password under `least` characters, from `setCardPassword` and `changeCardPassword` only | Says so beside the field, with the number. |
| `EmptyPassword`, `TooLong` | The password to unlock with is empty, or a number or PIN is over 1,024 bytes | Says so beside the field. |
| `Unsupported` | A newer Veritas encrypted them | Asks for an update. |
| `System` | No free memory or random numbers | Offers Try Again. |
| `Budget(error)` | Anything an `FfiError` covers | As that error's row says. |

## Rules

- New variants need a `contract` PR that updates both enums, the `From` mapping in `veritas-ffi`, and this table.
- Messages never contain amounts, payee names or notes from the budget. Errors can end up in logs.
