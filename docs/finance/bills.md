# Bills (BL)

Veritas does not change what a bill is or when it recurs. Those follow Actual's schedules (forecasting.md FC-2). This file covers only what Veritas says about bills on its own screens.

## BL-1 Bill reminder banner (Fred, 2026-12-17)

### Definitions

- **Window.** 1, 3 or 7 days, from Settings › Celebrations & nudges › "Bill reminders". Default 3. The setting itself defaults to on.
- **Window end.** Today plus the window, in whole days. With today Dec 16 and a 3-day window, the window end is Dec 19.
- **Short date.** Month abbreviation and day, such as "Dec 18", with no year.
- **Missed.** An occurrence dated before today.

### Rules

1. **When it is computed.** Once, when a budget opens, and only if the setting is on. It is not recomputed while the budget stays open. The banner carries no money, so a stale banner cannot misstate a balance. It can only be out of date.
2. **Source.** The occurrences returned by `upcoming(days:today:)`. Missed, unpaid occurrences are part of that result.
3. **Filter, in this order.**
   1. Drop every bill whose direction is not Out (BL-6 rule 3). A reminder is for money going out.
   2. Drop occurrences whose status is paid or completed.
   3. Collapse to one row per `billId`, keeping the earliest occurrence by date.
4. **Order.** By date ascending, so missed bills come first. Ties break by bill name, then `billId`, so the same data always gives the same sentence.
5. **No amounts.** The banner never shows a dollar figure. Bill amounts can be estimates (FC-2: About and Between amounts), and a reminder should not look like a quote.
6. **Nothing left, no banner.** If no rows remain, there is no banner and no empty state.
7. **Clearing.** The banner is cleared when the budget closes, and again before a new budget is shown as open, so one budget's bills never appear over another.
8. **Read only.** The banner does not post, skip or change any bill.

### Text (exact strings)

`N` is the count of rows after step 3 minus one. `Name` is the bill's name as stored. `Day` and `End` are short dates.

- One row, upcoming (dated today or later): `{Name} is due {Day}.`
- One row, missed: `{Name} was due {Day}.`
- More than one row: the first row's clause as above, without its final period, then `, and {N} other bill is due by {End}.` when N is 1, or `, and {N} other bills are due by {End}.` when N is 2 or more.
- Every other bill is "due by" the window end, missed ones included, because a missed bill is also due by that date. The clause is true for overdue and upcoming bills alike.

### Worked examples (today = Dec 16, window 3, so End = Dec 19)

1. Rent, one occurrence Dec 18, nothing else: `Rent is due Dec 18.`
2. Rent, one occurrence Dec 14, unpaid: `Rent was due Dec 14.`
3. Rent Dec 14 (missed), Phone Dec 17, Water Dec 19: `Rent was due Dec 14, and 2 other bills are due by Dec 19.`
4. Rent Dec 18 and Phone Dec 19: `Rent is due Dec 18, and 1 other bill is due by Dec 19.`
5. Rent has Dec 14 (paid) and Dec 18 (unpaid): the paid row is dropped before the collapse, so Rent is one row dated Dec 18. `Rent is due Dec 18.`
6. Rent has Dec 14 (missed, unpaid) and Dec 18 (unpaid): one row per bill, the earliest, so Dec 14. `Rent was due Dec 14.` The Dec 18 occurrence does not add to N.
7. Paycheck (income) Dec 17 and Rent Dec 18: income is dropped. `Rent is due Dec 18.`
8. Every remaining occurrence is paid or completed: no banner.
9. Setting off: no banner, and `upcoming` need not run.
10. Window 7 from Dec 16: End is Dec 23. A bill dated Dec 22 is included and the clause reads "by Dec 23."

### Product question for Ryan

When a schedule has no name, the banner needs a fallback. Options: the payee's name, or the word "Bill". The banner uses the payee's name, then "Bill" (decided 2026-12-17).

## BL-2 Extra settings on a bill's rule (Fred, 2026-12-17)

### Definitions

- **Own settings.** The conditions and actions Actual's `extractScheduleConds` reads as the bill itself: payee is, account is, amount is / isapprox / isbetween, date is / isapprox, the link-schedule action, one plain "set category" (including one with `options.splitIndex` 0, as Actual's rule editor writes it), and the plain "set amount" Actual keeps equal to the bill's amount. The bill editor's own fields write these and nothing else does.
- **Extra settings.** Every other condition and action on the bill's rule, such as "imported payee contains", "notes contains", "amount is greater than", "set notes to".

### Rules

1. **Editable.** The bill editor adds, edits and removes extra conditions and actions, with the same validation as the rules editor. The rule's conditions operator (and / or) is left as stored.
2. **An extra may not restate an own slot.** Refused: payee is, account is, amount is / isapprox / isbetween (without inflow or outflow), date is / isapprox, and a plain "set category" on the transaction. The category message is "Set the bill's category with the bill's own field." Each own slot has one place to be edited, so the rule can never hold two answers (one classification, in one place).
3. **Extra amount conditions are allowed.** An extra amount condition (greater than, at least, less than, at most, or inflow / outflow is) only narrows which transactions Actual links to the bill. The bill's scheduled amount, its forecasts (FC-2) and its reminders (BL-1) always come from the bill's own amount, never from an extra condition. Veritas does not refuse it, because the rule is Actual's and the result is Actual's.
4. **Warn when it can never match.** If the extra amount condition and the bill's own amount (exact for "is", the range for "about" and "between") share no value, or an inflow / outflow condition disagrees with the sign of the bill's own amount, the editor shows a warning and still saves: "No payment can match both the bill's amount and this condition, so Actual will not link payments to this bill." The test uses integer cents only. There is no warning when the rule's conditions join with "or", because there an extra condition widens the match instead of narrowing it.
5. **An extra "set amount" is refused.** Actual keeps a plain "set amount" equal to the bill's scheduled amount (`updateActions`), so a second one would conflict with the bill's own amount. Message: "Set the bill's amount with the bill's own field." A "set amount" already on a rule from Actual is left untouched (rule 6).
6. **What cannot be edited.** A part the editor cannot build, such as a repeating-date condition or split lines it cannot represent, is kept exactly as stored, never dropped or rewritten, and the row says: "Some of this bill's settings can't be edited here, and saving keeps them." A plain "set amount" already on the rule is one of the bill's own settings, not one of these: it is kept equal to the bill's amount and is not listed under Extra settings.

