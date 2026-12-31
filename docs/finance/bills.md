# Bills (BL)

Veritas does not change what a bill is or when it recurs. Those follow Actual's schedules (forecasting.md FC-2). This file covers only what Veritas says about bills on its own screens. BL-7 says which schedules are bills, paychecks or scheduled transactions. Where BL-1 to BL-6 say "bill" they mean any schedule, unless BL-7 changes them.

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
- When one of the counted rows is a scheduled transaction, the noun is "payment" (BL-7 rule 17). Every other bill is "due by" the window end, missed ones included, because a missed bill is also due by that date. The clause is true for overdue and upcoming bills alike.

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
2. **An extra may not restate an own slot.** Refused: payee is, account is, amount is / isapprox / isbetween (without inflow or outflow), date is / isapprox, and a plain "set category" on the transaction. The category message is "Set the bill's envelope with the bill's own field." Each own slot has one place to be edited, so the rule can never hold two answers (one classification, in one place).
3. **Extra amount conditions are allowed.** An extra amount condition (greater than, at least, less than, at most, or inflow / outflow is) only narrows which transactions Actual links to the bill. The bill's scheduled amount, its forecasts (FC-2) and its reminders (BL-1) always come from the bill's own amount, never from an extra condition. Veritas does not refuse it, because the rule is Actual's and the result is Actual's.
4. **Warn when it can never match.** If the extra amount condition and the bill's own amount (exact for "is", the range for "about" and "between") share no value, or an inflow / outflow condition disagrees with the sign of the bill's own amount, the editor shows a warning and still saves: "No payment can match both the bill's amount and this condition, so Actual won't link payments to this bill." The test uses integer cents only. There is no warning when the rule's conditions join with "or", because there an extra condition widens the match instead of narrowing it.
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

An action whose `options.template` (Handlebars) or `options.formula` (HyperFormula) holds text is editable as text. Veritas does not run it: the rule's row reads "Runs only in Actual", and Actual runs it.

1. **Text only.** Veritas stores the typed text exactly as typed. It does not trim inside it, reformat it or convert any number in it. It rejects empty text, text containing a control character, and, for a template, text Actual could not load. A new or edited template or formula is saved only on notes, imported payee, payee name or a split line's notes. Actual drops the whole rule when it can't load a template (`docs/actual-format.md`, R-RULE-3 row; D1, 2026-12-17). One that fills an amount, a split line's amount, a date, cleared or reconciled is kept exactly as stored and edited in Actual: Actual stores a template's amount unrounded and its database refuses a fraction, a formula's amount can be text that reads as Infinity, which the database can't hold, and a date before 1995 is refused, so the add fails for every row the rule matches (D1 fix round 4, 2026-12-18).
2. **No result is ever shown.** Veritas shows no preview, sample amount, "would set" figure or total for a template or formula, on any screen or in any summary. Any amount on screen is a stored amount.
3. **The whole rule is skipped.** When Veritas applies rules to transactions itself, a rule with a template or formula action is skipped entirely, never run for its other actions only. A half-applied rule would leave a transaction that neither Veritas nor Actual would have produced.
4. **A formula that sets an amount, a split amount or a date** is kept as stored and edited in Actual (rule 1). When Veritas leaves it alone, the usual split reconciliation applies to the transactions once Actual has written them, and a split that does not add up is reported as it always is.
5. **No creating.** Veritas edits existing templates and formulas and does not offer to create new ones (decided 2026-12-17).
6. **The risk, in plain words.** Editing a template or formula changes the text Actual writes on every future matching transaction, and Veritas cannot show it. The editor says so beside the field: "We don't run rules with templates or formulas. Actual does, on transactions you add or import there." Amounts are kept out of this edit for that reason.

### Worked example

A rule sets the amount with `=amount/3` and its notes change from "a" to "b". It saves, and the formula's text is byte for byte the same.

## BL-4 A bill's own dates (D1 fix rounds 6 and 7, 2026-12-18)

