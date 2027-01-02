# The Veritas native format

A Veritas budget is one file, `<name>.veritas` (D85). It is a plain SQLite 3 database: any SQLite tool opens it read-only, and nothing in it needs Veritas to read. This page documents schema version 10: `crates/veritas-store/src/schema/v1.sql` creates a file and the later `v*.sql` files bring it up to date.

Open it without changing it:

```sh
sqlite3 'file:Household.veritas?mode=ro&immutable=1'
```

## The file

- `PRAGMA application_id` is `0x56455249` ("VERI"). A SQLite file without it isn't a Veritas document.
- The document is always in rollback-journal mode (`journal_mode=DELETE`), complete and checkpointed. No `-wal`, `-shm` or `-journal` file sits next to it, because Veritas never opens it for writing: it edits a working copy and writes a whole new file for each save, which the app swaps into place.
- Every table is `STRICT`. Foreign keys exist only between tables that Veritas alone writes (section 2 of D85). In version 1 that is one: `scenario_events.scenario_id` → `scenarios.id`.
- Booleans are `INTEGER` 0 or 1. Money is `INTEGER` minor units at 2 implied decimals in every currency (D83). Dates are `INTEGER` `YYYYMMDD` and months `INTEGER` `YYYYMM`; a year before 1 or after 9999 is stored as `year * 10000 + month * 100 + day`, read back with floor division. Ids are `TEXT`, kept exactly as Actual stored them for imported rows, usually lowercase UUIDv4.
- References into tables that round-trip through Actual (accounts, categories, payees, transactions, schedules, rules and the rest) carry no foreign key, even from a Veritas-only table. Actual can hard-delete those rows (Reset sync), and real files hold dangling references that Actual opens fine. Veritas keeps the id as stored and its audit reports the dangling ones.

## Versioning

### `schema_migrations`

| Column | Type | Meaning |
|---|---|---|
| `version` | INTEGER, key | A migration the file has, from 1 |
| `applied_at` | INTEGER | Unix milliseconds |

Migrations are forward-only and compiled into Veritas. Opening an older document for editing first takes a snapshot of it (reason `version_change`), then migrates it. Opening one read-only migrates only the private working copy it is loaded into, takes no snapshot, and writes nothing to the document. A working copy from an earlier Veritas is refused read-only until it has been opened for editing once. A document whose highest version is newer than the running Veritas knows opens read-only, and is never written. A document that has SQLite triggers or views is refused, because Veritas writes neither, and every connection has triggers switched off.

| Version | What it does |
|---|---|
| 1 | Creates the file |
| 2 | Adds `ai_proposals` and `ai_proposal_decisions` (D87) |
| 3 | Splits `account_meta` into `account_treatment` and `loan_terms` (its `loan_rate_bps`, `loan_payment`, `loan_payment_day` and `lender` become `rate_bps`, `payment`, `payment_day` and `lender`), adds the value cadence, and renames `account_types` to `actual_account_types` |
| 4 | One goal per category, and a target above zero |
| 5 | No two tags share a name, as in Actual |
| 6 | Renames `schedule_meta` to `bills` |
| 7 | Adds `asset_valuations` |
| 8 | Adds `image` and `filed_as` to `bills` (D93) |
| 9 | Adds `report_cards` (D93) |
| 10 | Adds the Wallet: `cards`, `card_moves`, `card_secrets` and `card_vault` (D94) |
| 11 | Adds `statement_packets` and `budget_pins`, which each Mac used to keep for itself |
| 12 | Adds `bill_occurrences` and `bill_payments`, `loan_id` and `computed` to `loan_payment_parts`, and `account_interest`, `account_rates`, `interest_spans`, `interest_periods` and `account_unpaid_figures`. A loan's `rate_bps` moves from `loan_terms` to its first `account_rates` row (D95) |

## The document record

### `document`

Exactly one row.

| Column | Type | Meaning |
|---|---|---|
| `id` | INTEGER, key | Always 1 |
| `budget_id` | TEXT | A UUIDv4, new for every new budget, import, Save As, Duplicate and version set aside from a conflict. A copy made outside Veritas keeps it. |
| `generation` | TEXT | A UUIDv4 minted by every save. Generations are random, never counted. |
| `lineage` | TEXT | A JSON array of the last 1,024 generations this file carried, newest first, `generation` first. A longer one still reads |
| `saved_by` | TEXT | The name of the device that last saved it, or NULL before the first save |
| `saved_at` | INTEGER | When, in Unix milliseconds, or NULL |

