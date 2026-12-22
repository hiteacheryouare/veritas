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
   1. Drop income bills (the schedule's amount is a deposit). A reminder is for money going out.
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
13. **Forecast and the counted-twice notice.** The bill is an income schedule that feeds Wages (FC-2 and FC-1). Wages takes the bill's occurrences, and its history baseline is built from the rows **not linked to the bill** only (FC-1, monthly series). A budget with no hand-typed Wages deposits has no baseline there, so nothing is counted twice. A row the person types by hand instead of using Received (Mark Received) is not linked, becomes a baseline next to the bill's occurrence, and is counted twice (FC-2, double counting).
    - **Where and when.** The notice shows on every active, not completed income bill (the schedule's amount is a deposit, R-BILL-5), wherever the bill is opened for viewing or editing, and on no other bill. The condition is a plain property of the bill, so the core adds no signal and the shell computes nothing. It is not limited to the onboarding bill, because every income bill is a known flow with the same double count. It does not wait for evidence, because the forecast's own double-count list (`possibleDoubleCounts`, FC-2) does not flag an income flow that feeds a category: it looks at spending bills and at income flows that feed no category (`crates/veritas-forecast/src/projection.rs`, `double_counts`). A warning that waits for that list would never show for Wages.
    - **Kind.** `Notice(.info, ...)`, not a warning: nothing is wrong. Never playful (design/system.md section 9). It can be dismissed for the session only. Nothing is stored, so it returns the next time the bill is opened.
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