1. **The day the bill falls due: 1995-01-01 to 2099-12-31.** This is the date the schedule stores as its next date and the one Actual's schedule run and Veritas's daily run post: weekend moves, an end after a number of payments and an end date all apply, and once the bill has ended it is its last date. Actual's database refuses a date before 1995-01-01 (`schema-helpers.ts:25-31`), so an auto-post bill due before it fails Actual's schedule run on every sync, and Veritas's daily run would post a transaction with that date. A monthly bill from 1992 that ends after 5 payments falls due on 1992-05-15 and is refused. A monthly bill from 1995-01-01 that moves to the Friday before falls due on 1994-12-30 and is refused. Message: "This bill would fall due on May 15, 1992, and a bill's dates have to be from Jan 1, 1995 to Dec 31, 2099."
2. **One-time date and repeat end: 1995-01-01 to 2099-12-31.** Messages: "Choose a date from Jan 1, 1995 to Dec 31, 2099." and "Choose an end date from Jan 1, 1995 to Dec 31, 2099."
3. **Repeat start: up to 2099-12-31, with no lower bound.** A loan that started in 1992 is entered as it started, as long as it falls due from 1995 on (rule 1). Message: "Choose a start date on or before Dec 31, 2099."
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
13. **Forecast and the counted-twice notice.** The bill is an income schedule that feeds Wages (FC-2 and FC-1). While the forecast can read the bill, Wages takes the bill's occurrences and gets no history baseline (FC-1: an income category fed by an income schedule is not baselined), so deposits are not counted once from history and again from the bill. A row the person adds by hand runs the rules, the bill's own rule included (`crates/veritas-session/src/transactions.rs:227`, `crates/veritas-rules/src/trigger.rs:239-241`), so one that matches the bill's conditions (payee, account, date within 2 days, amount: exact, within 7.5% for About, inside a Between range) is linked and counted once. Actual does the same (`reference/actual/packages/desktop-client/src/components/transactions/TransactionList.tsx:275`). One that doesn't match is not linked: it is in the account's balance while the bill's occurrence is still expected, so it is counted twice (FC-2, double counting) (corrected 2026-12-25, 2026-12-26). The forecast reads the bill's stored next date and does not look for linked rows, so even a linked deposit is counted twice until that date moves on.
    - **Where and when.** The notice shows on every active, not completed income bill (the schedule's amount is a deposit, R-BILL-5), wherever the bill is opened for viewing or editing, and on no other bill. The condition is a plain property of the bill, so the core adds no signal and the shell computes nothing. It is not limited to the onboarding bill, because every income bill is a known flow with the same double count. It does not wait for evidence, because the forecast's own double-count list (`possibleDoubleCounts`, FC-2) does not flag an income flow that feeds a category: it looks at spending bills and at income flows that feed no category (`crates/veritas-forecast/src/projection.rs`, `double_counts`). A warning that waits for that list would never show for Wages.
    - **Kind.** `Notice(.info, ...)`, not a warning: nothing is wrong. Never playful (design/system.md section 9). It can be dismissed for the session only. Nothing is stored, so it returns the next time the bill is opened.
    - **Words.** The strings live in `BillWords` and belong to the content writer (2026-12-26). This rule fixes what each notice must and must not tell the person, not its words.
    - **Which notice.** The core reports two things from the saved bill, and the app picks from the pair. One is whether it is set to post itself (`posts_transaction`). The other is its account: **open** (live and not closed), **not chosen** (the rule names none), **deleted** (deleted or missing from the budget) or **closed**.

      | Case | Set to post itself | Account | Posts itself | Forecast | Mark Received, Post Today and Post for |
      |---|---|---|---|---|---|
      | A | no | open | no | expects it | accepted |
      | B | yes | open | yes | expects it | accepted |
      | C | either | not chosen | no | leaves it out | refused |
      | D | no | deleted or closed | no | expects it | refused |
      | E | yes | deleted or closed | no | expects it | refused |

    - **A.** Must say: mark it Received when the money arrives, and a deposit typed in by hand is counted twice in the forecast unless its payee, account, date and amount match this bill's. Must not offer or suggest auto-post: income is never posted on a guess (rule 7).
    - **B** (Auto-posting, BL-6). Must say: Veritas adds the deposit itself on its date, at the scheduled amount, so the person should not type it in as well, which would put a second deposit in the register. If the bank's amount differs, they correct the added transaction. Must not tell them to mark it Received, or call an About or Between amount exact.
    - **C.** Must say: the bill has no account and needs one, the forecast leaves it out until then, and until then we can't add it or record it as received. Must not say the forecast expects it or that a typed deposit counts twice, that we will add it, or to mark it Received. Nor that the forecast expects no pay at all: unlinked Wages deposits can still give Wages a history baseline.
    - **D.** Must say: the bill has no open account, choosing one fixes that, the forecast still expects the deposit, and one typed into another account is counted on top of it until the bill uses that account. May say we can't add it or record it as received until it has an open account (BL-6 rule 11). Must not say we add it or will add it, mention automatic posting, or tell them to mark it Received or use Post Today before an open account is chosen. Must not say a deposit can't be typed into the register.
    - **E.** Everything in D except the ban on automatic posting, and must say: we won't add it while the account isn't open. That covers automatic posting, Mark Received, Post Today and Post for. Must not say or imply that only the automatic posting stops, or that they can still add it from the bill.
    - **The other side of a transfer.** The case is picked from the bill's own account. When that account is open and the other account of a transfer bill is closed, deleted or missing, none of A and B applies, whether or not the bill is set to post itself, and the core says so. The notice must say: we won't add it while the other account is closed or deleted, which covers automatic posting, Mark Received, Post Today and Post for, and choosing another or ending the bill fixes it (BL-6 rule 11). It must not say we add it, or tell them to mark it Received.
    - **Why the forecast differs.** FC-2 cannot read a schedule with no account, so it projects none of it. It does not check whether a named account is still open, so it projects a bill on a closed or deleted one.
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
- **Paid window start.** The occurrence date, or 2 days earlier when the date condition is not `is` and `posts_transaction` is not set, whatever the accounts (`reference/actual/packages/loot-core/src/shared/schedules.ts:90-102`).
- **Auto-posting.** `posts_transaction` is set, the bill's own account is live and open, and, for a transfer bill, so is the other account, read from the schedule's own payee. A bill on a closed account does not post: Actual's service skips it (`server/schedules/app.ts:687-695`). A transfer whose other account is closed or deleted does not post either (rule 11, which departs from Actual). Reading the schedule's own payee is a known limit: a rule that changes the payee out of or into such an account changes what posts (rule 11) but not this label.
- **Direction.** Exactly one of **Out**, **In** or **Move** (rule 3).
- **Amounts.** Integer minor units. Figures and card amounts are magnitudes (positive). Sums use checked addition and fail with `Overflow`. Nothing is divided or rounded.

### Rules

1. **Horizon.** With today 2026-12-24, both candidates are 2026-12-31. With today 2026-12-28, today + 7 is 2027-01-04 and that is the horizon. `Paid in {month}` stays December.

2. **Which occurrences are unpaid.** Only active schedules have any. An occurrence is unpaid when all of these hold:
   1. No linked row of this schedule is dated on or after its paid window start. Actual has no upper bound (`shared/schedules.ts:165-177`), so one payment can cover several past dates.
   2. It is not dated before today while the stored `next_date` is paid (rule 2.1 fails for it) and the daily run does not step the bill by date. It steps one that has `posts_transaction` set and its own account live and open, whatever a transfer's other account is. Actual's daily run moves such a bill to its next date **from today** and drops the older dates (`server/schedules/app.ts:802-806`). A stepped bill moves one date at a time and each unpaid date is posted, so its past dates stay counted. Where rule 11 refuses the post, the run stops at that date and the past dates still stay counted.

   A date with its own record (a part paid, a changed amount) is judged by loans.md LN-5, not by rule 2.1 or 2.2.

   A row the bill's rule links, or one linked by an edit, while two or more dates wait, is counted by amount, oldest first (loans.md LN-5.10). It gets a payment record and clears only what it covers, so rule 2.1's several past dates for one payment no longer happens to it.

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
   - **"Paid in {month}"** holds one card per schedule with a payment or receipt this month. Its title follows the cards it holds on that page: only paid cards, "Paid in {month}"; paid and received cards, a title that says both paid and received; only received cards, a title that says received and not paid. The words belong to the content writer. The figure above keeps the label "Paid in {month}" and stays money out only. The amount is the sum of the real rows, with the count when more than one, and the latest date. Out cards plus the scheduled part add up to the Paid figure exactly (BL-7 rule 11). Money received shows with "Received" and is not in the figure. A bill may also be in "Needs you" or "Coming up".
   - A card for an ended, paused or deleted bill says which, and offers no Mark Paid.
   - A Move bill has the word for its side of the bill's own account (paid when money leaves it, received when money arrives). It is never called income.

8. **Words.**
   - **Missed** means no linked payment is recorded for a past date. It does not mean the money was not paid, and no copy says a fee or penalty applies.
   - Never "spending", "spent" or "expenses" for any of these figures. A card payment, loan principal and savings are cash leaving, not spending (classification.md).
   - Never present Still coming in minus Left to pay, or call either one what is "available" or "safe".
   - A linked row with no payment record (made in Actual, linked before loans.md LN-5.10, or written while only one date waited) clears every occurrence without its own record whose paid window start is on or before its date (rule 2.1), on every bill alike. Such a row made in Actual and dated today therefore clears every missed date; one typed or imported here with several dates waiting does not (LN-5.10). On a bill the daily run does not step (rule 2.2), a payment dated on or after the stored date's paid window start also drops every other date before today (rule 2.2), including dates later than the payment. On a stepped bill, or with a payment dated before that window, later missed dates can stay unpaid. Mark Paid, Mark Received, Post Today and Post for pay by amount instead (loans.md LN-5.4): they clear no date they put no money on, and no copy says one payment clears every missed date.

9. **Last paid or received.** The "last paid", "last received" or "last posted" date and amount of a schedule (BL-7 rule 15) come from its latest matching linked row. For a row that is not a transfer, matching means its sign is the sign of the schedule's scheduled amount `a`: negative when `a <= 0` or there is no amount, positive when `a > 0`. A row of the other sign (a refund on a bill, a reversal on a paycheck) is never the last payment or deposit. If the schedule can't be read, negative rows match; with no negative row, positive rows do. A zero row never matches. A transfer pair is read from its outflow leg as in rule 6.3, whatever `a`'s sign, and a split counts as in rule 6.2.
   - Whether an item is finished, and whether it has ever posted, still looks at every linked row. With linked rows but no matching one, the line says how the item finished and states no date or amount. It never says "never posted".
   - Example: a gym bill has -4500 dated Oct 5 and a linked refund of +1200 dated Oct 20, and is then ended. It says last paid **4500** on **Oct 5**, never 1200 on Oct 20.

10. **A post pays the date on the card, once** (Fred, 2026-12-26). Post Today, Post for {date} and Mark Paid (Mark Received) send `occurrence`: the date the card shows, which is the schedule's first unpaid date (rule 2).
    - **Refused, writing nothing** (no row, no payee, no next date), when `occurrence` is not the first unpaid date at that moment, or what remains on it is not what the card showed, or the schedule has none. The message must say nothing was added and that this date is no longer waiting. It must not claim the date was paid, because a skip or an edit moves it too. Posting a bill with no account, or a deleted one, is also refused, never a silent no-op. So is posting into a closed account, or a transfer to a deleted one (rule 11).
    - **The post acts on `occurrence`**, wherever Actual's logic reads the stored next date. The two differ while a paid date waits for the daily run. If `occurrence` is after today, the next date moves to the date after `occurrence`, or the schedule completes when none follows. If `occurrence` is today or earlier and the row is dated before its paid window start, the same happens, for the last date of a repeat too. Otherwise the row covers it and nothing moves. The row's date here is the date it is written with: one of the person's own rules can move the date Post Today or Post for gave it, while Mark Paid's typed date wins over rules. When the date is left part paid, or another date dated today or earlier is waiting or was paid by the same row, the next date moves at once (loans.md LN-5.3).
    - **Row date.** Post Today: today. Post for {date}: `occurrence`. Mark Paid: the typed date.
    - **So a post that pays `occurrence` in full leaves it no longer unpaid**, and a repeated click is refused. After a part kept still due, the same date is still first, and the remaining the request carries refuses the repeat. Paying two dates ahead on one day still works: the card shows the next date, and that request names it.
    - **Post Today asks no question.** A row dated today, posted this way, pays what remains on the card's date and no other date.
    - **A second payment for the same date.** After a part kept still due, it is another Mark Paid (loans.md LN-5.4). After a date paid or closed, it is typed in the register. Don't mark it against the next date: that clears a date nobody has paid. A hand-typed row that no rule links is not in Paid in {month}.
    - **Differs from Actual**, whose Post transaction has no such check and always works from the next date, so it can post the same date again (`server/schedules/app.ts:596-636`). The rows and next dates Veritas writes are ones Actual can read and write itself.

    Example (cents, today = Thursday 2026-12-24). Phone, exact -6500, monthly on the 24th, manual, next date Dec 24, nothing linked.

    | Request | Result | Card then shows | Paid in December |
    |---|---|---|---|
    | Post Today, `occurrence` Dec 24 | one row -6500 dated Dec 24, next date stays Dec 24 | Jan 24 | 6500 |
    | The same request again | refused | Jan 24 | 6500 |
    | Post Today, `occurrence` Jan 24 | one row -6500 dated Dec 24, next date moves to Feb 24 | Feb 24 | 13000 |
    | The same request again | refused | Feb 24 | 13000 |

    With example 3's Cleaner, Post for Dec 3 writes -8000 dated Dec 3, with the schedule id, and the next date moves to Dec 10. Sending `occurrence` Dec 3 again is refused. Post Today with `occurrence` Dec 10 then writes -8000 dated Dec 24, without the id, without asking: Paid in December is **16000**, the next date is Dec 17, and Left to pay is **24000** (Dec 17, 24, 31).

11. **We never write a post into a closed account, or a transfer to a deleted one** (Fred, 2026-12-26). Ryan decided the three buttons on a closed account. The daily run and a deleted other account are Fred's ruling of the same day. Mark Paid (Mark Received), Post Today, Post for {date} and the daily run write nothing when the bill's own account is closed, or when the other side of a transfer they would write is closed, deleted or missing. (A deleted own account is rule 10.)
    - **Refused means nothing is written:** no row, no other leg, no payee, no next date, no completion and no undo step.
    - **The other side is read from the row that would be written,** after the person's own rules have run: the account named by its transfer payee. A rule that changes the payee away from that account lets the post through. A split line that transfers to such an account refuses the whole post.
    - **Why a deleted other account counts.** No second leg can be written, so the row is not a transfer. The money leaves one account and arrives nowhere, and net worth falls by the amount (classification.md C-13). Actual writes that one-sided row, because its payee view hides a transfer payee whose account is deleted (`server/aql/schema/index.ts:318-328`, `server/transactions/transfer.ts:12-22`).
    - **The message** tells the person to choose an open account or end the bill (the words belong to the content writer). The date stays unpaid, in Left to pay or Still coming in as rule 4 counts it.
    - **The daily run** skips the post and nothing else. It adds no row and no payee, and does not move the next date past an unpaid date or complete the schedule for it. It still moves on from a date a linked row has already paid. A skip is not a failed post: the day is still marked as run, as when the bill's own account is closed. The bill is not auto-posting (Definitions), so it does not say it posts itself, and once its date arrives it needs attention like any manual bill. Unlike a manual bill, its past unpaid dates are not dropped (rule 2.2).
    - **Fixing it** (Fred, 2026-12-28). A **fixing edit** replaces the other side of a transfer: the schedule's own payee stands for a closed, deleted or missing account, and the edit changes the payee. Replacing the bill's own closed or deleted account with an open one is a fixing edit too, under the same steps. Both cover one-time bills and repeats, and Ryan approved both (2026-12-28). Actual saves `posts_transaction` as sent and posts the past date at its next run.
      1. The next date resets from today, as a change of the bill's own account does (D65): the first scheduled date today or later, or, when there is none, the last scheduled date. Dates before the new next date are not posted and leave Left to pay or Still coming in. Actual resets only for the account or the date.
      2. When the new next date is before today and unpaid, the same save stores `posts_transaction` off, whatever the editor sent, in the same undo step. The date waits, unpaid, for Mark Paid (Mark Received). Without this the next daily run would post it late, and no one pressed for that row.
      3. Otherwise `posts_transaction` is saved as sent. A new next date of today still posts at the next daily run, and so does a repeat's later date when it arrives.
    - **The paid test** is `Ledger::unpaid(new next date)` (`crates/veritas-rules/src/ledger.rs`), on the budget as the save would leave it (new rule, new next date) with `posts_transaction` still on, as sent. A part-paid date is unpaid. Do not test with it off: the paid window then starts 2 days early, so a linked row dated a day or two before the date would read as paid, auto-post would stay on, and the daily run, whose window starts on the date, would post it again. Tested this way, such a bill is saved with auto-post off, its date then reads paid, and nothing is written.
    - **Turning "post automatically" on.** In the fixing edit itself, step 2 wins: it is saved off. In a later, separate save it is saved on. That is not a fixing edit, so the next date stays, and the next daily run posts the waiting date, dated that date, into the new account. The person asked for it. After Mark Paid there is nothing left to post.
    - **Other edits are unchanged.** An edit that replaces no shut account keeps D65 and `posts_transaction` as sent. Reopening the account instead lets the next run post every missed date, as Actual's catch-up does.
    - **Example of a fixing edit** (cents, today = Thursday 2026-12-24, horizon 2026-12-31). A transfer of -30000 from Checking to Old Savings, which is closed, set to post itself. The person changes the other account to open New Savings.

      | Scheduled | Saved next date and auto-post | Daily run on Dec 24 writes | Left to pay takes | Paid in December |
      |---|---|---|---|---|
      | Once, Dec 10 | Dec 10, **off** | nothing | 30000 | 0 |
      | Once, Dec 24 | Dec 24, on | -30000 Checking, +30000 New Savings | 0 | 30000 |
      | Monthly on the 28th, next date Oct 28 | Dec 28, on | nothing (it posts on Dec 28) | 30000 | 0 |
      | Monthly on the 10th, ending Dec 10, next date Oct 10 | Dec 10, **off** | nothing | 30000 | 0 |

      Left to pay took 30000, 30000, 90000 and 90000 before the edit. In the first row, Mark Paid 30000 dated Dec 24 then writes -30000 on Checking and +30000 on New Savings: Left to pay takes 0 and Paid in December takes **30000**. In the last row, Oct 10 and Nov 10 are behind the new next date and leave the list. If they were paid, they are typed in the register. A bill of -30000 on Old Checking, which is closed, moved to open Checking gives the same four rows, with -30000 on Checking alone.
    - **Not blocked:** undo, skip, edit, pause, end, resume, File As and delete.
    - **A payment made before the account closed** is typed in the register. It clears the date only if it is linked to the bill (BL-5 rule 13).
    - **Differs from Actual on purpose.** Actual's Post transaction stops only for a missing account, so it writes into a closed one (`server/schedules/app.ts:596-620`). Its daily run checks only the schedule's own account (`server/schedules/app.ts:687-695`), so it posts a transfer into a closed or deleted one. A closed account is one the person has said is finished, and a row nobody pressed for should not change its balance. The file format and the budget math don't change: a skip writes nothing to the budget, so an export carries the same schedule, rule and next date. Actual, opening that file, will post it.

    Example (cents, today = Thursday 2026-12-24, horizon 2026-12-31). Storage is exact -8900, monthly, next date Dec 28, on Old Checking, which is closed. Set aside is exact -25000, monthly, next date Dec 28, a transfer from Checking to Old Savings, which is closed.

    | Request or event | Result | Left to pay takes | Paid in December |
    |---|---|---|---|
    | Storage: Mark Paid, Post Today or Post for Dec 28 | refused, nothing written | 8900 | 0 |
    | Set aside, manual: the same three | refused, neither leg written | 25000 | 0 |
    | Set aside, set to post itself, daily run on Dec 28 | nothing written, next date stays Dec 28 | 25000 | 0 |
    | Set aside, with Old Savings deleted instead: the three buttons or the daily run | nothing written | 25000 | 0 |
    | Storage moved to open Checking, then Post Today | one row -8900 on Checking | 0 | 8900 |

    Each row takes its own bill alone. In the last row, Post Today on Dec 24 also moves the next date to Jan 28, because Dec 28 is after today (rule 10).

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
4. **One payment after example 3.** Mark Paid 8000 dated Dec 24 pays Dec 3 only (loans.md LN-5.4). The next date is Dec 10 and the row has no schedule id. Dec 10, 17, 24 and 31 stay: Left to pay takes **32000**, Paid in December takes **8000**. Mark Paid 32000 instead pays Dec 3 to 24: Left to pay **8000**, next date Dec 31, id kept. A row the bill's rule links, 8000 dated Dec 24, is counted the same way (loans.md LN-5.10): Dec 3 only, next date Dec 10, no schedule id, **32000** left. A linked row made in Actual, with no payment record, still clears Dec 3 to 24: **8000** left.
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
16. **A payment dated before today.** Example 3 with Mark Paid 8000 dated Dec 10: it pays Dec 3, the next date is Dec 10, and the row, inside Dec 10's window, has no schedule id. One Needs-you card of **24000** (2 missed, plus today's), with Dec 31 following. Left to pay takes **32000** and Paid in December takes **8000**.