### Worked examples (cents)

1. Bill amount is -150000 (is). Extra condition "amount is greater than -2000": the values -150000 and anything above -2000 never meet. Warning, saved.
2. Bill amount about -150000 with Actual's 7.5% band, so -161250 to -138750. Extra "amount is less than -140000": -161250 to -140001 overlap. No warning.
3. Bill amount is -150000. Extra "outflow is" with no amount: the sign agrees. No warning. Extra "inflow is": the sign disagrees. Warning.
4. Extra "payee is Landlord" on a bill that has its own payee: refused.
5. Extra "set category Rent" on the transaction: refused with the category message. Extra "set notes to rent": saved.
6. A rule from Actual holds "set amount -150000" alongside the bill's amount -150000: not listed under Extra settings, kept on save equal to the bill's amount, and the editor offers no way to add another.

## BL-3 Rules with templates or formulas (Fred, 2026-12-17)

An action whose `options.template` (Handlebars) or `options.formula` (HyperFormula) holds text is editable as text. Veritas does not run it: the rule's row reads "Veritas doesn't run this rule", and Actual runs it.

1. **Text only.** Veritas stores the typed text exactly as typed. It does not trim inside it, reformat it or convert any number in it. It rejects empty text, text containing a control character, and, for a template, text Actual could not load. A new or edited template or formula is saved only on notes, imported payee, payee name or a split line's notes. Actual drops the whole rule when it can't load a template (`docs/actual-format.md`, R-RULE-3 row; D1, 2026-12-17). One that fills an amount, a split line's amount, a date, cleared or reconciled is kept exactly as stored and edited in Actual: Actual stores a template's amount unrounded and its database refuses a fraction, a formula's amount can be text that reads as Infinity, which the database can't hold, and a date before 1995 is refused, so the add fails for every row the rule matches (D1 fix round 4, 2026-12-18).
2. **No result is ever shown.** Veritas shows no preview, sample amount, "would set" figure or total for a template or formula, on any screen, in any summary or in the assistant (AI-1.5). Any amount on screen is a stored amount.
3. **The whole rule is skipped.** When Veritas applies rules to transactions itself, a rule with a template or formula action is skipped entirely, never run for its other actions only. A half-applied rule would leave a transaction that neither Veritas nor Actual would have produced.
4. **A formula that sets an amount, a split amount or a date** is kept as stored and edited in Actual (rule 1). When Veritas leaves it alone, the usual split reconciliation applies to the transactions once Actual has written them, and a split that does not add up is reported as it always is.
5. **No creating.** Veritas edits existing templates and formulas and does not offer to create new ones (decided 2026-12-17).
6. **The risk, in plain words.** Editing a template or formula changes the text Actual writes on every future matching transaction, and Veritas cannot show it. The editor says so beside the field: "Only Actual runs this." Amounts are kept out of this edit for that reason.

### Worked example

A rule sets the amount with `=amount/3` and its notes change from "a" to "b". It saves, and the formula's text is byte for byte the same.

## BL-4 A bill's own dates (D1 fix rounds 6 and 7, 2026-12-18)

1. **The day the bill falls due: 1995-01-01 to 2099-12-31.** This is the date the schedule stores as its next date and the one Actual's schedule run and Veritas's daily run post: weekend moves, an end after a number of payments and an end date all apply, and once the bill has ended it is its last date. Actual's database refuses a date before 1995-01-01 (`schema-helpers.ts:25-31`), so an auto-post bill due before it fails Actual's schedule run on every sync, and Veritas's daily run would post a transaction with that date. A monthly bill from 1992 that ends after 5 payments falls due on 1992-05-15 and is refused. A monthly bill from 1995-01-01 that moves to the Friday before falls due on 1994-12-30 and is refused. Message: "This bill falls due on 1992-05-15. A bill must fall due from 1995-01-01 to 2099-12-31."
2. **One-time date and repeat end: 1995-01-01 to 2099-12-31.** Message, with the bill's date: "This bill's date is 1990-05-01. A bill's date must be from 1995-01-01 to 2099-12-31." or "This bill ends on 1990-06-15. A bill's end date must be from 1995-01-01 to 2099-12-31."
3. **Repeat start: up to 2099-12-31, with no lower bound.** A loan that started in 1992 is entered as it started, as long as it falls due from 1995 on (rule 1). Message: "This bill starts on 2100-01-01. A bill must start on or before 2099-12-31."
4. **The same bounds as rule dates.** Literal dates in a rule's conditions and in "set date", on a rule or in a bill's extra settings, keep to 1995-01-01 through 2099-12-31.
5. **Stored bills are left as they are.** The bounds apply when a bill is created or edited. The bill editor shows a stored date outside the bounds as stored, never moved into range, and saving names it in the message.

## BL-5 The onboarding paycheck bill (Fred, 2026-12-21; Ryan: "Use it")

Onboarding asks what a typical paycheck deposits, how often, and optionally the date of the next payday. The answer creates one recurring expected income bill (an Actual schedule) in the new budget. Veritas's own `paycheck.typical_deposit` setting is retired (rule 12). The core builds the bill; the shell only passes the answer.

### Definitions

- **The answer.** A deposit amount in minor units, above 0, a cadence: `weekly`, `every_two_weeks`, `twice_monthly`, `monthly` or `varies`, and an optional `next_payday`, a civil date (`YYYY-MM-DD`). The amount is **net take-home, the deposit the bank shows**, never gross. `next_payday` is the day the money reaches the account, the date the bank shows, not the last day worked.
- **Picked date.** The `next_payday` as typed. **Shown date.** The date the bill reads as due after the weekend move: the picked date, or the Friday before it when the picked date is a Saturday or Sunday (`weekend: FridayBefore`).
- **Today.** The calendar date in the person's time zone when the budget is created.
- **Deposit account.** The first on-budget checking account the person kept on the Accounts step, in the order shown there. None if they kept no on-budget checking account.
- **Wages.** The starter income category named "Wages" (starter-categories.md SC-3 row 31, kind `income`).

