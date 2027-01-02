# veritas.snapshot/1

The JSON that Share with an AI writes. The Markdown version carries the same figures from the same value. What each figure means, and which core read it comes from, is in [docs/finance/snapshot.md](../finance/snapshot.md) (SNAP-n). This file only describes the shape.

## Conventions shared with veritas.export/1

`veritas.export/1` is not on `dev` yet. The snapshot follows its conventions, and the two should be reconciled when it lands.

- An amount is a JSON string holding a decimal number: the stored integer divided by 100, two decimals, ASCII `-` for negative, no symbol and no thousands separator (`"-1234.56"`). With rounding on, it is an integer string with no decimal point (`"-1230"`).
- With percentages only, no amount is written. A figure that has a base (SNAP-7.10) is written as its share under the amount key plus `Share` (`balanceShare`, `budgetedShare`): a string with one decimal and no `%` (`"-8.2"`, `"0.0"`). A share whose base is at or below 0 is absent.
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
| `budgetId` | string | The budget's id, which Suggestions carry in `basedOn` |
| `budgetName` | string | Absent when the budget has none |
| `asOf` | string | Timestamp for people. Decides nothing |
| `asOfDate` | date | The one date every read was given |
| `currency` | string | Currency code. Absent when unset |
| `oldScaleNotice` | string | CLS-12.20 notice, only when amounts may read 100 times too small |
| `redaction` | object | See below |
| `conventions` | string[] | The fixed lines C-1 to C-24, then any lines for the settings used and for what the data holds |
| `accounts` | Account[] | |
| `totals` | object | `assets`, `liabilities` (positive), `netWorth` |
| `months` | BudgetMonth[] | The previous month and the current one |
| `goals` | Goal[] | |
| `bills` | object | `missed` and `upcoming`, both Bill[] |
| `netProfit` | NetProfitMonth[] | Up to six complete months, then the current one |
| `transactions` | Transactions | `{"leftOut": true}` when the list is left out, never an empty list |

`redaction`: `hidePayees` (bool), `hideNotes` (bool), `rounding` (`"exact"`, `"nearest"` or `"percent"`), when `rounding` is `nearest`, `unit` (`10` or `100`), and `leftOut`: `accounts` and `categories` (how many the user left out, never which) and `transactions` (true when the list is left out).

With percentages only, these keys are dropped: `totals.assets`, each month's `budgetIncome`, each Net Profit month's `income`, a goal's `target`, `available` and `suggestedMonthly`, a bill's `amount`, and a transaction's or line's `amount` and `splitDifference`. A transaction and a line carry `direction` (`out` or `in`, absent when the amount is 0) instead.

## Account

`id`, `name`, `type` (`cash`, `credit`, `investmentOrOtherAsset`, `loan`), `label` (when the user set one), `balance` (negative when money is owed), `closed`, `deleted`, `valueUpdatedOn`, the date of its latest stated value on or before `asOfDate`, when it has one (SNAP-1.3), and `interest`, only on an account whose interest is kept track of.

`interest`: `basis` (`apr` or `apy`) and `rate` (percent a year as text), both absent when no rate is in effect; `estimatedOn` (date); `posting` (`ask` or `auto`, savings only); `paying` (boolean, loans only); `unpaidEstimate` (amount above 0, loans only, absent when 0); `waitingEstimates`, a list of `{date, amountEstimate}`, absent when empty. With percentages only there is no `unpaidEstimate` and no `amountEstimate`.

## BudgetMonth

`month`, `toBudget`, `budgetIncome`, `fromLastMonth`, `overspentLastMonth`, `budgeted` (positive), `forNextMonth`, `activity`, `available`, `groups`.

A group has `id`, `name`, `hidden`, `isIncome`, `envelopes` and its figures. An envelope has `id`, `name`, `hidden`, `archived` and `closedGoal` (each present only when true), `kind` (`expense`, `debt_principal` or `savings`), `rollover` and its figures. Figures are `budgeted`, `activity` and `available`, or only `received` inside an income group.

## Goal

`id`, `categoryId`, `name`, `state` (`active`, `reached`, `reachedSpent` or `closed`), `target`. A goal that is not closed has `available`, `progressPercent` (never rounded) and, when it has one, `targetDate`. An active goal with a date also has `suggestedMonthly` and `monthsLeft`, and `pace` (`onTrack`, `behind`, `noHistory`, `notAdding` or `tooSlow`) unless it is reached. A closed goal has only `closedMonth` and, when known, `reachedMonth`, with no figures.

## Bill

`billId`, `name` (dropped when payees are hidden), `payee`, `date`, `status` (`missed`, `due`, `upcoming`), `missedCount` (missed bills only, one line per bill), `amount` (`null` when it varies), `amountKind`, `direction` (`out`, `in` or `move`, as on the Bills page), `filedAs` (`bill`, `paycheck` or `scheduled`, where the person lists it: docs/finance/bills.md BL-7), `account`, `autoPost`, `transfersTo`. When the account paid into is left out, `transfersTo` is `{"leftOut": true, "type": "<type>"}` and `payee` is absent.

## NetProfitMonth

`month`, `partial` (true for the current month), `income`, `expenses`, `netProfit`, `debtPaydown`, `savings`, `netCashFlow`, `unreviewed`, and `interestAdded` when interest was added to a loan that month (already inside `expenses`, SNAP-5.3; `interestAddedShare` with percentages only). All are positive as labelled (SNAP-5.4).

## Transactions

| Key | Notes |
|---|---|
| `rows` | Newest first, at most 2,000 |
| `included` | `rows.length` |
| `totalMatching` | Rows in the requested range |
| `truncated` | True when `included` is less than `totalMatching` |
| `requestedFrom`, `effectiveFrom`, `to` | `effectiveFrom` is later than `requestedFrom` when the cap cut the range. A cut never leaves a day half in |
| `partialDay` | Set when one day alone is bigger than the cap and is listed partly |

A row has `id`, `date`, `account`, `amount`, `payee`, `category` (`null` when uncategorised), `kind`, `leg` (`mirror` on the repeated side of a transfer), `flags`, `notes`, `transferTo`, `adjustment` (`reconciliation`, `offbudget_revaluation` or `offbudget_interest`; the Markdown table has an Adjustment column), `splitDifference` and `lines`. A row Veritas derived from a stated value has `valueUpdate: true` and no `payee` or `notes`; the Markdown table names it "Value update" (SNAP-6.4). A split parent has `lines` and no `kind`. The Markdown table has an Id column, so an AI reading only the Markdown can name a transaction in its Suggestions. Each line has `amount`, `payee`, `category`, `kind`, `leg`, `flags`, `notes` and `transferTo`. A row or line whose amount is still our interest estimate has `estimate: true`, in every mode. A row of interest added to a loan has `no_cash` in `flags`.

A transfer whose other account is left out has `transferTo` `{"leftOut": true}` and no `payee`. Rows in a left-out account or category are not listed, and `totalMatching` counts only what is left.

With payees hidden, every payee name is `Payee N`, numbered by first appearance and shared across rows, split lines and bills. The payee id stays. A transfer keeps its counterpart account's name. With notes hidden, `notes` is absent everywhere.