### Snapshot direction

The AI snapshot's bill `direction` follows the sign of the scheduled amount (snapshot.md SNAP-4.3), not rule 3.

### Product questions for Ryan

Both are decided (Ryan, 2026-12-25).

1. **One payment clears older missed dates.** This is Actual's behaviour for manual bills (example 4), and BL-6 follows it. Should the Mark Paid popover say so? **Decided yes.** One line when one payment clears more than one date: "A payment dated today clears all 3 missed dates.", and "A payment dated today clears both dates." when one date is missed and today's is due too. Rule 8 is why it says "dated today". **Replaced** (loans.md LN-5.4): Mark Paid opens on the total and names the dates the amount pays. Actual's behavior still holds for linked rows with no payment record. **Replaced again** (Ryan, 2026-12-27, loans.md LN-5.10): a row the bill's own rule links counts by amount too.
2. **A missed paycheck.** Left out of Still coming in and counted separately (rule 4). The other option is to add it to the sum, which overstates money if it was typed in by hand and never linked. **Decided: left out, with no caption.** The paycheck's card in Needs you is enough.

## BL-7 Bills, paychecks and scheduled transactions (Fred, 2026-12-26, D93)

Actual keeps one list of schedules. Veritas files each one in one of three places. Filing decides where a card is listed and what it is called. **It never changes a figure, a transaction, To Budget, a report or the forecast.**

