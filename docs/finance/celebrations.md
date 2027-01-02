# Celebrations (CEL)

Three celebrations in design/system.md section 9 depend on money facts. The core decides them (CEL-1 and CEL-2 hand the shell a signal, CEL-3 hands it a state the shell compares). The shell only draws. No celebration ever shows a figure.

All three are built. CEL-1's signal is `Change.paidOff` and its header date is `AccountSummary.paidOffOn` (contract v95). Ryan picked what each one looks like on 2027-01-01 (design/system.md section 9).

## CEL-1 Debt paid off (Fred, 2026-12-21)

### Definitions

- **Loan.** An account that ST-9.1 places as a liability and ST-9.2 puts in the Loans group (off-budget liability: mortgage, car loan, student loan, personal loan). Credit cards (on-budget liability, Credit group) are **not** loans here.
- **Owed.** The negative of the account's balance as of today, in cents. A loan with a balance of -125000 owes 125000. Rows dated after today are not counted (ST-2).
- **Paid off.** Owed goes from above 0 to exactly 0. An overpayment that leaves a credit (owed below 0) is not paid off, and neither is a balance that was 0 from the start.
- **Payoff event.** One transition into Paid off. 0, then owed, then 0 again is a second event.

### Rules

1. **Loans only.** A credit card paid in full each month is ordinary use, and a celebration that fires monthly stops meaning anything. Cards never celebrate. Product question 1 covers a later card rule.
2. **Who causes it.** The postmark plays only when the person's own action brings owed to 0: a transaction added or edited in the register, the loan payment flow, or marking a loan-paying bill Paid. It does not play for import, sync, migration, reconciliation, delete, undo, a daily-run auto-post or a past-dated row opened later. The account is still paid off in those cases, and the header still reads "Paid off.", but nothing plays.
3. **Closed and deleted.** A closed account never celebrates. Closing a loan is allowed only at 0 owed (ST-9.4) and is not an event. A tombstoned account never celebrates.
4. **Once per event.** The core returns the signal once, on the command that caused the event, as `paidOff: [accountId]` in that command's result. The shell holds it in memory until the loan's page is on screen, plays it there once, and stores nothing. An undo, a redo or a new balance before then drops it. If the app is closed before it plays, it does not replay on the next open.
5. **The header label is derived, not a signal.** The read `AccountSummary.paidOffOn: Date?` is the date of the row that took owed from above 0 to 0, with no owed balance since, and `nil` otherwise. Order rows by date, with a starting balance before its day's other rows, then by the register's sort order, then by id, and take the running balance. The header shows "Paid off." while `paidOffOn` is set and owed is 0. It disappears the moment owed is above 0 again. It carries no amount.
6. **Cents.** Owed is an integer in minor units and the test is exact equality with 0. No rounding, no tolerance.

### Worked examples (cents)

1. Car loan owes 40000. The person adds a payment of 40000. Owed is 0: signal fires, `paidOffOn` is that row's date.
2. Owes 40000, payment of 40100: owed is -100, a credit. Not paid off, no signal.
3. Owes 40000, payments of 25000 and 15000 on two days. The signal fires on the second add only. `paidOffOn` is the second date.
4. The person deletes the 15000 payment: owed 15000, header clears. Re-adding it fires a second event.
5. A bank import brings in the last 15000 payment: owed is 0, header reads "Paid off.", and no postmark lands.
6. A credit card owes 80000 and is paid 80000 on its due date: no signal, no label. Every month.
7. A mortgage with a starting balance of -9000000 and no payments: owed 9000000, nothing. A loan opened at 0 owed: never an event.

### Product question for Ryan

1. **Cards that were carried.** **Decided no (Ryan, 2026-12-21): no card celebrations.** Rule 1 stands. If wanted later, the rule that fits is owed above 0 at two consecutive statement closes (statements.md), then paid to 0, and it would be a new rule.

## CEL-2 Budget birthday (Fred, 2026-12-21)

### Definitions

- **First day.** The earliest civil date among live transactions (not tombstoned) that are not an account's starting balance (CLS-4 row 2, `starting_balance_flag = 1`), dated on or before today, in accounts that are not tombstoned. Closed accounts count (history stays). On-budget and off-budget accounts both count. A split's children share their parent's date, so the parent stands for them. Reconciliation adjustments and transfers count like any row, because a transfer is activity the person recorded.
- **Birthday.** For `n` = 1, 2, 3 and so on, the first day's month and day in year `first.year + n`. Feb 29 falls on Feb 28 in a year that has no Feb 29, and on Feb 29 in one that does.
- **Today.** The person's calendar date (the pretend date moves the seasonal layer only, never this definition's data).

### Rules