A file *descends from* generation `g` when `g` is in its `lineage`. Two files of one budget where neither descends from the other are a conflict. A lineage that doesn't reach back far enough to decide counts as diverged.

### `origin`

The Actual export the budget was imported from, kept read-only so that export can replay native edits onto it and every column, table and rule action Veritas doesn't model survives (D85 section 3).

| Column | Type | Meaning |
|---|---|---|
| `sha256` | TEXT, key | Lowercase hex SHA-256 of `bytes` |
| `file` | TEXT, unique | `db.sqlite` or `metadata.json` |
| `bytes` | BLOB | The file as it was in the zip |

A budget made in Veritas has only `metadata.json`, and exports onto the Actual template Veritas pins.

### `schedule_date_writes`

Actual stores a schedule's next date as two writes, a local date and, for a reset, a base date. The budget model holds one date, so state alone can't say which write happened. Export replays these in order.

| Column | Type | Meaning |
|---|---|---|
| `seq` | INTEGER, key | Order of the writes |
| `schedule_id` | TEXT | The schedule |
| `kind` | TEXT | `local` or `reset` |
| `next_date` | INTEGER | The date written, or NULL |

## The budget

Version 1 mirrors the budget model Veritas's engine reads (`BudgetData` in `crates/veritas-domain/src/model.rs`), one table per collection. Tombstoned rows are kept, as Actual keeps them.

### `budget`

One row: the budget type and Actual's synced number-format preferences.

| Column | Type | Meaning |
|---|---|---|
| `id` | INTEGER, key | Always 1 |
| `budget_type` | TEXT | `envelope` or `tracking` |
| `number_format` | TEXT | Actual's `numberFormat`, such as `comma-dot` |
| `hide_fraction` | INTEGER | Whether amounts hide their fraction, as Actual reads `hide_fraction_pref` |
| `hide_fraction_pref` | TEXT | The stored `hideFraction` text, or NULL when unset |
| `currency_code` | TEXT | `defaultCurrencyCode` |
| `symbol_position` | TEXT | `before` or `after`, or another value a newer Actual writes |
| `symbol_space` | TEXT | `true` or `false` |

### `accounts`

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | |
| `name` | TEXT | |
| `off_budget` | INTEGER | |
| `closed` | INTEGER | |
| `group_id` | TEXT | An `account_groups` id, or NULL |
| `sort_order` | REAL | |
| `tombstone` | INTEGER | |
| `last_reconciled` | TEXT | Epoch milliseconds as text, as Actual stores it |

### `account_groups`

`id` (TEXT, key), `name` (TEXT), `sort_order` (REAL), `tombstone` (INTEGER).

### `category_groups`

`id` (TEXT, key), `name`, `is_income`, `hidden`, `sort_order` (REAL), `tombstone`.

### `categories`

`id` (TEXT, key), `name`, `group_id` (a `category_groups` id), `is_income`, `hidden`, `sort_order` (REAL), `tombstone`.

### `payees`

`id` (TEXT, key), `name`, `transfer_account_id` (the account this payee transfers to, or NULL), `favorite`, `learn_categories`, `tombstone`.

### `transactions`

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | |
| `account_id` | TEXT | |
| `date` | INTEGER | `YYYYMMDD` |
| `amount` | INTEGER | Minor units, negative for money out |
| `payee_id` | TEXT | |
| `imported_payee` | TEXT | The bank's payee text |
| `category_id` | TEXT | |
| `notes` | TEXT | |
| `cleared` | INTEGER | |
| `reconciled` | INTEGER | |
| `split` | TEXT | `none`, `parent` or `child` |
| `parent_id` | TEXT | Set exactly when `split` is `child` |
| `transfer_id` | TEXT | The other leg of a transfer |
| `schedule_id` | TEXT | |
| `starting_balance` | INTEGER | |
| `sort_order` | REAL | |
| `tombstone` | INTEGER | |
| `split_error` | TEXT | A split parent's stored error JSON |

### `budget_cells`

One envelope in one month. Key (`month`, `category_id`).

`month` (INTEGER `YYYYMM`), `category_id`, `budgeted` (INTEGER), `carryover`, `goal` (INTEGER or NULL), `long_goal`.

