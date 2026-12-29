# veritas.export/1

The file File › Export › JSON… writes. It holds everything Veritas models about one budget. The importer below reads it back and its tests hold the round trip, but the app has no way to open one yet, and the export says so before it's saved. The machine-readable form is [`export-1.schema.json`](export-1.schema.json) (JSON Schema, draft 2020-12). `crates/veritas-providers/tests/schema.rs` checks every fixture's export against it.

Decision record: [D86](../adr/D86-import-export-providers.md).

## Envelope

```json
{
  "schema": "veritas.export/1",
  "budget": { "budget_type": "envelope", "accounts": [], "…": [] },
  "actual_origin": null
}
```

| Key | Type | Meaning |
| --- | --- | --- |
| `schema` | `"veritas.export/1"` | Name and major version. |
| `budget` | object | The budget. Every key listed under Tables is present, even when its list is empty. |
| `actual_origin` | base64 string or `null` | The Actual budget it came from, as a zip of the `db.sqlite` and `metadata.json` that arrived, so a later Actual export can keep what Veritas doesn't model. `null` for a budget made in Veritas, or when the export left it out. |

The file is UTF-8, pretty-printed, with keys in alphabetical order. Two exports of the same budget are byte for byte equal.

## Value formats

| Kind | Format | Example |
| --- | --- | --- |
| Amount | Decimal string with two places and an optional leading `-`. Never a JSON number. Every currency has two places, so in a yen budget stored `-150000` is `"-1500.00"`. The budget's currency is `budget.format.currency_code`. | `"-12.34"` |
| Id | String. Veritas writes UUIDs. Budgets that came from Actual can carry other text. | `"2cf26d00-3bc3-4cd9-a05c-5d9552dd0e63"` |
| Date | `YYYY-MM-DD` | `"2026-05-04"` |
| Month | `YYYY-MM` | `"2026-05"` |
| `sort_order` | JSON number. Actual orders rows by a floating point key, and the file keeps it exactly. | `1794225600001.0` |
| Bytes | Standard base64 with padding. | `"QUJD"` |
| Other text | UTF-8 string. Rule conditions, rule actions, widget meta and similar are JSON kept as text, exactly as Actual stores it. | |

A column that can be empty is `null` when empty. A key is never left out.

## Tables

Each is a list of rows under `budget`. A deleted row keeps `tombstone: true` so a later Actual export deletes it there too.