### Definitions

- **The glossary's words (AGENTS.md).** They are binding, and rules 1 and 4 apply them:
  - **Bill:** money you expect to leave your accounts on a repeat. A one-time payment is a scheduled transaction unless the person files it as a bill.
  - **Paycheck:** income you expect on a repeat. It is not a bill. One-time income is a scheduled transaction unless the person files it as a paycheck.
  - **Automation:** a rule, or a transaction scheduled for later. An Actual schedule becomes a bill, a paycheck or a scheduled transaction.
- **Filing.** Exactly one of `bill`, `paycheck` or `scheduled`. Bills and paychecks are on the Bills page. Scheduled transactions are on the Automations page.
- **Repeats.** The schedule's date is a recurrence. **One-time** means it is a single date (`is_one_time`). A schedule whose date can't be read counts as repeating, so it stays on the Bills page where someone will see it.
- **Default filing.** Worked out on every read from rule 1. Never stored.
- **Chosen filing.** The one a person picked (rule 4). Stored.

### Rules

1. **Default filing.** Direction is BL-6 rule 3's. The first match wins.

   | # | Direction | Repeats | Transfer | Default |
   |---|---|---|---|---|
   | 1 | any | one-time | either | `scheduled` |
   | 2 | In | repeats | either | `paycheck` |
   | 3 | Out | repeats | no | `bill` |
   | 4 | Out | repeats | yes, the receiver is a liability (ST-9.1): a card or loan payment | `bill` |
   | 5 | Out | repeats | yes, the receiver is an asset, missing or unknown: a move to savings | `scheduled` |
   | 6 | Move | repeats | either | `scheduled` |

   The receiver is the side of the transfer that isn't BL-6's payer, so a move written from either account is filed the same way.