### `holds`

Actual's manual hold for next month. `month` (INTEGER, key), `amount` (INTEGER, or NULL for a row that ignores the automatic hold).

### `rules`

`id` (TEXT, key), `stage` (`pre`, `default` or `post`), `conditions_op` (`and` or `or`), `conditions` and `actions` (Actual's JSON text, byte for byte), `tombstone`.

### `schedules`

`id` (TEXT, key), `name`, `rule_id`, `posts_transaction`, `completed`, `next_date` (INTEGER or NULL), `tombstone`.

### `schedule_json_paths`

Where each schedule condition sits in its rule. `schedule_id` (TEXT, key), and the JSON paths `payee`, `account`, `amount`, `date`.

### `bills`

What Veritas alone knows about a schedule. `schedule_id` (TEXT, key), `paused`, `display_name`, `icon` (one of Veritas's own icon names, listed in `crates/veritas-domain/src/icons.rs`, or one emoji), `image` (BLOB: a PNG of at most 128 by 128 pixels and 128 KB, shown when there is no `icon`), `filed_as` (`bill`, `paycheck` or `scheduled`; NULL is the default filing, docs/finance/bills.md BL-7).

### `tags`

`id` (TEXT, key), `name` (unique, deleted tags included), `color`, `description`, `hidden`, `tombstone`.

### `notes`

`id` (TEXT, key: a category or account id, `account-<id>`, `budget-<month>`, …), `note` (TEXT, NULL for a cleared note).

### `category_mapping` and `payee_mapping`

What each id reads as, including self-mappings. `id` (TEXT, key), `target_id` (TEXT).

### `category_meta`

`category_id` (TEXT, key), `kind` (`income`, `expense`, `debt_principal`, `savings` or NULL), `tax_bucket` (TEXT), `archived_on` (INTEGER date).

### `account_treatment`

How Veritas treats an account. `account_id` (TEXT, key), `kind` (`asset`, `liability` or NULL), `label` (ST-11.10.1), `valuation_cadence` (`off`, `monthly`, `quarterly` or `yearly`; VAL-12.1).

### `loan_terms`

A loan's terms, one row per account that has any. `account_id` (TEXT, key), `payment` (INTEGER), `payment_day` (INTEGER 0 to 255), `lender`.

### `asset_valuations`

The values a person states for an asset (D88, `docs/finance/valuations.md`). The adjustment row each one implies is derived when the document opens and is stored in no table: `transactions` never holds it.

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | |
| `account_id` | TEXT | |
| `date` | INTEGER | The value holds at the end of this day. One per account and date |
| `value` | INTEGER | |
| `source` | TEXT | `manual`, `statement` or `import` |
| `note` | TEXT | |
| `needs_review` | INTEGER | An Actual import replaced the value (VAL-11.4) |
| `previous_value` | INTEGER | The value before that import |
| `release` | INTEGER | How many times its exported row id was released (VAL-11.5) |
| `created_at` | INTEGER | Unix milliseconds; the exported row's sort order |

### `cards`

One row per card in the Wallet (docs/finance/wallet.md WAL-5.1). A row whose account is off budget, deleted or missing is kept and not applied.

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | |
| `kind` | TEXT | `gift`, `transit`, `credit` or `debit` |
| `account_id` | TEXT | NULL only for a transit card counted when it's loaded |
| `name` | TEXT | Credit, debit and counted transit cards. A gift or tracked transit card goes by its account's name |
| `design` | TEXT | A design's id. One this version doesn't know is kept and drawn as `rosette` |
| `colorway` | INTEGER | The colorway's place in the design's list, from 0 |
| `picture` | BLOB | A JPEG that replaces the design, with its metadata taken out. A gift or transit card's is never exported (WAL-6.3a) |
| `expiry` | TEXT | `YYYY-MM` or `YYYY-MM-DD`, as printed on the card |
| `sort_order` | REAL | |
| `category_id` | TEXT | The card envelope, or a counted card's usual envelope |
| `follows_purchases` | INTEGER | Whether budget follows a purchase (GC-2.1) |
| `last_four` | TEXT | Credit and debit only: exactly four digits |
| `name_on_card` | TEXT | Credit and debit only |
| `put_away_on` | INTEGER | The day it was put away here |

### `card_moves`

The budget that moved with one card row, 0 included, so an edit can take back exactly that (GC-2.6).

| Column | Type | Meaning |
|---|---|---|
| `transaction_id` | TEXT, key | |
| `account_id` | TEXT | The card account the row is on |
| `other_account_id` | TEXT | The other card's account, for a transfer between two cards |
| `category_id` | TEXT | The card envelope used |
| `other_category_id` | TEXT | The other side, or NULL for To Budget |
| `month` | INTEGER | |
| `amount` | INTEGER | Into the card envelope when above 0, out of it when below |
| `owed` | INTEGER | The part of money arriving that only brought the card back up to 0, so it was never set aside (GC-2.4) |

### `card_secrets`

A gift or transit card's number and PIN, encrypted. This table and `card_vault` exist only in this file. No export, snapshot of the budget for an AI app, report or log is built from them.

| Column | Type | Meaning |
|---|---|---|
| `card_id` | TEXT, key | |
| `field` | TEXT, key | `number` or `pin` |
| `nonce` | BLOB | 24 bytes, new for every write |
| `ciphertext` | BLOB | XChaCha20-Poly1305 under the data key. The text is padded, so its length isn't shown. It opens only as this field of this card |

### `card_vault`

At most one row: how to check the budget's card password. The password itself is stored nowhere, and forgetting it loses the numbers and PINs and nothing else.

| Column | Type | Meaning |
|---|---|---|
| `id` | INTEGER, key | Always 1 |
| `version` | INTEGER | 1 |
| `salt` | BLOB | 16 random bytes |
| `memory_kib` | INTEGER | argon2id's memory |
| `passes` | INTEGER | argon2id's passes |
| `lanes` | INTEGER | argon2id's lanes |
| `nonce` | BLOB | 24 bytes |
| `wrapped_key` | BLOB | The random data key, encrypted with the key argon2id makes from the password. A changed password comes with a new data key |

### `transaction_meta`

`transaction_id` (TEXT, key), `adjustment`, `needs_actual` (why a row may need a look in Actual).

### `account_interest`

How an account's interest is worked out (docs/finance/interest.md INT-11), one row per account it was ever turned on for. `account_id` (TEXT, key), `active` (0 or 1), `posting` (`ask` or `auto`), `interest_day` (1 to 31, a short month uses its last day), `paid_every` (`monthly` or `quarterly`), `compounding` (`daily` or `when_paid` for savings, `simple` or `capitalizing` for a loan), `loan_method` (`monthly`, `daily_365` or `daily_36525`; NULL is a savings account), `category_id` (where on-budget interest is filed), `accrue_from`, `periods_from`, `unpaid_asked_on`, `rate_check_months` (1, 3, 6 or 12; NULL never asks), `rate_confirmed_on`, `remind_on`, `known_balance` with `known_balance_on`, `earlier_balance` with `earlier_balance_on`, `last_paid_on` (a loan's last payment before `accrue_from`; NULL for one never paid), `first_due_on` (the first due date a loan never paid was set up with, or the day it was lent; NULL when it was set up as not being paid), `interest_included_through` (the balance the loan was added with has its interest through this day; NULL when it doesn't) and `set_up_paid_on` (the last payment the loan was set up with, while a stretch has its start at an earlier one; otherwise NULL). Interest that has only built up is stored nowhere.

### `account_rates`

An account's rates by the day they start. `account_id` with `effective_from` is the key, and 0 is from the beginning. `rate_e8` (INTEGER: the yearly rate times 100,000,000, so 4.625% is 4625000), `basis` (`nominal` or `apy`), `waives_unpaid` (0 or 1: interest a payment doesn't cover is forgiven).

### `interest_spans`

The days a loan's interest is added to its balance, both ends included. `account_id` with `starts` is the key. `until` (NULL while it still goes), `capitalizes_on` (from then on the interest added before it is charged interest too), `reason` (`not_paying` or `whole_transfers`), `asked_paying` (0 or 1).

### `interest_periods`

What became of each period's interest. `account_id` with `period_end` is the key. `period_start`, `status` (`booked`, `rejected` or `held`), `transaction_id` (the row, only when booked), `computed` (INTEGER: Veritas's own figure, signed as the row is; NULL once the person entered or kept one), and `holds_from` and `holds_through` (the first and last day a loan's figure holds, both or neither; NULL for savings). A period with no row here is still due.

### `account_unpaid_figures`

All the interest a person says was unpaid on a loan just after a day (docs/finance/interest.md INT-11.1), one row per figure. `id` (TEXT, key), `account_id`, `never_paid` (0 or 1: the loan had no payment when it was typed), `day`, `figure` (INTEGER, 0 or above), `status` (`booked`, `rejected` or `held`), `computed` (INTEGER, 0 or below: Veritas's own amount for its entry; NULL once the person entered or kept one) and `transaction_id` (the entry; NULL while there is none). Two can be about one day.

### `bill_occurrences`

One date of a bill or paycheck with figures of its own (docs/finance/loans.md LN-5). A date with no row follows its bill.

| Column | Type | Meaning |
|---|---|---|
| `bill_id` | TEXT, key | |
| `date` | INTEGER, key | The date the bill is due |
| `amount` | INTEGER | Signed as the bill's amount is |
| `paid_from` | INTEGER | The least that pays the date in full, never past `amount` |

### `bill_payments`

Which date of which bill a transaction pays. How much it pays is the transaction's own amount.

| Column | Type | Meaning |
|---|---|---|
| `transaction_id` | TEXT, key | |
| `bill_id` | TEXT | |
| `date` | INTEGER | The date it pays first |
| `through` | INTEGER, null | For a payment of several dates, the last one it paid when it was made |
| `undivided` | INTEGER, 0 or 1 | 1 when it pays a loan and was left whole, though it may hold interest or escrow (docs/finance/loans.md LN-5.10) |

### `loan_payment_parts`

`id` (TEXT, key), `payment_id` (the split), `line_id` (its expense child), `part` (`interest`, `escrow` or `fees`), `tombstone`, and from schema 12 `loan_id` (the loan the part belongs to).

### `tax_tags`

`tag` (TEXT, key, without `#`), `bucket` (TEXT).

### `settings`

`key` (TEXT, key), `value` (TEXT). The keys Veritas sets: `entity_name`, `migration.offered`, `migration.dismissed`, `amount_scale`, `import.csv.mappings`. The schema still accepts `paycheck.typical_deposit`, retired in contract v70 (docs/finance/bills.md BL-5 rule 12), so an older file opens; reading skips it and nothing writes it.

### `goals`

One goal per category; the target is above zero.

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | |
| `category_id` | TEXT | |
| `target` | INTEGER | |
| `target_date` | INTEGER | |
| `icon` | TEXT | One of Veritas's own icon names or one emoji, as for a schedule |
| `color` | TEXT | |
| `status` | TEXT | `active`, `reached` or `closed` |
| `reached_month` | INTEGER | |
| `closed_month` | INTEGER | |
| `released_to_category_id` | TEXT | |
| `released` | INTEGER | |
| `activity_seen_through` | INTEGER | |
| `activity_seen_total` | INTEGER | |
| `close_month_dismissed_available` | INTEGER | |

### `custom_reports`

Actual's saved reports, column for column as Actual stores them: `id` (TEXT, key), `name`, `start_date`, `end_date`, `date_static`, `date_range`, `mode`, `group_by`, `balance_type`, `show_empty`, `show_offbudget`, `show_hidden`, `show_uncategorized`, `selected_categories`, `graph_type`, `conditions`, `conditions_op`, `metadata`, `interval`, `color_scheme`, `tombstone`, `include_current`, `sort_by`, `trim_intervals`, `show_trend_lines`.

### `dashboard_pages`

`id` (TEXT, key), `name`, `tombstone`, `sort_order` (REAL).

### `widgets`

`id` (TEXT, key), `kind` (Actual's widget type, kept as text), `width`, `height`, `x`, `y`, `meta` (JSON text), `page_id`, `tombstone`.

### `scenarios` and `scenario_events`

What-if scenarios. `scenarios`: `id` (TEXT, key), `name`, `sort_order` (REAL), `created_at` (Unix milliseconds).

`scenario_events`, key (`scenario_id`, `position`), in order:

| Column | Type | Meaning |
|---|---|---|
| `scenario_id` | TEXT | Foreign key to `scenarios`, deleted with it |
| `position` | INTEGER | Order within the scenario |
| `id` | TEXT | |
| `kind` | TEXT | `one_time`, `recurring`, `category_percent`, `income_change` or `goal_contribution` |
| `on_date` | INTEGER | A one-time event's date, a recurring event's start |
| `account_id` | TEXT | |
| `category_id` | TEXT | |
| `goal_id` | TEXT | |
| `amount` | INTEGER | |
| `percent_bp` | INTEGER | Basis points, for `category_percent` and a percentage `income_change` |
| `start_month` | INTEGER | |
| `end_month` | INTEGER | |
| `every_months` | INTEGER | A recurring event's cadence: exactly one of these two |
| `every_weeks` | INTEGER | |

### `widget_overrides`

`widget_id` (TEXT, key), `native_type`, `native_meta`, `fingerprint`.

### `statement_packets`

| Column | Type | What it holds |
|---|---|---|
| `year` | INTEGER, key | The statement year |
| `content` | TEXT | The packet's pages, notes and order, as JSON |

`content` is `{"pages": […], "notes": {…}}`. `crates/veritas-ffi/tests/fixtures/statement-packet.json` is a whole one.

- `pages` are in printing order. Each has an `id`, any text that no other page in the packet has, and a `content` whose `kind` is:
  - `preface`, with its Markdown `text`
  - `statement`, with a `statement`: `income-statement`, `owners-equity`, `balance-sheet` or `cash-flow`
  - `custom`, with a `title` and Markdown `text`
  - `dashboard-card`, with the `card`'s id and the `title` it had when it was added
  - `sankey`
- `notes` holds the Markdown under each statement, by the same four names.

A packet with anything else in it was written by a newer Veritas. It is reported as unread and never replaced or removed.

### `budget_pins`

| Column | Type | What it holds |
|---|---|---|
| `pin` | TEXT, key | `report:<report>`, `account:<id>` or `goal:<id>`. It stays when the thing it points at is deleted, in case that comes back |
| `position` | INTEGER | Its place in the sidebar's list, from 0 |

### `report_cards`

Veritas's own dashboard cards (docs/finance/report-cards.md). The first dashboard has all five until a row here moves, changes or removes one, so most budgets hold few rows or none. Actual's `dashboard` rows are in `widgets` and never hold one of these.

| Column | Type | Meaning |
|---|---|---|
| `id` | TEXT, key | `veritas-<kind>` for the five every budget has, a UUID for one the person added |
| `page_id` | TEXT | The dashboard page it is on |
| `kind` | TEXT | `money-went`, `net-profit`, `debt-paydown`, `bills` or `goals` |
| `x`, `y`, `width`, `height` | INTEGER | Its place on the 12-column grid it shares with `widgets`. `y` is below zero for a card above Actual's first row |
| `name` | TEXT | The person's name for it, or NULL |
| `period` | TEXT | `this-month`, `month:YYYY-MM`, `last-months:N`, `this-year` or `year:YYYY`. NULL is `this-month` |
| `removed` | INTEGER | 1 for a card the person removed |

### `migration_applied`

What each upgraded item's Revert restores. `item_key` (TEXT, key), `prior` (JSON text).

### `actual_account_types` and `category_templates`

Actual's own values, read on import and never changed: `actual_account_types` has `account_id` (TEXT, key) and `type`; `category_templates` has `category_id` (TEXT, key), `goal_def` and `template_settings`.

### `account_identities`

`account_id` (TEXT, key), `emoji`, `logo` (a bundled bank logo id), `image` (a PNG of at most 128 by 128 pixels).

### `category_emoji`

`category_id` (TEXT, key), `emoji` (NULL for a deliberate none).

### `import_sources`

Where each imported transaction came from. `transaction_id` (TEXT, key), `provider`, `account_id`, `external_id`, `fingerprint`, `batch_id`.

### `ai_proposals`

Added in version 2. The AI proposals in the inbox (D87), each kept exactly as received. `id` (TEXT, key), `source` (`paste`, `file` or `bridge`: how it arrived), `received_at` (INTEGER, Unix milliseconds), `text` (the proposal's JSON, at most 256 KiB). Removing a proposal removes its rows in `ai_proposal_decisions` in the same command.

### `ai_proposal_decisions`

Added in version 2. The person's decision on each change inside a proposal. `proposal_id` (TEXT, key), `change_id` (TEXT, key: the change's own id within the proposal), `decision` (`approved` or `rejected`). A change with no row here is pending.
