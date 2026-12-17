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
