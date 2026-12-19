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
