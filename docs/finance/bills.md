# Bills (BL)

Veritas does not change what a bill is or when it recurs. Those follow Actual's schedules (forecasting.md FC-2). This file covers only what Veritas says about bills on its own screens.

## BL-1 Bill reminder banner (Fred, 2026-12-17)

### Definitions

- **Window.** 1, 3 or 7 days, from Settings › Celebrations & nudges › "Remind me about bills". Default 3. The setting itself defaults to on.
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
6. **What cannot be edited.** A part the editor cannot build, such as a repeating-date condition or split lines it cannot represent, is kept exactly as stored, never dropped or rewritten, and the row says: "Has settings Veritas can't edit. Kept in the export." A plain "set amount" already on the rule is one of the bill's own settings, not one of these: it is kept equal to the bill's amount and is not listed under Extra settings.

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
6. **The risk, in plain words.** Editing a template or formula changes the text Actual writes on every future matching transaction, and Veritas cannot show it. The editor says so beside the field: "Veritas does not run this. Actual does." Amounts are kept out of this edit for that reason.

### Worked example

A rule sets the amount with `=amount/3` and its notes change from "a" to "b". It saves, and the formula's text is byte for byte the same.

## BL-4 A bill's own dates (D1 fix rounds 6 and 7, 2026-12-18)

1. **The day the bill falls due: 1995-01-01 to 2099-12-31.** This is the date the schedule stores as its next date and the one Actual's schedule run and Veritas's daily run post: weekend moves, an end after a number of payments and an end date all apply, and once the bill has ended it is its last date. Actual's database refuses a date before 1995-01-01 (`schema-helpers.ts:25-31`), so an auto-post bill due before it fails Actual's schedule run on every sync, and Veritas's daily run would post a transaction with that date. A monthly bill from 1992 that ends after 5 payments falls due on 1992-05-15 and is refused. A monthly bill from 1995-01-01 that moves to the Friday before falls due on 1994-12-30 and is refused. Message: "This bill falls due on 1992-05-15. A bill must fall due from 1995-01-01 to 2099-12-31."
2. **One-time date and repeat end: 1995-01-01 to 2099-12-31.** Message, with the bill's date: "This bill's date is 1990-05-01. A bill's date must be from 1995-01-01 to 2099-12-31." or "This bill ends on 1990-06-15. A bill's end date must be from 1995-01-01 to 2099-12-31."
3. **Repeat start: up to 2099-12-31, with no lower bound.** A loan that started in 1992 is entered as it started, as long as it falls due from 1995 on (rule 1). Message: "This bill starts on 2100-01-01. A bill must start on or before 2099-12-31."
4. **The same bounds as rule dates.** Literal dates in a rule's conditions and in "set date", on a rule or in a bill's extra settings, keep to 1995-01-01 through 2099-12-31.
5. **Stored bills are left as they are.** The bounds apply when a bill is created or edited. The bill editor shows a stored date outside the bounds as stored, never moved into range, and saving names it in the message.

## BL-5 The onboarding paycheck bill (Fred, 2026-12-21; Ryan: "Use it")

Onboarding asks what a typical paycheck deposits and how often. The answer creates one recurring expected income bill (an Actual schedule) in the new budget. Veritas's own `paycheck.typical_deposit` setting is retired (rule 12). The core builds the bill; the shell only passes the answer.

### Definitions

- **The answer.** A deposit amount in minor units, above 0, and a cadence: `weekly`, `every_two_weeks`, `twice_monthly`, `monthly` or `varies`. The amount is **net take-home, the deposit the bank shows**, never gross.
- **Today.** The calendar date in the person's time zone when the budget is created.
- **Deposit account.** The first on-budget checking account the person kept on the Accounts step, in the order shown there. None if they kept no on-budget checking account.
- **Wages.** The starter income category named "Wages" (starter-categories.md SC-3 row 31, kind `income`).

### Rules

1. **When a bill is made.** Only when the amount is above 0, the cadence is not `varies`, and there is a deposit account (rules 2, 4 and 9). Otherwise nothing is created and nothing is stored. A bill is never made without an account, because a schedule with no account never posts (`reference/actual/packages/loot-core/src/server/schedules/app.ts:605-607`) and would sit in Upcoming with no way to be paid.
2. **Amount: About, positive.** `BillAmount::About { amount }` with the amount as typed, positive (income, R-BILL-5). It is About because a net deposit moves with overtime, benefits and tax changes, and an exact bill would stop matching the real deposit by one cent. About matches within 7.5% (`shared/schedules.ts` `isapprox`), and the forecast then uses the median of the deposits linked to the bill, falling back to the stated amount (FC-2). The forecast marks it estimated, and no screen calls it exact.
3. **Cadence to recurrence.** All with `end: Never` and `weekend: FridayBefore` (payroll pays the business day before a weekend), and `start` per rule 5:

   | Cadence | Frequency and pattern |
   |---|---|
   | `weekly` | `Weekly`, interval 1 |
   | `every_two_weeks` | `Weekly`, interval 2 |
   | `twice_monthly` | `Monthly`, interval 1, patterns day 15 and day -1 (last day of the month) |
   | `monthly` | `Monthly`, interval 1, pattern day -1 (last day of the month) |
   | `varies` | no bill (rule 4) |

   The twice-monthly days are the 15th and the last day because that is the common semi-monthly payroll. It is not the 1st and 15th. Both are a guess until the person sets their own dates (product question 1).