| Key | Row |
| --- | --- |
| `accounts`, `account_groups` | Accounts and the groups they sit in. |
| `category_groups`, `categories` | Category groups and categories. |
| `payees` | Payees. `transfer_account` marks the payee Actual keeps for transfers into an account. |
| `transactions` | Transactions. `split` is `{ "role": "none" \| "parent" \| "child", "parent": id or null }`. `transfer` is the other leg's id. |
| `budget_cells` | One envelope in one month. |
| `holds`, `notes`, `settings`, `tax_tags`, `account_types` | Key and value pairs. |
| `category_mapping`, `payee_mapping` | `{ "from", "to" }` pairs left by merges. |
| `rules`, `schedules`, `schedule_json_paths`, `schedule_meta` | Rules, schedules and what Veritas adds to them: a name, an icon or image (base64 PNG), and where the person filed it. |
| `tags` | Tags. |
| `bill_occurrences`, `bill_payments` | The dates of bills with an amount of their own, and which date each payment pays. Amounts are signed as the bill's is. Both are optional on import, where a missing list is none. |
| `account_interest` | How an account's interest is worked out. A loan's row has `loan_method` and `added`. A savings row has `posting`, `paid_every`, `compounding` and `category` instead. Optional on import. |
| `account_rates` | An account's yearly rates, each from the day it starts. `from` is `null` for the first one. `rate_e8` is the rate times 100,000,000, so 4.625% is `4625000`. Optional on import. |
| `interest_spans`, `interest_periods` | The days a loan's interest is added to its balance, and what became of each period: `booked` with its transaction, `rejected`, or `held` until the person decides. `computed` is Veritas's own figure and `null` once the person entered one. `holds_from` and `holds_through` are the first and last day a loan's figure holds, both or neither. `took_unpaid` is how much of the unpaid interest the person typed went into it, and `null` when none did. Optional on import. |
| `account_unpaid_figures` | All the interest the person says was unpaid on a loan just after `day`, one row per figure. `computed` is Veritas's own amount for its entry, 0 or below, and `null` once the person entered one. `transaction` is the entry, and `null` when there is none. Optional on import. |
| `category_meta`, `account_meta`, `transaction_meta`, `loan_payment_parts`, `category_templates` | Veritas's own classification of rows Actual already has. |
| `format` | Number format preferences. An object, not a list. `hide_fraction` is the text of the `hideFraction` preference row, or `null` when there is no row, so a stored `"false"` stays a row. The fraction is hidden only for `"true"`. |
| `goals`, `scenarios`, `custom_reports`, `dashboard_pages`, `widgets`, `widget_overrides`, `report_cards`, `migration_applied` | Goals, forecast scenarios, reports and dashboards. `report_cards` holds Veritas's own cards once someone moves, changes or removes one; a file without the list has none. |
| `statement_packets`, `pins` | The statement packet laid out for each statement year, as the text the app wrote, and what's pinned to the sidebar with its place in the order. Optional on import, where a missing list is none. |
| `account_identities`, `category_emoji` | The emoji, bank logo or image (base64 PNG) an account shows, and a category's emoji. |
| `asset_valuations` | The values stated for an asset (D88): account, date, value, `source` (`manual`, `statement` or `import`), note, `needs_review`, `previous_value`, `release` and `created_at`. Optional on import, where a missing list is none. The adjustment rows these imply are derived, so `transactions` never holds them. `account_meta` rows carry `valuation_cadence` (`off`, `monthly`, `quarterly` or `yearly`), optional on import, where a missing one is `off`. A file from before rates had history carries `loan_rate_bps` there, in hundredths of a percent, and it is read as the loan's first rate. |
| `ai_proposals`, `ai_decisions` | Suggestions from an AI app: `source` (`paste`, `file` or `bridge`), `received_at` in Unix milliseconds and `text`, the proposal exactly as it arrived; and the person's decision on each change, `{ "key": { "proposal", "change" }, "decision": "approved" \| "rejected" }`. A change with no decision is pending. Optional on import, where a missing list is none. |
| `cards`, `card_moves` | The Wallet's cards and the budget that moved with each card row. A gift or transit card's number, PIN and picture aren't in the file, so its `picture` is `null`. A credit or debit card's `picture` is a base64 JPEG. `owed` is the part of money put on a card that only brought it back up to 0 (GC-2.4), `last_four` four digits, `expiry` `YYYY-MM` or `YYYY-MM-DD`. Both are optional on import, where a missing list is none. |
| `import_sources` | Where each imported transaction came from: provider, account, the file's own id, the fingerprint, and the import batch. This is what keeps a second import of the same file from adding anything. |

### Settings

`settings` holds the Veritas settings a budget has set, as `{ "key", "value" }` pairs with the value as text. The known keys are `entity_name`, `migration.offered`, `migration.dismissed`, `amount_scale` and `import.csv.mappings`. The importer skips `paycheck.typical_deposit`, a key older exports carry that contract v70 retired (docs/finance/bills.md BL-5 rule 12), and refuses any other key it doesn't know.


## Reading it back

An import of this file replaces nothing on its own. It builds a new budget and the user decides what to do with it.

- A different `schema` name, or a version other than 1, is refused. The message names the version it found.
- A key the importer doesn't know is refused, at any depth. A file from a newer Veritas fails loudly instead of losing data quietly.
- A missing key, a wrong type, an amount that isn't a two-place decimal string, or two rows with the same id is refused, and the message names the path of the first one.
- Nothing in the file is run or fetched.

Exporting the imported budget again produces the same bytes, for a file Veritas wrote. A hand-edited file that writes `-0.00` or a leading zero (`007.00`) is read as the same value, but its re-export writes `0.00` and `7.00`, so it will not match byte for byte.

## What the file leaves out

| Left out | Why |
| --- | --- |
| Columns and tables only Actual uses (bank-sync fields, sync history, unknown widget and rule types) | They live in `actual_origin`. A budget made in Veritas has none. When a budget has it and the export leaves it out, the export says so before it's saved. |
| Undo history | It describes one session. |
| Snapshots and backups | They are separate files. |

## Versioning

Adding a key, or a value to an enum, is a new major version, because the importer refuses what it doesn't know.

Until the first release, `/1` changes in place and older files are not read.