2. **What does not decide filing.** Auto-post, the amount or its kind, the envelope, the payee, the name and the end condition. A subscription that posts itself is still a bill. A repeat that ends after one payment is still a repeat.
3. **The liability test is ST-9.1's, in full.** Its rule 3 reads the balance, so an account nobody has marked can change sides when its balance crosses zero: a paid-off loan with no loan details becomes an asset, and its payment is then filed as `scheduled`. No figure moves. Choosing the account's type (ST-11.4) or re-filing the schedule settles it.
4. **Re-filing.** A person can move any schedule to another place its direction allows.

   | Direction | Allowed |
   |---|---|
   | Out | `bill`, `scheduled` |
   | In | `paycheck`, `scheduled` |
   | Move | `bill`, `scheduled` |

   Money leaving is never a paycheck, and money arriving is never a bill. A Move filed as `bill` keeps BL-6 rule 7's words, and its card says its amount isn't in Left to pay.
5. **What re-filing writes.** One nullable Veritas field on the schedule, `filed_as`. One command, one undo step. Actual's schedule, its rule and its transactions are not touched, so the file reads the same in Actual. Choosing the default filing clears the field.
6. **A chosen filing that no longer fits.** If an edit changes the direction so that rule 4 doesn't allow the stored choice, the default applies. The stored choice is kept, and applies again if the direction changes back.
7. **Made in Veritas.** A schedule made from Bills, Paychecks or Automations is filed where it was made. The field is written only when that differs from the default. So a one-time bill added on the Bills page is stored as `bill`.
8. **Every schedule is in exactly one place.** The three lists together hold every schedule that is not deleted, once each. This includes read-only ones.

### What the three figures count

9. **The figures follow the cash, not the filing.** Left to pay, Paid and Still coming in keep BL-6 rules 4 to 6 exactly. **A one-time outgoing scheduled transaction counts in Left to pay**, and so does a repeating move to savings. That money leaves on its date whatever we call it, and leaving it out would understate what is about to go.
10. **Each figure says how much is scheduled.** The core returns, beside each figure, the part of it that is filed as `scheduled`: `{ low, high, about, no_amount_count, count }` for Left to pay and Still coming in, and an exact amount and count for Paid. `count` is occurrences for the first two and payments for Paid. The page shows this as one line, only when `count` is above 0, with a way to open Automations. Without it the cards on the page would not add up to the figure above them. `count` includes occurrences with no amount. For Left to pay and Still coming in the core also returns `no_amount_dates`: how many of those `count` occurrences have no amount. When it is above 0, the line says so with that number, because the line counts occurrences. The figure's own note stays per schedule (`no_amount_count`, BL-6 rule 5). A part where every occurrence has no amount says so, and never shows `0.00`.
    - Example: one item of 4800 and one other with no amount give `low` = `high` = 4800, `count` 2, `no_amount_dates` 1: "48.00 in 2 scheduled transactions, 1 with no amount".
    - Example: one item of 4800 and a weekly item with no amount and 3 dates give `count` 4, `no_amount_count` 1, `no_amount_dates` 3: "48.00 in 4 scheduled transactions, 3 with no amount". The figure above still says plus 1 with no amount.
11. **The identity.** For each figure, the part on Bills page cards due in range plus the scheduled part equals the figure, at both ends of a range. For Paid: the Out cards on the Bills page plus the scheduled part equals Paid in {month} exactly. This replaces BL-6 rule 7's "Out cards add up to the Paid figure".
12. **Never called bills or income together.** The figure's line says "scheduled transactions", never "other bills". An In item that is filed as `scheduled` is money coming in and not a paycheck.

### Where each item is listed

13. **Active items** use BL-6 rule 7's lanes on their own page. A missed or due scheduled transaction needs attention on Automations, and the Bills page's line (rule 10) says how many of its occurrences are missed.
14. **Paused items** are in the Paused lane of their own page. They count in no figure.
15. **Finished and ended items.**

    | Item | Listed under | Says |
    |---|---|---|
    | Bill that was ended, or whose repeat has run out | Bills, Ended | ended, and the last payment if there is one |
    | Paycheck that was ended or has run out | Paychecks, Ended | ended, and the last deposit if there is one |
    | One-time bill, chosen by the person, that is paid | Bills, Ended | paid, with its date and amount |
    | One-time paycheck, chosen by the person, that is received | Paychecks, Ended | received, with its date and amount |
    | Scheduled transaction with a linked row, one-time or run out | Automations, Finished | posted, with its date and amount |
    | Repeating scheduled transaction the person ended, with a linked row | Automations, Finished | ended, and the last payment with its date and amount |
    | Scheduled transaction ended with no linked row | Automations, Finished | ended, never posted |

    "Has a linked row" is BL-6's definition. A one-time item that Actual marks `completed` once its date has passed (`server/schedules/app.ts:807-812`) moves nowhere: it was already finished. An ended item can be re-filed.