4. **"It varies" makes no bill.** A bill states a date, and a made-up date would put a made-up paycheck into the forecast. A varying income is learned from the deposits the person records (FC-1). Nothing is stored for it, and its amount, if typed, is not used.
5. **First date.** We do not ask for a payday, so the first date is a stated guess that cannot start in trouble.
   - `weekly`: `start` is Today plus 7 days. `every_two_weeks`: Today plus 14 days. If that falls on a Saturday or Sunday, it moves forward to the Monday.
   - `twice_monthly` and `monthly`: `start` is Today plus 1 day. Actual stores the first date on or after `start` that fits the pattern.
   - So the stored next date is never before Today: the bill is **never Missed** at creation (`getStatus`, `shared/schedules.ts:52`, mirrored by `status` in `crates/veritas-rules/src/schedule.rs`). A weekend move can land it on Today in one edge case, as when Today is a Friday and the 15th is the Saturday after, and then it reads Due, never Missed. Nothing posts either way (rule 7).
   - A guessed weekday or week can put the forecast's paychecks in the wrong month for a two-week cadence (26 or 27 payments in a year, and 2 or 3 in a month). The forecast says so through its range (FC-4), and the bill's date is editable like any bill's. The BL-4 bounds always hold here.
6. **Envelope: Wages.** The bill's category is Wages. The category matters: Actual's To Budget counts income-category rows only, so a posted paycheck in no category would not become money to assign. If the budget has no category named Wages (deleted or renamed before this step), use the first live `income`-kind category, never "Starting Balances", and if there is none, no bill. The core looks the category up. The shell passes no id.
7. **`auto_post` is false.** The bill waits in Upcoming for Paid. An auto-post would put a paycheck in the register that the person has not received, and that inflates To Budget with money that is not in the bank. Income is never posted on a guess.
8. **To Budget.** A bill that has not posted does not touch To Budget. Actual's `to-budget` is computed from `available-funds`, which is built from posted income-category transactions and budget cells (`server/budget/envelope.ts:114-122` and `:193-200`). No schedule is read. The bill changes To Budget only when the person marks it Paid, and then by the amount of the row posted, the About amount as stated.
   - **What onboarding may show.** A plain line such as "Paycheck: about $2,400.00 every two weeks" with the next date, marked as expected. The figure is the person's own, read back from the bill.
   - **What it may not show.** It must not be added to To Budget, shown next to it as a total, or described as "To Budget fills with your paycheck". The $2,400 on layouts.md's lesson row is the lesson's sample, not the person's answer. In the real budget, To Budget at the Assign step is Actual's number from posted rows. After the Accounts step that is the sum of the starting balances (CLS-12) and nothing from the bill.
9. **Blank, zero, negative or a range.**
   - **Blank:** no bill, nothing stored. The question stays optional.
   - **Zero or negative, or text that is not a number:** refused with "Enter one amount more than zero." The core's evaluator runs the text first.
   - **A range:** onboarding takes **one figure**. "2000-2400" is arithmetic to the evaluator and gives -400, which is refused by the rule above. Do not read it as a range. "about 2,200" is not a number and is refused. A person with a range types a typical figure now and sets Between later in the bill's editor, because an About amount already admits it varies.
10. **Payee and name.** The bill's name is "Paycheck" (final wording from the content writer). It has **no payee**: onboarding does not create a "Paycheck" payee, because a made-up payee would sit in the payee list, in imports and in rules forever, and an employer is the right payee once the person knows what their bank calls it. Actual refuses two schedules with the same name (`server/schedules/app.ts:295-301` and `:367-370`).
11. **Create once.** Creation is one command inside the budget's creation, not a later step. If a bill named "Paycheck" already exists (a budget replayed, imported or restored), nothing is created and the existing bill is left alone. Back never goes behind budget creation, so the person cannot make a second one.
12. **The setting is retired.** Veritas stops writing `paycheck.typical_deposit`. The bill is the one record, so editing the bill in Bills cannot disagree with a second copy. Nothing reads the setting (to-budget.md TB-12.8), and pre-alpha has no upgrade path for Veritas's own settings, so the writer, reader and `Command.setTypicalDeposit` can be deleted. If they are kept for a release, the core must write only the bill.
13. **Forecast.** The bill is an income schedule that feeds Wages (FC-2 and FC-1), so Wages gets no history baseline and takes the bill's occurrences instead. A row the person types by hand instead of using Paid is not linked and is counted twice (FC-2, double counting). Say so wherever the bill is shown.
14. **What a Paid row is.** Paid posts one row of the About amount, net, in Wages, uncleared, to the deposit account. It carries no withholding children. It is **not** the gross-with-splits paycheck of CLS-10, so it carries `w2_income` at the net figure and the withholding categories get nothing. It is right for cash and To Budget (money that arrived is money to assign) and it understates wages and taxes withheld for tax reports. This is a known limit and product question 2.
15. **Logic lives in the core.** One core function takes the answer and the account list and returns the `BillDraft` (or none). It does the cadence mapping, the dates, the category lookup and the amount check, and every number on screen is read back from the bill. The shell passes the typed text, the cadence id and Today.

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
11. **To Budget with the bill.** The person keeps Main with a 150000 starting balance. To Budget is 150000 before and after the bill is created. After Paid posts 240000 in Wages, To Budget is 390000.
12. **Category fallback.** Wages deleted, "Side Gig" is the first live income-kind category: the bill uses it. No live income-kind category: no bill.
13. **Replay.** A bill named "Paycheck" already exists: a second creation does nothing and returns no error.

### Product questions for Ryan

1. **Ask for the next payday?** Recommendation: yes, one optional date field under the cadence. It replaces the guess in rule 5, fixes the week for a two-week cadence, and sets the day for monthly. Without it we are guessing, and the forecast's range carries the doubt.
2. **Should Paid on this bill open the gross-with-splits paycheck flow?** Recommendation: yes, later. The bill carries the net deposit and CLS-10 wants gross wages with withholding. Until then rule 14 stands and tax views must not present that wages figure as gross. This is a screen change, not a money rule, and nothing here blocks onboarding.