### Rules

1. **When a bill is made.** Only when the amount is above 0, the cadence is not `varies`, there is a deposit account (rules 2, 4 and 9), and `next_payday`, if given, passes rule 17. A refused date makes no bill, like a refused amount. Otherwise nothing is created and nothing is stored. A bill is never made without an account, because a schedule with no account never posts (`reference/actual/packages/loot-core/src/server/schedules/app.ts:605-607`) and would sit in Upcoming with no way to be paid.
2. **Amount: About, positive.** `BillAmount::About { amount }` with the amount as typed, positive (income, R-BILL-5). It is About because a net deposit moves with overtime, benefits and tax changes, and an exact bill would stop matching the real deposit by one cent. About matches within 7.5% (`shared/schedules.ts` `isapprox`), and the forecast then uses the median of the deposits linked to the bill, falling back to the stated amount (FC-2). The forecast marks it estimated, and no screen calls it exact.
3. **Cadence to recurrence.** All with `end: Never` and `weekend: FridayBefore` (payroll pays the business day before a weekend), and `start` per rule 5:

   | Cadence | Frequency and pattern |
   |---|---|
   | `weekly` | `Weekly`, interval 1 |
   | `every_two_weeks` | `Weekly`, interval 2 |
   | `twice_monthly` | `Monthly`, interval 1, patterns day 15 and day -1 (last day of the month), or the pair rule 16 gives when `next_payday` is set |
   | `monthly` | `Monthly`, interval 1, pattern day -1 (last day of the month), or the one day rule 16 gives when `next_payday` is set |
   | `varies` | no bill (rule 4) |

   The twice-monthly days are the 15th and the last day because that is the common semi-monthly payroll. It is not the 1st and 15th. Both are a guess until the person gives a next payday (rule 16) or sets their own dates in the bill's editor.
4. **"It varies" makes no bill.** A bill states a date, and a made-up date would put a made-up paycheck into the forecast. A varying income is learned from the deposits the person records (FC-1). Nothing is stored for it, and its amount, if typed, is not used.
5. **First date when no `next_payday` is given.** The question is optional. When it is skipped (no value), the first date is a stated guess that cannot start in trouble. Rules 16 and 17 cover a given date, and a given date replaces everything in this rule.
   - `weekly`: `start` is Today plus 7 days. `every_two_weeks`: Today plus 14 days. If that falls on a Saturday or Sunday, it moves forward to the Monday.
   - `twice_monthly` and `monthly`: `start` is Today plus 1 day. Actual stores the first date on or after `start` that fits the pattern.
   - So the stored next date is never before Today: the bill is **never Missed** at creation (`getStatus`, `shared/schedules.ts:52`, mirrored by `status` in `crates/veritas-rules/src/schedule.rs`). A weekend move can land it on Today in one edge case, as when Today is a Friday and the 15th is the Saturday after, and then it reads Due, never Missed. Nothing posts either way (rule 7).
   - A guessed weekday or week can put the forecast's paychecks in the wrong month for a two-week cadence (26 or 27 payments in a year, and 2 or 3 in a month). The forecast says so through its range (FC-4), and the bill's date is editable like any bill's. The BL-4 bounds always hold here.
6. **Envelope: Wages.** The bill's category is Wages. The category matters: Actual's To Budget counts income-category rows only, so a posted paycheck in no category would not become money to assign. If the budget has no category named Wages (deleted or renamed before this step), use the first live `income`-kind category, never "Starting Balances", and if there is none, no bill. The core looks the category up. The shell passes no id.
7. **`auto_post` is false.** The bill waits in Upcoming for Received. An auto-post would put a paycheck in the register that the person has not received, and that inflates To Budget with money that is not in the bank. Income is never posted on a guess.
8. **To Budget.** A bill that has not posted does not touch To Budget. Actual's `to-budget` is computed from `available-funds`, which is built from posted income-category transactions and budget cells (`server/budget/envelope.ts:114-122` and `:193-200`). No schedule is read. The bill changes To Budget only when the person marks it Received, and then by the amount of the row posted, the About amount as stated.
   - **A payday of Today changes nothing here.** The bill is Due and has not posted (rule 7), so To Budget is unchanged until Received.
   - **What onboarding may show.** A plain line such as "Paycheck: about $2,400.00 every two weeks" with the next date (the shown date, read back from the bill), marked as expected. The figure is the person's own, read back from the bill.
   - **What it may not show.** It must not be added to To Budget, shown next to it as a total, or described as "To Budget fills with your paycheck". The $2,400 on layouts.md's lesson row is the lesson's sample, not the person's answer. In the real budget, To Budget at the Assign step is Actual's number from posted rows. After the Accounts step that is the sum of the starting balances (CLS-12) and nothing from the bill.
9. **Blank, zero, negative or a range.**
   - **Blank:** no bill, nothing stored. The question stays optional.
   - **Zero or negative, or text that is not a number:** refused with "Enter one amount more than zero." The core's evaluator runs the text first.
   - **A range:** onboarding takes **one figure**. "2000-2400" is arithmetic to the evaluator and gives -400, which is refused by the rule above. Do not read it as a range. "about 2,200" is not a number and is refused. A person with a range types a typical figure now and sets Between later in the bill's editor, because an About amount already admits it varies.