1. **It repeats every year.** One year old, two years old and so on, each on its birthday. The core returns `budgetAge: Int?` for today: `n` on a birthday and `nil` on every other day. The subtitle reads "One year old today" for 1 and the content writer words 2 and up.
2. **Before the first year.** No transaction yet, or first day less than one year back: `nil`.
3. **Starting balances do not start the clock.** Opening an account with a balance is setup, not use.
4. **History is not rewritten.** An import with older rows moves the first day earlier, and so the birthday and age move with it. Deleting the earliest row moves it later. The birthday follows the data on the day it is read.
5. **Read, not stored.** It is derived every time from the rows and written nowhere, so a budget file in Actual is untouched. The stamp arrives once per birthday, the shell's concern, as for every celebration, and stays for the day.
6. **No figure.** The celebration names an age, never an amount or a count of transactions.

### Worked examples

1. First non-starting row dated 2025-12-24, today 2026-12-24: `budgetAge` 1. Today 2026-12-23 or 2026-12-25: `nil`. Today 2027-12-24: 2.
2. Only a starting balance dated 2025-01-01 and nothing else: `nil`.
3. A starting balance 2025-01-01 and the first real row 2025-03-10: the first day is 2025-03-10, the birthday 2026-03-10.
4. First day 2024-02-29: 2025-02-28 gives 1, 2026-02-28 gives 2, 2028-02-29 gives 4, 2027-02-28 gives 3.
5. An import adds a row dated 2022-06-01 to a budget that was 1 year old: the first day is now 2022-06-01, and the next 06-01 is its fourth birthday, not its first.
6. The only live row is dated after today: `nil`.

### Product question for Ryan

1. **Imported history.** **Decided: accepted as recommended (Ryan, 2026-12-21).** A person who imports five years of history sees "Five years old today" on a day their Veritas budget is days old. Recommendation: accept it. It is true to the money, Wrapped counts the same history, and the alternative needs a creation date Actual's file does not hold. If you want Veritas's own age, the first-run date would have to be stored as a new Veritas-only setting, which is a new setting for you to approve.

## CEL-3 Goal reached (Fred, 2026-12-21)

The shell plays this from a state the core already returns, `GoalSummary.state` (`active`, `reached`, `reachedSpent`, `closed`; debt.md DEBT-8.2). No new core signal and no stored flag. The shell-observed transition is acceptable **only with the exclusions below**. Without them it would play on undo, import and reopen.

### Definitions

- **Reached.** `state` is `reached`: stored status `reached` and `available >= target` (DEBT-8.2, forecasting.md "Spent goals"). `reachedSpent` is not reached here.
- **Observed transition.** The shell holds, in memory only, the last `state` it read for each goal it has shown. An observed transition is `active` then `reached` for the same goal id, between two consecutive reads.
- **Own action.** A command the person issued on screen that changes budget or money: a budget edit, Move budget, a transaction added or edited, Move money, marking a bill Paid, or a transaction added in the register.

### Rules

1. **One event.** The celebration plays only for an observed transition `active` to `reached` that follows an own action, on a goal card that is on screen when the state changes. It plays once for that transition.
2. **What never plays.** A goal read for the first time (opening the screen, opening the budget, a new goal created already at its target, a goal that appears after an import): there is no earlier state, so no transition. Also never for:
   - `closed` to `reached` (Reopen, DEBT-8.2), or `closed` to anything.
   - `active` to `reachedSpent` directly, or `reachedSpent` to `reached`. Only a goal that holds its target is celebrated.
   - A change that follows undo, redo, import, sync, migration, reconciliation, delete, or a daily-run auto-post. After these the shell records the new state as the baseline and plays nothing.
   - A goal not visible. Its card is not drawn, so the event is not played later when the screen opens (the "reopening a screen already in that state" rule of design/system.md section 9).
3. **Re-target is a new event.** A re-target returns a reached goal to `active` (DEBT-8.2, D71). Reaching the new target afterwards is a new transition and plays again, because the person set a new target and reached it. Wrapped still counts the goal once (`reached_month` is kept).
4. **Nothing is stored.** If the app closes before it plays, it does not replay on the next open. The card simply reads "Reached".
5. **Under Reduce Motion** the card still changes state and shows the medal, and the ring's turn is skipped (design/system.md section 9).
6. **No figure.** The celebration carries no amount.
7. **Why the shell may do this.** The money verdict, `available >= target` and the one-way status, is the core's (DEBT-8.2: the status is set in the same SQLite transaction as the change). The shell compares two values the core gave it and decides nothing about money. It does not compare `available` to the target itself.

### Worked examples (cents)

1. Goal target 150000, available 140000, active. The person assigns 10000 in the budget: the state becomes `reached`, the shell sees `active` then `reached` after an own action: plays.
2. The person undoes that assignment: state `active`, no play. Redo: `reached`, no play (after redo the new state is only the baseline).
3. An import adds a row that lifts available from 120000 to 150000 and the goal flips to `reached`: no play.
4. The person buys at 148000: `reached` to `reachedSpent`, no play. A refill is not a celebration.
5. A closed goal is reopened and comes back `reached`: no play.
6. The goal is reached while the Budget screen is not open: nothing plays when the screen opens. The card reads "Reached".
7. Re-target from 150000 to 200000 (state `active`), then available reaches 200000 by the person's own budget edit: plays.