16. **Deleted and unreadable schedules.** A deleted schedule is in no list, and its payments still count in Paid (BL-6 rule 6.1).
    - **The rule can be read** (deleted or not): rules 1, 4 and 6 file it.
    - **The rule can't be read** (the rule is missing, its conditions can't be parsed, or the schedule itself is no longer found), live or deleted: the linked rows file it. Take the schedule's payments and receipts from **every month**, exactly as BL-6 rule 6 reads them. A payment is one that counts in Paid. A receipt is one shown as Received. Rows that are on no paid card are ignored.
      1. At least one receipt and no payment: `scheduled`.
      2. Otherwise (payments only, both kinds, or neither): `bill`.
    - Both kinds is always `bill`, whatever their dates, amounts or number: it is something we pay that sent money back.
    - The filing is one answer per schedule, the same on every screen and month. A stored `filed_as` is not applied while the rule can't be read, and is kept. A live unreadable schedule allows only the filing this gives, and is listed on that filing's page. No figure changes.
    - Example: a deleted, unreadable schedule whose only linked row is +62000 is `scheduled`. Add a linked -5000 in any month and it is `bill`.

### Reminders (changes BL-1)

17. BL-1 still covers every Out occurrence, whatever its filing, because a missed payment matters more than its label. Only the noun changes: when any row counted in `N` is filed as `scheduled`, the second clause says "payment" or "payments" instead of "bill" or "bills". Example 4 of BL-1 with "New tires" one-time in place of Phone: `Rent is due Dec 18, and 1 other payment is due by Dec 19.`

### Worked examples (cents, today = Thursday 2026-12-24, horizon 2026-12-31)

Checking, Savings and Visa are on-budget. Brokerage and Car Loan are off-budget. Car Loan and Visa are liabilities by ST-9.1.

1. **Default filing.**

   | Schedule in Actual | Direction | Default |
   |---|---|---|
   | Rent -165000, monthly | Out | `bill` |
   | Streaming -1599, monthly, auto-post | Out | `bill` |
   | New tires -48000, once, auto-post | Out | `scheduled` |
   | Dentist -20000, once, no auto-post | Out | `scheduled` |
   | Visa payment -41200, monthly, to Visa | Out | `bill` |
   | Car loan -35000, monthly, to Car Loan | Out | `bill` |
   | Savings +5000 on Savings from Checking, weekly | Out | `scheduled` |
   | Paycheck +240000, every 2 weeks | In | `paycheck` |
   | Tax refund +62000, once | In | `scheduled` |
   | Brokerage to Checking +100000, monthly, no envelope | Move | `scheduled` |
   | The same, with an `income` envelope | In | `paycheck` |
   | Interest on Car Loan -800, monthly | Move | `scheduled` |

2. **A one-time item still counts.** Unpaid: Rent -165000 Dec 28 (`bill`), New tires -48000 Dec 30 (`scheduled`), the weekly 5000 to Savings on Dec 25 (`scheduled`), Paycheck +240000 Dec 31, Tax refund +62000 Dec 29. Left to pay = 165000 + 48000 + 5000 = **218000**, of which scheduled **53000**, count 2. Still coming in = 240000 + 62000 = **302000**, of which scheduled **62000**, count 1. Bills page cards due in range: Rent 165000. 165000 + 53000 = 218000.
3. **Re-file.** The person files New tires as a bill. Left to pay is still **218000**, its scheduled part is now **5000**, count 1, and the tires card is on the Bills page. Undo puts it back.
4. **After it posts.** New tires posts -48000 dated Dec 30. Left to pay loses 48000. Paid in December gains 48000, all of it scheduled unless re-filed. The item is on Automations under Finished: posted Dec 30, 48000.
5. **Refused.** Filing Rent as a paycheck is refused. Filing the paycheck as a bill is refused.
6. **Direction changes.** New tires is filed as `bill`, then its amount is edited to +48000. Direction is now In, `bill` is not allowed, and the default `scheduled` applies. Editing it back to -48000 makes it a bill again.
7. **Ended.** A gym bill ended in October, last paid Oct 5: Bills, Ended. A one-time transfer that posted in March: Automations, Finished. A one-time gift the person ended before its date: Automations, Finished, never posted. A weekly move of 5000 to Savings ended by hand on Nov 30, last moved Nov 27: Automations, Finished, ended, last 5000 on Nov 27. A one-time bonus of 80000 filed as a paycheck and received Nov 20: Paychecks, Ended, received 80000 on Nov 20.
8. **A paid-off loan with no details.** Car Loan has no stored kind and no loan fields, and its balance reaches 0. ST-9.1 now says asset, so its monthly payment is filed as `scheduled`. Left to pay is the same as the day before.

## BL-8 The bills calendar (Fred, 2026-12-26, D93)

One calendar month, one cell per day. It shows the same occurrences and payments BL-6 counts. The core returns them for a month and a `today`. The shell places them and adds nothing.

### Rules

1. **Two sources.** Unpaid occurrences come from BL-6 rule 2, for every date in the displayed month. Payments come from BL-6 rule 6, one entry per schedule, day and direction.
2. **What a day can hold.**

   | State | Which day | Amount | Counts in |
   |---|---|---|---|
   | Paid | the date of the payment | exact, from the rows | Paid |
   | Received | the date of the deposit | exact, from the rows | nothing (BL-6 rule 6.4) |
   | Missed | the date it was due, before today | as scheduled (BL-6 rule 5) | Left to pay when Out |
   | Due | today | as scheduled | Left to pay or Still coming in |
   | Upcoming | its date, after today | as scheduled | the same, when on or before the horizon |
   | Paused | each date it would have had, from today on | as scheduled | nothing |

   All three filings are shown, each named for what it is. A Move is shown and counts in no total. Weekend moves are applied, so an item sits on the day it really falls due.

   A Move's entry uses the same word as its card (BL-6 rule 7): the side of the schedule's own account. With a scheduled amount above 0 a due or upcoming entry reads as money expected, otherwise as money due. The core says which side it is, because the entry's amount is a magnitude. A drawdown of +100000 from Brokerage into Checking reads "expected" on both, and is still in no total.