10. **Payee and name.** The bill's name is "Paycheck" (final wording from the content writer). It has **no payee**: onboarding does not create a "Paycheck" payee, because a made-up payee would sit in the payee list, in imports and in rules forever, and an employer is the right payee once the person knows what their bank calls it. Actual refuses two schedules with the same name (`server/schedules/app.ts:295-301` and `:367-370`).
11. **Create once.** Creation is one command inside the budget's creation, not a later step. If a bill named "Paycheck" already exists (a budget replayed, imported or restored), nothing is created and the existing bill is left alone. Back never goes behind budget creation, so the person cannot make a second one.
12. **The setting is deleted (Ryan, 2026-12-21).** The bill is the one record, so editing the bill in Bills cannot disagree with a second copy. `paycheck.typical_deposit` is no longer a Veritas setting: the writer, the reader, the `TypicalDeposit` types, the `veritas_meta` key and `Command.setTypicalDeposit` are removed, with no migration, because pre-alpha has no upgrade path for Veritas's own settings. A leftover `paycheck.typical_deposit` row in a file is not read and not removed, because `veritas_meta` keeps keys it does not know (actual-format.md section 3.12). Nothing read the setting (to-budget.md TB-12.8).
13. **Forecast and the counted-twice notice.** The bill is an income schedule that feeds Wages (FC-2 and FC-1). Wages takes the bill's occurrences, and its history baseline is built from the rows **not linked to the bill** only (FC-1, monthly series). A budget with no hand-typed Wages deposits has no baseline there, so nothing is counted twice. A row the person adds by hand runs the rules, the bill's own rule included (`crates/veritas-session/src/transactions.rs:227`, `crates/veritas-rules/src/trigger.rs:239-241`), so one that matches the bill's conditions (payee, account, date within 2 days, amount: exact, within 7.5% for About, inside a Between range) is linked and counted once. Actual does the same (`reference/actual/packages/desktop-client/src/components/transactions/TransactionList.tsx:275`). One that doesn't match is not linked, becomes a baseline next to the bill's occurrence, and is counted twice (FC-2, double counting) (corrected 2026-12-25).
    - **Where and when.** The notice shows on every active, not completed income bill (the schedule's amount is a deposit, R-BILL-5), wherever the bill is opened for viewing or editing, and on no other bill. The condition is a plain property of the bill, so the core adds no signal and the shell computes nothing. It is not limited to the onboarding bill, because every income bill is a known flow with the same double count. It does not wait for evidence, because the forecast's own double-count list (`possibleDoubleCounts`, FC-2) does not flag an income flow that feeds a category: it looks at spending bills and at income flows that feed no category (`crates/veritas-forecast/src/projection.rs`, `double_counts`). A warning that waits for that list would never show for Wages.
    - **Kind.** `Notice(.info, ...)`, not a warning: nothing is wrong. Never playful (design/system.md section 9). It can be dismissed for the session only. Nothing is stored, so it returns the next time the bill is opened.
    - **Open wording fix (2026-12-25).** The text below, and the shipped string (`BillWords.countedTwice`), say no typed deposit is linked. Only one that doesn't match the bill stays unlinked.
    - **Exact text:** "A deposit you type in yourself isn't linked to this bill, so the forecast counts it twice. Mark the bill Received instead."
    - **Not shown** on an expense bill, on an ended or completed bill, or in the Bills list rows.
14. **What a Received row is.** Received (the core's `MarkPaid` command) posts one row of the About amount, net, in Wages, uncleared, to the deposit account. It carries no withholding children. It is **not** the gross-with-splits paycheck of CLS-10, so it carries `w2_income` at the net figure and the withholding categories get nothing. It is right for cash and To Budget (money that arrived is money to assign) and it understates wages and taxes withheld for tax reports. This is a known limit and product question 2.
15. **Logic lives in the core.** One core function takes the answer and the account list and returns the `BillDraft` (or none). It does the cadence mapping, the dates (rules 5, 16 and 17), the category lookup and the amount check, and every number and date on screen is read back from the bill. The shell passes the typed text, the cadence id, the optional `next_payday` and Today. `CreatePaycheckBill { amount, cadence, account_id, next_payday: Option<String> }`, with `next_payday` as `YYYY-MM-DD`.
16. **A given `next_payday`: what it sets.** The `start` is the picked date, exactly as typed. It is never moved for a weekend: the weekend move belongs to `FridayBefore`, which changes the shown date and not the stored start. A Saturday start on a weekly bill is stored as that Saturday and falls due the Friday before, every week. Let `d` be the picked date's day of the month.
    - **Last-day test.** If the picked date is the last day of its month (28 or 29 in February, 30 or 31 elsewhere), `d` is read as "last day" (pattern -1), not as a number. Otherwise `d` is the number.
    - `weekly`, `every_two_weeks`: `Weekly`, interval 1 or 2, `start` = picked date. No patterns.
    - `monthly`: one pattern, day -1 if the last-day test passes, else day -1 if `d` is 29 or 30 (a payday the month may lack is read as the last day, decided by Ryan 2026-12-21), else day `d`.
    - `twice_monthly`: the pair is
      - last day, or `d` = 15: patterns 15 and -1 (the default pair);
      - `d` = 1: patterns 1 and 15;
      - `d` = 16: patterns 1 and 16;
      - `d` from 2 to 13: patterns `d` and `d + 15`;
      - `d` from 17 to 28: patterns `d - 15` and `d`;
      - `d` = 29: patterns 14 and -1; `d` = 30: patterns 15 and -1 (the same `d - 15` and last day, because a stored 29 or 30 would skip February);
      - `d` = 14 and not the last day: refused (rule 17).
    - The second payday of a pair is a stated guess, read back in words so the person can see it ("the 5th and the 20th") and change it in the bill's editor. Day numbers 29 to 31 are never stored as day patterns: Actual's recurrence skips a month that lacks the day (`crates/veritas-rules/src/recur.rs`, `period_dates`, the `length >= day.abs()` filter), so a pattern of 30 would drop February's paycheck.
    - The stored next date is the first date on or after `start` that fits the patterns. For every pick except a 29th or 30th that is not the last day, the picked date fits, so the stored next date is the picked date. For a 29th or 30th pick, `start` stays as picked and the first payday is the last day of that month on or after the pick (a Dec 30 pick is first due Dec 31; a Feb 29 pick in a non-leap year is not a date). The shown date is its weekend move, and rule 17b runs on that first payday.
    - **The last day is not the picked day.** A 30th payday falls on the 31st in 31-day months (one day later) and on Feb 28 or 29. A 29th payday falls on the 30th or 31st in those months (one or two days later), and on Feb 28 in a non-leap year (one day earlier). The read-back must say "the last day of each month" and must not promise the picked day. Actual cannot store "the 30th, or the last day in short months": day patterns are a union and a day the month lacks is skipped (`reference/actual/packages/loot-core/src/shared/schedules.ts:232-243`, `crates/veritas-rules/src/recur.rs:345-352`).
    - **A person who says the 28th and picks February 28:** the last-day test reads it as the last day. The read-back shows "the last day of each month", and the person can correct it in the editor. This is the one known ambiguity.
17. **A given `next_payday`: when it is refused.** The amount is checked first (rule 9), and a refused amount shows its own message. A date is checked only when the amount is accepted, the cadence is not `varies`, there is a deposit account and no "Paycheck" bill exists yet (rule 11). Then, in this order, the first failure wins and nothing is created:
    - **a. Before Today.** The picked date is before Today. The message must state the picked date, that it is before today, and that the next payday is today or later. Nothing is moved or rolled forward: a person who typed last payday needs to see the mistake, and rolling a two-week cadence forward would silently choose the week for them.
    - **b. Weekend move lands before Today.** The picked date is Today or later but its shown date is before Today. This happens only on a weekend Today: Today Saturday 2026-12-19 and a picked 2026-12-19 or 2026-12-20 both show Friday 2026-12-18, so the bill would be Missed on day one. The message must state that pay due on a weekend is paid the Friday before, name that Friday, and say the date must be a weekday from Today on or a later weekend.
    - **c. Too far ahead.** The picked date is after Today plus the latest next payday for the cadence: weekly 7 days, every two weeks 14 days, twice monthly 16 days, monthly 31 days (the longest gap between two payments of that cadence, so a real next payday is always inside it). It catches a wrong year or a wrong month. The message must state the latest accepted date. The BL-4 bounds (1995-01-01 to 2099-12-31) hold as well and are never the binding limit.
    - **d. A twice-monthly 14th.** A twice-monthly picked date on the 14th (not the last day) is refused: we cannot guess the second payday. The message must say so and ask for another date. A monthly or twice-monthly 29th or 30th is no longer refused (Ryan, 2026-12-21): it is stored as the last day (rule 16) and the read-back says so.
    - **A date of Today is accepted.** The bill reads Due on day one, never Missed (`nextDate === today` is `due`, `shared/schedules.ts:52`), and nothing posts (rule 7). Only Today plus a shown date before Today is refused, rule 17b.
    - **`varies`, a blank amount, or no deposit account with a date given:** no bill, nothing stored, the date is not validated and gets no message. The question is not shown for `varies` (the screen's concern: it follows the cadence the person chose).
    - **Order on screen.** The question appears after the amount and cadence, only when the cadence is not `varies`. The date picker starts empty, because a pre-filled date reads as an answer. Skipping or clearing it sends no value, and rule 5 applies.
    - **Facts the screen's wording must state, and must not.** It states that this is the date the money reaches the account. After a valid date it reads back the shown date, and says when it moved for a weekend. It never says a deposit "will arrive", never ties the date to To Budget, and does not call the answer income. It does not say the date is required.

### Worked examples (amounts in cents; Today = Monday 2026-12-21 unless said)

1. **Every two weeks, 240000, kept checking "Main".** About 240000, `Weekly`, interval 2, start 2027-01-04 (Monday, Today plus 14), FridayBefore, Wages, no payee, `auto_post` false, name "Paycheck". To Budget is unchanged by it.
2. **Weekly, 60000.** Start 2026-12-28 (Today plus 7, a Monday). Next date 2026-12-28.
3. **Every two weeks, Today = Friday 2026-12-18.** Today plus 14 is Friday 2027-01-01, a weekday, so it stays. With Today = Saturday 2026-12-19, plus 14 is Saturday 2027-01-02, moved forward to Monday 2027-01-04.
4. **Twice a month, 120000.** Patterns 15 and last day, start 2026-12-22. Next date 2026-12-31 (Thursday). Then Friday 2027-01-15, then 2027-01-31, a Sunday, which FridayBefore moves to Friday 2027-01-29. A year has 24 paychecks.
5. **Monthly, 500000.** Pattern last day, start 2026-12-22. Next date 2026-12-31. January's last day is Sunday 2027-01-31, so it falls due Friday 2027-01-29.
6. **It varies, 240000 typed.** No bill, no setting. Same with a blank amount.
7. **No kept on-budget checking account.** Nothing is created, even with an amount.
8. **Blank amount, any cadence.** Nothing is created.
9. **"2000-2400".** The evaluator returns -40000 (200000 minus 240000). Refused with "Enter one amount more than zero." Typed "2400-200" gives 220000 and is accepted as arithmetic, which is the evaluator's behavior, not a range.
10. **Exact cents.** Typed `2,400.50` becomes 240050. The bill stores 240050 and the screen shows $2,400.50, with no rounding on the way in or out.
11. **To Budget with the bill.** The person keeps Main with a 150000 starting balance. To Budget is 150000 before and after the bill is created. After Received posts 240000 in Wages, To Budget is 390000.
12. **Category fallback.** Wages deleted, "Side Gig" is the first live income-kind category: the bill uses it. No live income-kind category: no bill.
13. **Replay.** A bill named "Paycheck" already exists: a second creation does nothing and returns no error.
14. **A next payday, every two weeks, 240000.** Next payday Friday 2026-12-25. Start 2026-12-25 (Today plus 4, inside the 14-day limit of 2027-01-04). `Weekly`, interval 2. Next date 2026-12-25, then Friday 2027-01-08. Today plus 14, Monday 2027-01-04, is also accepted and is the limit.
15. **A payday of Today.** Monday 2026-12-21, weekly, 60000, Main has a starting balance of 150000. Start and next date 2026-12-21, status Due, not Missed. Nothing posts, so To Budget is 150000 before and after. When Received posts 60000 in Wages, To Budget is 210000.
16. **Before Today.** Today Monday 2026-12-21, picked 2026-12-20: refused by rule 17a, nothing created. A picked 2026-12-21 is accepted (example 15).
17. **A weekend Today.** Today Saturday 2026-12-19, weekly, picked Saturday 2026-12-19: the shown date is Friday 2026-12-18, before Today, refused by rule 17b. Picked Monday 2026-12-21: accepted. A picked weekend on a weekday Today, Saturday 2026-12-26 with Today Monday 2026-12-21: start stored 2026-12-26 (not moved), shown Friday 2026-12-25, and every later payment is a Saturday shown as the Friday before.
18. **Too far.** Weekly, Today 2026-12-21, picked 2026-12-29 (Today plus 8): refused by rule 17c with the latest accepted date 2026-12-28. Monthly, picked 2027-01-21 is Today plus 31 and accepted. 2027-01-22 is refused.
19. **Monthly on the last day.** Picked Thursday 2026-12-31, 500000: pattern -1, start 2026-12-31, next date 2026-12-31. January's last day is Sunday 2027-01-31, so it falls due Friday 2027-01-29.
20. **Monthly on the 1st.** Picked Friday 2027-01-01 (Today 2026-12-21, inside 31 days): pattern day 1, next date 2027-01-01, then Monday 2027-02-01. A year has 12 paychecks.
21. **Monthly on the 30th.** Picked 2026-12-30: accepted, pattern -1, start stored 2026-12-30, first due Thursday 2026-12-31, then Friday 2027-01-29 (Jan 31 is a Sunday), Friday 2027-02-26 (Feb 28 is a Sunday), Wednesday 2027-03-31. Twice monthly, same pick: patterns 15 and -1. Twice monthly picked the 29th: patterns 14 and -1. Today 2027-02-10, picked Sunday 2027-02-28 (the last day): pattern -1, shown Friday 2027-02-26, and March falls due 2027-03-31.
22. **Twice monthly on the 1st.** Picked Friday 2027-01-01, Today 2026-12-21 (Today plus 11, inside 16 days): patterns 1 and 15, next date 2027-01-01, then Friday 2027-01-15, then Monday 2027-02-01. 24 paychecks a year.
23. **Twice monthly on the 5th.** Picked Tuesday 2027-01-05: patterns 5 and 20, next date 2027-01-05, then Wednesday 2027-01-20, then Friday 2027-02-05. A picked twice-monthly 14th is refused by rule 17d. A picked 16th, when it is inside the limit, gives patterns 1 and 16.
24. **Twice monthly on the last day.** Picked 2026-12-31: patterns 15 and -1, the default pair, with start 2026-12-31 and next date 2026-12-31 where the default start gives the same one.
25. **Skipped or cleared.** No `next_payday`: examples 1 to 5 apply unchanged.
26. **`varies` with a date, or a blank amount with a date.** No bill, no message about the date, nothing stored.

### Product questions for Ryan

1. **Ask for the next payday?** **Decided yes (Ryan, 2026-12-21).** One short optional question with a date picker after the amount and cadence. Skipping keeps the rule 5 guess. Rules 16 and 17 and examples 14 to 26 follow from it. A monthly or twice-monthly pick of the 29th or 30th is accepted as the last day of each month and the real first date is read back (Ryan, 2026-12-21, chosen over refusing it).
2. **Should Received on this bill open the gross-with-splits paycheck flow?** **Decided later, not this round (Ryan, 2026-12-21).** The bill carries the net deposit and CLS-10 wants gross wages with withholding. Until then rule 14 stands and tax views must not present that wages figure as gross. This is a screen change, not a money rule, and nothing here blocks onboarding.

## BL-6 Bills page figures (Fred, 2026-12-24)

Three figures at the top of Bills, and the amounts on the cards under them: **Left to pay by {date}**, **Paid in {month}**, **Still coming in** (by the same date). They are cash going out and coming in. They are not spending or income totals (classification.md CLS-6), they are not a balance, and they never change To Budget. The core computes all of them. The shell adds nothing.

### Definitions

- **Today, month.** The civil date passed to the core, and its calendar month.
- **Horizon (`{date}`).** The later of the last day of the month and today + 7 days. Both ends are included.
- **Occurrence.** One date of a schedule. The first is the stored `next_date`. The rest are the recurrence's dates strictly after it, with weekend moves and end conditions applied. If the dates can't be expanded, the stored `next_date` is the only occurrence. A schedule with no `next_date` has none.
- **Active.** Not tombstoned and not `completed`. Actual stores Pause and End as `completed`, so both are inactive.
- **Linked row.** A live row (CLS-1's view: not tombstoned, and no child of a tombstoned parent) with a `schedule` value.
- **Paid window start.** The occurrence date, or 2 days earlier when the date condition is not `is` and the bill does not auto-post (`reference/actual/packages/loot-core/src/shared/schedules.ts:90-102`).
- **Auto-posting.** `posts_transaction` is set and the bill has a live account. A closed account does not post: Actual's service skips it (`server/schedules/app.ts:687-695`).
- **Direction.** Exactly one of **Out**, **In** or **Move** (rule 3).
- **Amounts.** Integer minor units. Figures and card amounts are magnitudes (positive). Sums use checked addition and fail with `Overflow`. Nothing is divided or rounded.

### Rules

1. **Horizon.** With today 2026-12-24, both candidates are 2026-12-31. With today 2026-12-28, today + 7 is 2027-01-04 and that is the horizon. `Paid in {month}` stays December.

2. **Which occurrences are unpaid.** Only active schedules have any. An occurrence is unpaid when all of these hold:
   1. No linked row of this schedule is dated on or after its paid window start. Actual has no upper bound (`shared/schedules.ts:165-177`), so one payment can cover several past dates.
   2. It is not dated before today while the stored `next_date` is paid (rule 2.1 fails for it) and the bill is not auto-posting. Actual's daily run moves such a bill to its next date **from today** and drops the older dates (`server/schedules/app.ts:802-806`). An auto-posting bill is instead stepped one date at a time and each unpaid one is posted, so its past dates stay counted.

   An unpaid occurrence dated before today is **missed**, dated today is **due**, and later is **upcoming**. Missed occurrences from any earlier month all count, not just the stored one. An auto-post occurrence that has not posted yet is unpaid like any other. Skipped dates are behind `next_date` and do not exist.

3. **Direction, decided once in the core.** It replaces `is_income = amount > 0`. Let `a` be the scheduled amount (for Between, the midpoint of FC-2). A **transfer** bill is one whose payee has a `transfer_account`. An account with no `accounts` row is off-budget (CLS-1). A bill with no account is treated as on-budget on that side.

   | Bill | Condition | Direction |
   |---|---|---|
   | Not a transfer | the bill's account off-budget, either sign or no amount (a revaluation or accrual, CLS-4 row 11: no cash leaves or reaches the budget) | Move |
   | Not a transfer | `a <= 0` or no amount, the bill's account on-budget or none | Out |
   | Not a transfer | `a > 0`, the bill's account on-budget or none | In |
   | Transfer | the **payer** is on-budget | Out |
   | Transfer | payer off-budget, receiver on-budget, and the bill's category is an `income` kind (CLS-4 row 9) | In |
   | Transfer | any other | Move |

   The payer is the bill's account when `a <= 0` or there is no amount, and the payee's transfer account when `a > 0`. So the same move scheduled from either side has the same direction and counts once. A card payment, a loan payment and a move to savings, written either way, are Out. Money drawn back from off-budget savings is Move: it is not income.

4. **What counts.**
   - **Left to pay** sums every unpaid **Out** occurrence dated on or before the horizon, missed ones included. A weekly bill with three dates in range counts three times.
   - **Still coming in** sums every unpaid **In** occurrence dated **today through the horizon**. Missed money is not promised as coming: it is left out of the sum and counted separately as `missed_income_count` (occurrences). Overstating what you owe is the safe mistake. Overstating what is coming is not.
   - **Move** occurrences are in neither figure.
   - The two figures are never added, subtracted or netted against each other.
   - BL-1 step 3.1 drops every bill whose direction is not Out.
   - BL-5 rule 13's "income bill" means direction In.

5. **How amounts combine.** Each figure is `{ low, high, about, no_amount_count }`.

   | Scheduled amount | Adds to `low` | Adds to `high` | Marks |
   |---|---|---|---|
   | Exact | `abs(a)` | `abs(a)` | |
   | About | `abs(a)` | `abs(a)` | `about` |
   | Between | the smaller magnitude | the larger magnitude | |
   | Between with ends of opposite sign | 0 | the magnitude of the end on the side of the midpoint's sign, the money that moves on the bill's own account | |
   | None or unreadable | 0 | 0 | counted in `no_amount_count` |

   - `low == high` shows one amount. Otherwise it shows a range. `about` applies to either, so About plus Between is a range marked "about".
   - `no_amount_count` counts **bills**, not occurrences: "plus 1 with no amount".
   - A figure holding only no-amount bills shows the count, never `0.00` as if nothing were due. A figure holding nothing shows `0.00`.
   - "No amount" means the schedule has no amount condition (`amount_kind` is `None`) or one Veritas can't read. Do not test `scheduled_amount`: `schedule_parts` reports 0 for a missing condition.
   - The stated amount is used for About. This differs on purpose from the forecast, which takes a median (FC-2).

6. **Paid in {month}.** Sums what actually moved, from linked rows, never from scheduled amounts.
   1. Take linked rows of **any** schedule: active, paused, ended, deleted, or no longer found. Deleting a schedule leaves `transactions.schedule` in place (`server/schedules/app.ts:501-510`).
   2. Drop a split child whose parent is linked to any schedule. The parent carries the whole. A child linked while its parent is not counts at its own amount.
   3. A transfer counts **once per pair**, whether one or both legs are linked (Actual copies the schedule to both, `server/transactions/transfer.ts:68-84`). The pair is read from its outflow leg: that account is the payer, and that leg's date and magnitude are used. It is Out when the payer is on-budget, otherwise it is not in this figure. A pair with both accounts off-budget reaches no household money and is on no paid card, as in 6.4. This works when the bill has no account or its account was deleted. If the partner row is missing, apply the same test to the one row, taking the payer from its sign and `transfer_account`. If the outflow leg is a split child whose parent is linked, the pair is already counted in the parent and is skipped.
   4. A row that is not a transfer and sits on an off-budget account is left out altogether: it is in no figure and on no paid card, whatever its sign. Otherwise it counts when its amount is negative. A positive one is money received, not paid. It is never subtracted from this figure, a refund linked to a bill included.
   5. Count rows **dated in the month**, including dates later than today. A payment entered ahead has already left "Left to pay", so it must appear here.

   Every amount is a posted amount, so the figure is exact: no "about", no range. An uncleared estimate posted by auto-post counts at its posted value (FC-2).

7. **Cards.**
   - **One card per bill in "Needs you"** when it has any missed or due occurrence, of any direction. Its amount is the sum (rule 5) of those missed and due occurrences. It states how many are missed and the oldest date. When the sum holds both missed and due occurrences, the word beside the amount is "due", not "missed", because part of it is not missed. The date line says how many are missed. If the same bill has further occurrences on or before the horizon, the card says so with their dates, because Left to pay includes them.
   - **"Coming up"** holds every other active bill's first unpaid occurrence, however far off. The amount is that one occurrence. Further dates on or before the horizon are stated on the card.
   - **"Paid in {month}"** holds one card per schedule with a payment or receipt this month. The amount is the sum of the real rows, with the count when more than one, and the latest date. Out cards add up to the Paid figure exactly. Money received shows with "Received" and is not in the figure. A bill may also be in "Needs you" or "Coming up".
   - A card for an ended, paused or deleted bill says which, and offers no Mark Paid.
   - A Move bill has the word for its side of the bill's own account (paid when money leaves it, received when money arrives). It is never called income.

8. **Words.**
   - **Missed** means no linked payment is recorded for a past date. It does not mean the money was not paid, and no copy says a fee or penalty applies.
   - Never "spending", "spent" or "expenses" for any of these figures. A card payment, loan principal and savings are cash leaving, not spending (classification.md).
   - Never present Still coming in minus Left to pay, or call either one what is "available" or "safe".
   - A linked payment clears every occurrence whose paid window start is on or before its date (rule 2.1), on manual and auto-posting bills alike. A payment dated today therefore clears every missed date. On a manual bill, a payment dated on or after the stored date's paid window start also drops every other date before today (rule 2.2), including dates later than the payment. On an auto-posting bill, or with a payment dated before that window, later missed dates can stay unpaid. Copy that says one payment clears all of them must say it is dated today.

### Core changes this needs

- `upcoming` skips the stored date when paid but still synthesises earlier-than-today dates after it (`crates/veritas-ffi/src/bills.rs:700-716`). It must apply rule 2.
- `UpcomingBill` carries one midpoint amount. It needs both ends of a range.
- `is_income` becomes the rule 3 direction.
- There is no paid-this-month list. `last_paid` returns only the latest row and reads only the bill's account (`crates/veritas-rules/src/posting.rs:538`), so it cannot be used for rule 6.

### Worked examples (amounts in cents; today = Thursday 2026-12-24 unless said, horizon 2026-12-31)

Checking, Savings and Visa are on-budget. Brokerage and Car Loan are off-budget.

1. **Mixed amounts.**

   | Bill | Amount | Next date | Counts |
   |---|---|---|---|
   | Electric | About -9000 | Dec 22, unpaid | Left: 9000, about |
   | Water | Between -4000 and -6000 | Dec 28 | Left: 4000 to 6000 |
   | Visa payment | Exact -41200, transfer from Checking | Dec 24 | Left: 41200 |
   | Gym | no amount | Dec 29 | Left: count 1 |
   | Rent | Exact -165000 | 2027-01-01 | beyond the horizon |
   | Paycheck | Between 240000 and 260000 | Dec 31 | Still coming in |

   Left to pay = **about 54200 to 56200, plus 1 with no amount** (9000 + 4000 + 41200, and 9000 + 6000 + 41200). Still coming in = **240000 to 260000**. Nothing is netted.
2. **Horizon crosses the month.** Today Monday 2026-12-28: the horizon is 2027-01-04. Rent (165000, Jan 1, unpaid) is in Left to pay. Paid in December is unchanged by it.
3. **Weekly, three missed.** Cleaner, exact -8000, weekly on Thursdays, manual, date condition `isapprox`, next date Dec 3, no linked rows. Missed Dec 3, 10, 17, due Dec 24, upcoming Dec 31. Left to pay takes **40000**. The one Needs-you card shows **32000**, "3 missed" since Dec 3, due today, and says Dec 31 follows.
4. **One payment after example 3.** Mark Paid 8000 dated Dec 24. Dec 3 to 24 are no longer unpaid: the stored date is paid, the older dates are before today, and Dec 24 is inside the window. Dec 31 (window starts Dec 29) stays. Left to pay takes **8000**, Paid in December takes **8000**. It is the same before and after the daily run moves the next date to Dec 24.
5. **Auto-post not yet posted.** Internet, auto-post, exact -6000, next Dec 24, nothing posted: Left to pay takes **6000**. After it posts, Left to pay loses 6000 and Paid gains 6000. An auto-post bill with next date Dec 10 (paid) and unpaid Dec 17 still counts Dec 17 as missed, because Actual will post it.
6. **Paid in December.**

   | Linked rows | Counts |
   |---|---|
   | Rent, Checking -165000, Dec 1 | 165000 |
   | Insurance (ended), Checking -12000, Dec 5 | 12000 |
   | Streaming (deleted), Visa -1599, Dec 8 | 1599 |
   | Split parent Checking -90000, children -70000 and -20000, Dec 10 | 90000 |
   | Visa payment, Checking -41200 and Visa +41200, Dec 15 | 41200 |
   | Paycheck, Checking +251240, Dec 18 | not paid |
   | Water, Checking -5200, Nov 30 | not December |

   Paid in December = **309799**. The paycheck card reads "Received" 251240.
7. **Paused and ended.** A paused bill with a Dec 1 date and no payment is in no lane and adds nothing to Left to pay. Its payments made earlier in December still count in Paid.
8. **The same move from the receiving side.** A schedule on Savings, +50000, payee transfer:Checking, due Dec 30: Out, Left to pay takes **50000**, Still coming in takes 0. Posted, its two rows count once in Paid: 50000.
9. **Loan payment.** Checking to Car Loan, -35000: Left to pay takes **35000** in full. Interest and principal are not separated here, and none of it is called spending.
10. **Drawdown.** A schedule on Checking, +100000, payee transfer:Brokerage, no category: Move, in neither figure. With an `income` category: In, Still coming in takes 100000.
11. **Missed income is not netted or promised.** Paycheck 240000 to 260000, missed Dec 18, next after it Dec 31. Still coming in = **240000 to 260000** with `missed_income_count` 1.
12. **Twice in a month.** Cleaner rows -8000 (Dec 3) and -8500 (Dec 17): one Paid card, **16500**, 2 payments, last Dec 17.
13. **Only no-amount.** One Out bill with no amount due Dec 29 and nothing else: Left to pay shows "1 with no amount", not 0.00.
14. **Off-budget, not a transfer.** Interest on Car Loan, exact -800, next Dec 28: Move, Left to pay takes 0. Posted on Car Loan dated Dec 28: Paid in December takes 0 and there is no paid card. The same holds for +50000 on Brokerage.
15. **Missed and due together.** Example 3's card reads 32000 "due", "3 missed since Dec 3, plus today's".
16. **A payment dated before today.** Example 3 with Mark Paid 8000 dated Dec 10, a manual bill: the stored date (Dec 3) is paid, so Dec 10 and 17 are dropped with it (rule 2.2). Dec 24's window starts Dec 22, so it is due. One Needs-you card of **8000**, due today, with Dec 31 following. Left to pay takes **16000** and Paid in December takes **8000**.

### Snapshot direction

The AI snapshot's bill `direction` follows the sign of the scheduled amount (snapshot.md SNAP-4.3), not rule 3.

### Product questions for Ryan

Both are decided (Ryan, 2026-12-25).

1. **One payment clears older missed dates.** This is Actual's behaviour for manual bills (example 4), and BL-6 follows it. Should the Mark Paid popover say so? **Decided yes.** One line when one payment clears more than one date: "A payment dated today clears all 3 missed dates.", and "A payment dated today clears both dates." when one date is missed and today's is due too. Rule 8 is why it says "dated today".
2. **A missed paycheck.** Left out of Still coming in and counted separately (rule 4). The other option is to add it to the sum, which overstates money if it was typed in by hand and never linked. **Decided: left out, with no caption.** The paycheck's card in Needs you is enough.
