# Celebrations (CEL)

Two celebrations in design/system.md section 9 depend on money facts. The core decides them and hands the shell a flag. The shell only draws. Neither celebration ever shows a figure.

## CEL-1 Debt paid off (Fred, 2026-12-21)

### Definitions

- **Loan.** An account that ST-9.1 places as a liability and ST-9.2 puts in the Loans group (off-budget liability: mortgage, car loan, student loan, personal loan). Credit cards (on-budget liability, Credit group) are **not** loans here.
- **Owed.** The negative of the account's balance as of today, in cents. A loan with a balance of -125000 owes 125000. Rows dated after today are not counted (ST-2).
- **Paid off.** Owed goes from above 0 to exactly 0. An overpayment that leaves a credit (owed below 0) is not paid off, and neither is a balance that was 0 from the start.
- **Payoff event.** One transition into Paid off. 0, then owed, then 0 again is a second event.

### Rules

1. **Loans only.** A credit card paid in full each month is ordinary use, and a celebration that fires monthly stops meaning anything. Cards never celebrate. Product question 1 covers a later card rule.
2. **Who causes it.** The burst plays only when the person's own action brings owed to 0: a transaction added or edited in the register, the loan payment flow, or marking a loan-paying bill Paid. It does not play for import, sync, migration, reconciliation, delete, undo, a daily-run auto-post or a past-dated row opened later. The account is still paid off in those cases, and the header still reads "Paid off.", but nothing bursts.
3. **Closed and deleted.** A closed account never celebrates. Closing a loan is allowed only at 0 owed (ST-9.4) and is not an event. A tombstoned account never celebrates.
4. **Once per event.** The core returns the signal once, on the command that caused the event, as `paidOff: [accountId]` in that command's result. The shell plays the burst and the one-time sidebar check from it and stores nothing. If the app is closed before it plays, it does not replay on the next open.
5. **The header label is derived, not a signal.** The read `AccountSummary.paidOffOn: Date?` is the date of the row that took owed from above 0 to 0, with no owed balance since, and `nil` otherwise. Order rows by date, then by the register's sort order, then by id, and take the running balance. The header shows "Paid off." while `paidOffOn` is set and owed is 0. It disappears the moment owed is above 0 again. It carries no amount.
6. **Cents.** Owed is an integer in minor units and the test is exact equality with 0. No rounding, no tolerance.

### Worked examples (cents)

1. Car loan owes 40000. The person adds a payment of 40000. Owed is 0: signal fires, `paidOffOn` is that row's date.
2. Owes 40000, payment of 40100: owed is -100, a credit. Not paid off, no signal.
3. Owes 40000, payments of 25000 and 15000 on two days. The signal fires on the second add only. `paidOffOn` is the second date.
4. The person deletes the 15000 payment: owed 15000, header clears. Re-adding it fires a second event.
5. A bank import brings in the last 15000 payment: owed is 0, header reads "Paid off.", no burst.
6. A credit card owes 80000 and is paid 80000 on its due date: no signal, no label. Every month.
7. A mortgage with a starting balance of -9000000 and no payments: owed 9000000, nothing. A loan opened at 0 owed: never an event.

### Product question for Ryan

1. **Cards that were carried.** Recommendation: do not celebrate cards in this chunk. If wanted later, the rule that fits is owed above 0 at two consecutive statement closes (statements.md), then paid to 0. It needs a statement history the core already has, but it is a new rule, so it waits for your answer.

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
5. **Read, not stored.** It is derived every time from the rows and written nowhere, so a budget file in Actual is untouched. The burst plays once per birthday per day, the shell's concern, as for every celebration.
6. **No figure.** The celebration names an age, never an amount or a count of transactions.

### Worked examples

1. First non-starting row dated 2025-12-24, today 2026-12-24: `budgetAge` 1. Today 2026-12-23 or 2026-12-25: `nil`. Today 2027-12-24: 2.
2. Only a starting balance dated 2025-01-01 and nothing else: `nil`.
3. A starting balance 2025-01-01 and the first real row 2025-03-10: the first day is 2025-03-10, the birthday 2026-03-10.
4. First day 2024-02-29: 2025-02-28 gives 1, 2026-02-28 gives 2, 2028-02-29 gives 4, 2027-02-28 gives 3.
5. An import adds a row dated 2022-06-01 to a budget that was 1 year old: the first day is now 2022-06-01, and the next 06-01 is its fourth birthday, not its first.
6. The only live row is dated after today: `nil`.

### Product question for Ryan

1. **Imported history.** A person who imports five years of history sees "Five years old today" on a day their Veritas budget is days old. Recommendation: accept it. It is true to the money, Wrapped counts the same history, and the alternative needs a creation date Actual's file does not hold. If you want Veritas's own age, the first-run date would have to be stored as a new Veritas-only setting, which is a new setting for you to approve.