3. **A paid item is on the day the money moved, not the day it was due.** Actual records which schedule a payment belongs to and not which date it was for, so we can't say which due date it covered. Showing it on a due date would be a guess. A covered due date shows nothing.
4. **A payment dated after today** is shown on its date as paid, because BL-6 rule 6.5 counts it. Its details say it is entered for a later date.
5. **Paused.** Dates come from the recurrence, on or after today and the stored next date. A paused item is never missed or due. Past dates are not drawn, because nothing records whether they were expected.
6. **Not shown.** Skipped dates (they no longer exist, BL-6 rule 2), dates of an ended or deleted schedule that have no payment, and a schedule with no next date.
7. **Past months** hold payments, deposits and dates still missed. **Future months** hold upcoming and paused dates. A date after the horizon is on the calendar and not in Left to pay, and the page's figure names its own end date.
8. **Day totals.** The core returns four per day: `to_pay` (unpaid Out), `paid`, `coming_in` (unpaid In dated today or later) and `received`. They are never netted, and there is no single day figure. They belong in the day's details. A cell itself shows no total. The details show `to_pay` and `coming_in` whenever they hold an amount or a no-amount item, and say how many have no amount (BL-6 rule 5). A total holding only no-amount items shows that count, never nothing and never `0.00`. A day with 4000 due and one item with no amount reads 40.00 plus 1 with no amount.
9. **Identities.** The sum of `paid` over the displayed month equals Paid in that month. The sum of `to_pay` over every day up to the horizon, earlier and later months included, equals Left to pay at both ends of the range. The sum of `coming_in` from today to the horizon equals Still coming in.
10. **Words.** BL-6 rule 8 applies: "missed" means we have no payment recorded for that date.
11. **Days outside the displayed month** are blank cells: no number, no entries, no totals. A grayed day with something due on it looked empty. Rule 9's identities take those days from their own months.

### Worked example (cents, today = Thursday 2026-12-24)

Rent exact -165000, paid Dec 1. Cleaner exact -8000, weekly on Thursdays, manual, next date Dec 3, nothing linked. Paycheck about +240000, received +251240 on Dec 18, next Dec 31. Gym exact -4500, paused, monthly on the 29th. New tires -48000, one-time, Dec 30.

| Day | Entries | Totals |
|---|---|---|
| Dec 1 | Rent, paid 165000 | `paid` 165000 |
| Dec 3, 10, 17 | Cleaner, missed 8000 each | `to_pay` 8000 each |
| Dec 18 | Paycheck, received 251240 | `received` 251240 |
| Dec 24 | Cleaner, due 8000 | `to_pay` 8000 |
| Dec 29 | Gym, paused 4500 | none |
| Dec 30 | New tires, upcoming 48000, scheduled transaction | `to_pay` 48000 |
| Dec 31 | Cleaner, upcoming 8000. Paycheck, upcoming about 240000 | `to_pay` 8000, `coming_in` 240000 |

Paid in December = **165000**. Left to pay = 5 * 8000 + 48000 = **88000**. Still coming in = **about 240000**. The 251240 is in neither.

**Paid early.** Mark the Cleaner paid, 8000 dated Dec 24. Dec 24 now reads paid 8000, and Dec 3, 10 and 17 are empty (BL-6 example 4). Left to pay = 8000 + 48000 = **56000**, Paid = **173000**.

## BL-9 The bill editor (Fred, 2026-12-30, amended 2026-12-31; Ryan approved the design)

The editor says who gets paid and which account pays. It changes what is shown, not what Actual stores. Direction is BL-6 rule 3's and filing is BL-7's.

### Definitions

- **Own account.** The schedule's `account`. **Other side.** Its payee.
- **Transfer.** The payee is another account's transfer payee. **Payer.** BL-6 rule 3's: the own account when the amount is 0 or less or there is none, otherwise the payee's account. **Receiver.** The other one.
- **Stored on the receiving side.** A transfer whose amount is above 0: the own account is the receiver.

### Rules

1. **The two rows.** The core says which pair applies and what fills it. Swift never works it out from a sign.

   | Shown in | Money | Rows |
   |---|---|---|
   | Bill | leaves the own account, or a transfer | **Pay** (the receiver or payee) / **From** (the payer or own account) |
   | Bill | arrives in the own account from a payee that isn't an account (only a Move can, BL-7.4) | **From** (payee) / **Into** (own account) |
   | Paycheck | arrives | **From** (payee, or the paying account) / **Into** (receiving account) |

   A bill or paycheck has no Direction. An account is shown by its name, with no arrow.
2. **Saving with nothing changed writes nothing different.** The stored condition text is kept, as today.
3. **Edits on a transfer.** Pay, From and Into name the two accounts whichever side the file keeps.
   - **Amount.** Keeps the stored sign. A schedule stored on the receiving side needs an amount above 0, because at 0 BL-6.3 reads the own account as the payer and the rows would swap. Refused: "Enter an amount above zero."
   - **The account that is the payee.** Write that account's transfer payee. The next date is not reset.
   - **The account that is the own account.** Write `account`. The next date resets, as Actual does (`server/schedules/app.ts:470-481`).
   - **An account that would leave the budget's side.** When `account` would move from an on-budget account to an off-budget one while the other side is on budget, the transfer is stored on the on-budget side instead, as rule 9 stores a new one: the amount's sign turns, the envelope is cleared and the next date resets. Checking → Savings (both on budget) with From changed to Brokerage writes `account` Savings, `payee` transfer:Brokerage, positive. A schedule already stored off budget stays where it is.
   - **Pay changed to someone who isn't an account,** on a receiving-side schedule. It cannot stay on that side: write `account` = From, `payee` = that payee, amount negated.
4. **Envelope row.** Shown only when the own account is on budget, or for a loan bill's principal (LN-2). When it is hidden, a stored category action is kept byte for byte. Reason: Actual posts the own account's side as stored (`app.ts:596-636`) and takes only notes, cleared and schedule from the rule for the other side (`server/transactions/transfer.ts:70-85`), so an envelope there never reaches the budget account's row. A transfer between two on-budget accounts has no envelope row either, whatever its type.
5. **New items.** A bill writes `account` = From, amount negative (From / Into bill: `account` = Into, positive). A paycheck writes `account` = Into, amount positive. A transfer follows rule 9's side rule.
6. **Type.** The control offers only what BL-7.4 allows for the direction. A bill or paycheck cannot change direction in the editor. To do that, file it as a scheduled transaction and use rule 7. A type the direction refuses is refused on Save. The type shown is the one stored: Save writes `filed_as` when the default would now be another.
7. **Scheduled transactions: "What happens".** Only they have it.

   | Choice | Rows | `account` | `payee` | amount | envelope |
   |---|---|---|---|---|---|
   | Pay someone | Pay / From | From | the payee | negative | envelope, optional |
   | Get paid | From / Into | Into | the payee | positive | envelope, optional |
   | Move money | From / To | rule 9 | the other account's transfer payee | rule 9 | rule 9 |

   **Which one an existing schedule shows:** a transfer is Move money, on whichever side it is stored. Otherwise an amount above 0 is Get paid, and anything else is Pay someone. Every envelope is listed except under Move money, where rule 9 says which. Move money with an account missing, or the same account twice, is refused: "Choose two different accounts." An unchanged Save is never refused for an account that is missing or deleted.
