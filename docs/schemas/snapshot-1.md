# veritas.snapshot/1

The JSON that Share with an AI writes. The Markdown version carries the same figures from the same value. What each figure means, and which core read it comes from, is in [docs/finance/snapshot.md](../finance/snapshot.md) (SNAP-n). This file only describes the shape.

## Conventions shared with veritas.export/1

`veritas.export/1` is not on `dev` yet. The snapshot follows its conventions, and the two should be reconciled when it lands.

- An amount is a JSON string holding a decimal number: the stored integer divided by 100, two decimals, ASCII `-` for negative, no symbol and no thousands separator (`"-1234.56"`). With rounding on, it is an integer string with no decimal point (`"-1230"`).
- An id is the entity's UUID as a string.
- A date is `YYYY-MM-DD`. A month is `YYYY-MM`.
- Keys are camelCase and written in alphabetical order. An absent value is an absent key, never `0` (SNAP-0.6). `null` is used only where a field is always present and can be empty, and each use is named below.

## What the snapshot adds

- `format` is `"veritas.snapshot"` and `version` is `1`. A change that removes or renames a key increments `version`.
- Money has one sign rule per section (SNAP-0.4), written out in the `conventions` array so a reader without this file has it.
- Amounts in the JSON and the Markdown are the same strings. Redaction runs on the value before either is written.

## Top level

| Key | Type | Notes |
|---|---|---|
| `format`, `version` | string, number | `veritas.snapshot`, `1` |
| `budgetName` | string | Absent when the budget has none |
| `asOf` | string | Timestamp for people. Decides nothing |
| `asOfDate` | date | The one date every read was given |
| `currency` | string | Currency code. Absent when unset |
| `oldScaleNotice` | string | CLS-12.20 notice, only when amounts may read 100 times too small |
| `redaction` | object | See below |
| `conventions` | string[] | The fixed lines C-1 to C-24, then any lines for the settings used |
| `accounts` | Account[] | |
| `totals` | object | `assets`, `liabilities` (positive), `netWorth` |
| `months` | BudgetMonth[] | The previous month and the current one |
| `goals` | Goal[] | |
| `bills` | object | `missed` and `upcoming`, both Bill[] |
| `netProfit` | NetProfitMonth[] | Up to six complete months, then the current one |
| `transactions` | Transactions | Absent when the list is left out |

`redaction`: `hidePayees` (bool), `hideNotes` (bool), `rounding` (`"exact"` or `"nearest"`) and, when `rounding` is `nearest`, `unit` (`10` or `100`).

## Account

`id`, `name`, `type` (`cash`, `credit`, `investmentOrOtherAsset`, `loan`), `label` (when the user set one), `balance` (negative when money is owed), `closed`, `deleted`.

## BudgetMonth

`month`, `toBudget`, `budgetIncome`, `fromLastMonth`, `overspentLastMonth`, `budgeted` (positive), `forNextMonth`, `activity`, `available`, `groups`.

A group has `id`, `name`, `hidden`, `isIncome`, `envelopes` and its figures. An envelope has `id`, `name`, `hidden`, `archived` and `closedGoal` (each present only when true), `kind` (`expense`, `debt_principal` or `savings`), `rollover` and its figures. Figures are `budgeted`, `activity` and `available`, or only `received` inside an income group.

## Goal

`id`, `categoryId`, `name`, `state` (`active`, `reached`, `reachedSpent` or `closed`), `target`. A goal that is not closed has `available`, `progressPercent` (never rounded) and, when it has one, `targetDate`. An active goal with a date also has `suggestedMonthly` and `monthsLeft`, and `pace` (`onTrack`, `behind`, `noHistory` or `notAdding`) unless it is reached. A closed goal has only `closedMonth` and, when known, `reachedMonth`, with no figures.

## Bill

`billId`, `name` (dropped when payees are hidden), `payee`, `date`, `status` (`missed`, `due`, `upcoming`), `missedCount` (missed bills only, one line per bill), `amount` (`null` when it varies), `amountKind`, `direction` (`in` or `out`), `account`, `autoPost`, `transfersTo`.

## NetProfitMonth

`month`, `partial` (true for the current month), `income`, `expenses`, `netProfit`, `debtPaydown`, `savings`, `netCashFlow`, `unreviewed`. All are positive as labelled (SNAP-5.4).

## Transactions

| Key | Notes |
|---|---|
| `rows` | Newest first, at most 2,000 |
| `included` | `rows.length` |
| `totalMatching` | Rows in the requested range |
| `truncated` | True when `included` is less than `totalMatching` |
| `requestedFrom`, `effectiveFrom`, `to` | `effectiveFrom` is later than `requestedFrom` when the cap cut the range. A cut never leaves a day half in |
| `partialDay` | Set when one day alone is bigger than the cap and is listed partly |

A row has `id`, `date`, `account`, `amount`, `payee`, `category` (`null` when uncategorised), `kind`, `leg` (`mirror` on the repeated side of a transfer), `flags`, `notes`, `transferTo`, `adjustment` (the source of a reconciliation or starting-balance row; the Markdown table has an Adjustment column), `splitDifference` and `lines`. A split parent has `lines` and no `kind`. The Markdown table leaves out transaction ids; the JSON carries them. Each line has `amount`, `payee`, `category`, `kind`, `leg`, `flags`, `notes` and `transferTo`.

With payees hidden, every payee name is `Payee N`, numbered by first appearance and shared across rows, split lines and bills. The payee id stays. A transfer keeps its counterpart account's name. With notes hidden, `notes` is absent everywhere.