8. **Switching "What happens" on an existing schedule.**
   - **Pay someone ↔ Get paid.** Same account and payee, sign flipped. The envelope is cleared and asked for again, because one kind of envelope never fits the other. The next date is kept.
   - **Pay someone or Get paid → Move money.** The account already there stays (it is From after Pay someone, To after Get paid). The person picks the other. The payee becomes that account's transfer payee. The next date is kept, unless rule 9 moves the side, which also keeps it.
   - **Move money → Pay someone.** `account` = From, the person picks the payee, amount negative. **→ Get paid:** `account` = To, payee picked, amount positive.
   - **Next date.** A switch keeps it unless the account in the row that carries over is changed, or the date is. The row a switch empties is a new pick and resets nothing. Rewriting which side holds the same two accounts keeps the stored next date.
   - **Linked rows** are never rewritten. They stay linked. "Last paid" reads only rows going the schedule's new way (BL-6.9).
   - **Filing stays `scheduled`.** Save writes `filed_as = scheduled` when the default would now be bill or paycheck, so switching never moves a card to another page.
   - Cancel writes nothing. Save is one undo step.
9. **Side of a new or re-shaped transfer.** When exactly one of the two accounts is on budget, `account` is that one. Otherwise `account` is From. Amount is negative when `account` is From, positive when it is To. The envelope row shows only when exactly one side is on budget (rule 4; an income envelope only when the money arrives, and never from a loan, LN-17).

### Split Off the Interest (Ryan, 2026-12-30)

10. **When it is offered.** All of these hold:
    - Pay, From and What happens are as stored. The amount may have been edited, and rule 13 reads the edited one;
    - a live bill or scheduled transaction that is active (not ended, paused or completed) and whose settings we can show;
    - stored on the receiving side, with the own account a loan by LN-2's test (off budget, not an asset, not labelled credit card);
    - the loan is open and still owes something;
    - the paying account is on budget, open and not deleted;
    - no extra conditions, extra actions, templates or formulas, and no lines of its own.

    **Not offered** when the loan's rate is recorded as 0 and it takes no escrow, because there is nothing to split. A loan with **no rate is offered**: the interest can be typed from the statement (rule 13).
11. **What Save writes,** in one command and one undo step, "Split Off the Interest":

    | Field | Before | After |
    |---|---|---|
    | `account` | the loan | the paying account |
    | `payee` | the paying account's transfer payee | the loan's transfer payee |
    | amount | above 0 | the same figures negated. A range keeps the smaller amount first |
    | plain `set amount` action | follows the amount | follows the new amount |
    | category action | ignored by the budget | the principal envelope |
    | next date | stored | **unchanged**: no next-date reset is written |
    | name, date rule, auto-post, filing, icon | | unchanged |

    Changing the date in the same edit resets the next date as usual. Keeping it otherwise is a departure from the normal edit, where an account change resets it and can drop missed dates. Here the same two accounts and the same dates remain.
12. **What must be asked before Save.** The principal envelope, with LN-2's question when the envelope is not a debt paydown envelope (CLS-4.1). Without it Save writes nothing: the button stays enabled, and pressing it marks the row and says what is missing. The same for an unanswered LN-2 question. Nothing else is stored on a loan bill: **interest and escrow envelopes are not** (LN-3), so the editor has no row for them.
13. **What the form says before Save,** from the core:
    - the next payment's interest, escrow (when it is not 0) and principal, when the core can work them out;
    - when the next payment would not add itself (LN-3's wait cases, which include a first split payment with no earlier interest line to take an envelope from): "Mark Paid will ask for the interest the first time." Shown whether auto-post is on or off;
    - "Payments already recorded aren't split." (LN-2: the person must learn earlier payments stay as they were.)
14. **Past and future.** No transaction is rewritten. Linked rows keep their schedule on both sides, so paid dates stay paid, and dates with their own record (LN-5) keep it. From the next payment on, LN-3 applies. Actual has no split for a schedule: in Actual the exported bill posts the whole payment as one transfer into the principal envelope.
15. **Undo** restores the rule, the schedule and any envelope created in the step. There is no later Revert, and the editor does not move it back.

### Worked examples (cents, today = 2027-03-01, horizon 2027-03-31)

Checking is on budget. "Student loan" is off budget, a loan at 600 bps, owing 1482000. Schedule S: `account` Student loan, `payee` transfer:Checking, amount **+32000** exact, monthly on the 15th, entered by hand, next date 2027-01-15, nothing linked. It shows **Pay Student loan / From Checking**. Left to pay is Jan 15, Feb 15, Mar 15 = **96000**.

| # | Edit | Written | Next date |
|---|---|---|---|
| 1 | none, Save | nothing differs | 01-15 |
| 2 | amount 35000 | amount +35000 | 01-15 |
| 3 | amount 0 | refused | 01-15 |
| 4 | From → Joint checking | payee transfer:Joint checking, amount +32000 | 01-15 |
| 5 | Pay → Car loan | account Car loan, amount +32000 | resets to 03-15, Left to pay 32000 |
| 6 | Pay → "City Water" | account Checking, payee City Water, amount -32000 | resets to 03-15 |
| 7 | Split Off the Interest | account Checking, payee transfer:Student loan, amount -32000, category the principal envelope | **01-15**, Left to pay still **96000** |

After 7, Mark Paid for Jan 15: interest `round_half_up(1482000 x 600 / 120000)` = **7410**, principal 32000 - 7410 = **24590**, loan owes **1457410**. Without the split the same payment would have left it owing 1450000.

Scheduled transactions:

| # | Start | Switch | Result |
|---|---|---|---|
| 8 | Checking, "Hillside Roofing", -50000, House repairs | Get paid | account Checking, +50000, envelope asked again, next date kept |
| 9 | the same | Move money, To = Savings (on budget) | payee transfer:Savings, -50000, no envelope, account unchanged |
| 10 | the same | Move money, To = Brokerage (off budget) | account Checking, -50000, expense, savings or debt envelope |
| 11 | Brokerage (off), payee transfer:Checking, -10000 | none | shows Move money, From Brokerage, To Checking. Unchanged Save writes nothing |
| 12 | a new Move money from Brokerage to Checking, 10000 | | account Checking, payee transfer:Brokerage, **+10000** (rule 9) |
