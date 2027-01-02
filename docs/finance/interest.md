# Interest rates and automatic balances (issue #293)

Status: draft for issue #293, revised 2026-12-27 after two independent reviews and a scripted model (INT-14). Owner: Fred. Builds on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-n), forecasting.md (FC-n), valuations.md (VAL-n), bills.md (BL-n), tax-buckets.md (TAX-n), import-export.md (IMP-n), ynab-import-export.md (XL-n) and report-cards.md (RC-n, on `ws/reports-r4`). Amounts are integer cents. Examples are made up. This spec says what facts a screen must make available and writes no copy. The content writer does, under `.agents/VOICE.md`. A note or caption exists only where a person would misread a figure or act wrongly without it.

Decided by Ryan on 2026-12-26:

1. On interest day a savings account asks first. A person can switch an account to automatic.
2. Between payments a loan's balance stays principal, with "owed today, interest included" beside it as an estimate. A loan nobody is paying gets its interest added.
3. Credit cards are not in this version.
4. Interest added to a loan counts in Net profit, as an expense with no cash.
5. Adding interest shows the undo toast.
6. Marking a loan "not paying right now" is consent: its interest is added every month without asking.
7. The sidebar's Accounts row counts the interest that is waiting.
8. "Update all values" has no Skip. A row left blank saves nothing and stays due.
9. When a payment arrives on a loan marked as not being paid, we ask once "Are you paying again?" (INT-4.1f).
10. Also: loan rate checks sit on that sheet, the 90-day question stands, and interest earned off budget stays out of Net profit.
11. No footnotes or reassurance. A note exists only where a person would misread a figure or act wrongly without it.

## INT-1 Definitions

| Term | Meaning |
|---|---|
| Tracked account | An account with interest settings (INT-11) and at least one rate. It is a **savings account** or a **loan**, told apart by ST-9.1's placement. Turning tracking on stores the account's kind (Asset or Liability), so a changing balance cannot flip it (as VAL-2.1). |
| Savings account | An open account that ST-9.1 places as an asset, on or off budget, with no valuations (VAL) and ST-11 type other than `credit` or `loan`. |
| Loan | An off-budget account that RC-6.10 places as a loan. An on-budget loan is refused, with Move Off Budget offered (RC-3.1). |
| Rate entry | `(account, effective_from, rate_e8, basis)`. |
| `rate_e8` | The annual rate as a fraction times 100,000,000. 4.625% is 4625000. One basis point is 10000. |
| `basis` | `nominal` (the interest rate, what banks call the interest rate or APR on a deposit) or `apy`. |
| Interest day | The day of the month the lender or bank books interest (for a loan paid monthly, its due day), 1 to 31. 31, or a day the month lacks, means the month's last day. |
| Period | The days from the day after one interest day through the next interest day, both ends included. |
| Interest entry | A real transaction that books a period's interest. |
| Waiting entry | A period that has ended and that the person has not yet confirmed or rejected. It is not a transaction and is in no figure. |
| Unpaid interest | For a loan whose interest is paid by its payments: interest that has built up and that no payment has covered. It is an estimate and is never stored as money. |
| Uncovered added interest | Interest added to a loan's balance, less everything since that lowered what is owed (principal paid, a forgiven amount, a servicer's credit), floored at 0. |
| Owed today | Loan balance owed plus unpaid interest. An estimate. |

Not tracked in this version: credit cards, valued accounts, tiered rates, minimum-balance rules, deferred-interest promotions (INT-4.9), precomputed-interest loans and negative rates.

## INT-2 Rates and their history

- **INT-2.1 Entry.** A person types a percentage with up to 5 decimals, from 0 to 100 for savings and from 0 to 1,000 for a loan. It is stored exactly as `rate_e8`, with its basis. A loan rate above 100 is asked about once before it is saved. Negative values and more decimals are refused. 1,000% on 1200000 is 1000000 a month, or 986301 for 30 days of 365.
- **INT-2.2 A basis point is not fine enough.** Mortgage rates move in eighths of a percent. At 4.625% on 30000000, one month is 30000000 x 4625000 / 1200000000 = **115625**. Stored as 462 basis points it is 115500, and as 463 it is 115750. Both are wrong by 125 every month.
- **INT-2.3 The old field.** `loan_rate_bps = n` becomes the first entry: `rate_e8 = n x 10000`, `basis = nominal`, `effective_from` empty. An empty date means "from the beginning" and only one entry per account may have it. The account's kind is set to Liability if unset. A rate entry is **not** a loan detail for ST-9.1 rule 2, or every savings account with a rate would turn into a debt. Example: 625 becomes 6250000. DEBT-4 and FC-2 read the history, not the old field.
- **INT-2.4 Which rate a day uses.** The entry with the latest `effective_from` on or before that day. The effective day itself earns at the new rate. A day before the first dated entry, with no undated entry, has no rate. It accrues nothing and the screen says so. No rate is not 0%.
- **INT-2.5 Two on one day.** One entry per account per date. A second one replaces the first, as one undo step (as VAL-2.4).
- **INT-2.6 Past and future dates.** Both are allowed. A future entry applies when its date arrives. A past entry changes estimates, waiting entries and unbooked periods at once. It never changes a booked entry (INT-6.6).
- **INT-2.7 Deleting.** The entry before it now covers those days. Deleting the only entry turns tracking off (INT-6.10). Either delete happens at once and offers Undo (Ryan, 2027-01-01). When it was the only entry, the toast says interest is now off for the account. Its waiting entries go, a loan stops showing what it owes with interest, and turning interest on again later doesn't fill the days between.
- **INT-2.8 0%.** A valid rate. It accrues nothing and creates no zero-amount transaction.
- **INT-2.9 Checking a loan's rate.** A loan may ask every 1, 3, 6 or 12 months, or never (the default for a new loan is 12). The question is whether the stored rate is still right. Yes stores `rate_confirmed_on` and writes no rate. No opens a new entry. The reminder changes no number. It belongs on the existing "Update all values" sheet (VAL-12.4) as its own section. That sheet has no Skip: a row left blank saves nothing and stays due. Changing a savings rate is one field and Return, effective today unless the person picks another date.
- **INT-2.11 Changing a loan's rate.** Once a loan has a rate, a new one is entered where the rate is shown, with the day it starts, and not in Loan details. Loan details asks for a rate only when the loan has none, or for the rate at which interest stops or starts again. A past rate is corrected with Edit Rate in All Rates.

### INT-2.10 APY, APR and the interest rate

The interest rate says how fast interest builds. APY says what a year of it comes to after compounding. With `n` compoundings a year:

- `APY = (1 + rate / n)^n - 1`
- `rate = n x ((1 + APY)^(1/n) - 1)`

`n` is 365 for daily compounding, and the number of payments a year (12, 4 or 1) when interest compounds only when it is paid. Regulation DD defines APY from interest earned over a term: `APY = 100 [(1 + Interest/Principal)^(365/Days in term) - 1]` ([12 CFR 1030 Appendix A](https://www.law.cornell.edu/cfr/text/12/appendix-A_to_part_1030)).

For a **loan**, we ask for the interest rate and never the APR. A loan APR includes fees and points, so it is usually higher than the rate interest builds at ([CFPB](https://www.consumerfinance.gov/ask-cfpb/what-is-the-difference-between-a-mortgage-interest-rate-and-an-apr-en-135/)). The field must make clear that it takes the interest rate and not the APR.

For **savings**, either may be typed. The screen shows the other beside it.

| Typed | `n` | Result |
|---|---|---|
| APY 4.40% (4400000) | 365 | rate 4306203 |
| APY 4.40% | 12 | rate 4313684 |
| APY 4.50% (4500000) | 365 | rate 4401954 |
| APY 4.50% | 12 | rate 4409771 |
| APY 4.50% | 4 | rate 4425996 |
| rate 4.40% (4400000) | 365 | APY 4497958 (4.497958%) |

The typed value and basis are stored. The other one is worked out each time (INT-9.3).

## INT-3 What a posting is

**A posting is a real transaction**, not a derived row. A valuation is derived because the person states a value and the difference must follow later edits. Interest is money a bank or lender books: it has a date and an amount, it is confirmed, edited, reconciled and matched to the bank's own line. Actual sees an ordinary row.

| Tracked account | Row | CLS-4 | Effect |
|---|---|---|---|
| Savings, on budget | positive, payee "Interest", an income category | row 12, `income` | Income, Net profit and To Budget rise. Tax bucket of the category |
| Savings, off budget | positive, no category | row 11, `adjustment`, source `offbudget_interest` | Net worth and equity rise. Not Income, not Net profit, not in tax totals |
| Loan | negative, no category | `expense`, flag `no_cash`, decided before row 11 | In Expenses and Net profit. No cash moves. Not debt paydown, no envelope |

- **INT-3.1** Both kinds are decided in `classify` (CLS-7) from the interest record (INT-11). No report decides for itself. A row without a record, typed by hand or added in Actual, stays `offbudget_revaluation` and is in no expense until marked (INT-7).
- **INT-3.2** The category for on-budget savings is chosen at setup and must be kind `income`. The default is the existing "Interest" category, whose starter bucket is `interest_income` (starter-categories.md). If none exists the person picks or creates one.
- **INT-3.3** A posted row is uncleared. While it is uncleared and its amount equals the figure we worked out, the register tags it "estimate", with the same marker and wording as forecasting.md FC-2. Clearing, reconciling, editing the amount or taking the bank's figure (INT-7) removes the tag.
- **INT-3.4** A waiting entry offers **Skip**, **Edit** and **Add**. Add books our figure. Edit books the person's own (INT-3.6). Skip writes no row, records the period `rejected` and never offers it again, though the person can still book it from the account. "Update all values" is another sheet and has no Skip.
- **INT-3.5** Nothing here touches an envelope's budget. Interest on an on-budget account goes to To Budget by Actual's own math.
- **INT-3.6 A figure the person enters is theirs.** It applies to Edit on a waiting entry, and to a later change of amount or date on any interest row, automatic or confirmed, savings or loan, in the register or elsewhere.
  - Taking the bank's figure (INT-7.3) is not the person entering one: `computed` stays, so the difference can still be shown (INT-5.9).
  - The record stores no `computed`. So the row carries no "Estimate" tag at any time, no recalculation offers to replace it (INT-6.6). The edit sheet shows no line about our figure. Changing it back to our figure does not bring the tag back. Undo does.
  - **Date.** It may be changed, to any day from `period_start` through today. The period is named by its record's `period_end`, not by the row's date, so it is still that period and is never offered again. The row's date is the date in every balance, statement and tax year. When a period's own figure is worked out, its own row is left out of the daily balances, wherever it is dated. That goes for every loan, simple or capitalizing, and for a payment on the row's date that covers it. Later days still use the balance with the row in it.
  - **Amount.** Above 0 for savings (below 0 for a loan's row). To say there was none, Skip or delete. Editing does not change the next period's start.
  - **Monthly loan.** An added row settles what it covers whatever the figure: its month, or a part month through its last day. A payment that reaches principal settles at least the oldest open month whatever the figure (INT-4.2).
  - Example: we show 3664 for January. The person enters 3671 dated Feb 1. One row of 3671 on Feb 1, period still Jan 1 to 31, no tag. February works out on 1003671 from Feb 1, so 28 days give **3321** (1000000 on no day of February before the row). A deposit later backdated into January offers nothing.

## INT-4 Loans

### INT-4.1 One home for a loan's interest

Each loan books interest in **exactly one** of two places at any date. This is what stops it counting twice.

| Home | When | How interest is booked | Veritas writes |
|---|---|---|---|
| **In payments** (default) | The person pays the loan and splits each payment | The interest part of the split, an `expense`, when paid (DEBT-2.6) | No interest row in the loan account, ever |
| **On the balance** | Nobody is paying (deferment, forbearance), or payments are recorded as one whole transfer | An interest row in the loan account on interest day, an `expense` | The row, without asking |

- **INT-4.1a** A loan can be on the balance more than once, so it has a list of **spans** `(from, until, reason)`, which never overlap. `reason` is `not_paying` or `whole_transfers`. `until` may be empty. Both ends are included. `from` is the first day whose interest is added. A daily loan's row is dated the month's last day. A monthly loan's is dated its payment day.
  - A payment dated inside a span has interest 0 in the payment flow and in FC-2, so principal is `total - escrow - fees`. Rows outside a span are never added by us. In a payment with several lines (loans.md LN-16), a loan inside a `not_paying` span takes nothing and its share goes to the other loans. When the payment's only lines are loans that are not being paid, they take the money, all of it principal after escrow and fees.
  - Unpaid interest built before `from` is added with the span's first row, and nothing is carried out of a span: carried is 0 when it ends. So when a span's start moves, its first row is worked out again, and so is the next span's first row when the days before it are added and no payment came between, and when a stretch before it is shortened or deleted (INT-6.15). A row that begins before the day the loan's interest counts from is never worked out again, so adding a span, or moving one's start earlier, leaves it as it is. When the start moves later, a row that is cleared or holds the person's own figure stays as it is while every day it holds is still charged. Once one isn't, a row holding the person's own figure is replaced and a cleared row refuses the change. When the start moves earlier, a row that is cleared or holds the person's own figure stays and holds its days (INT-4.1h).
  - On a loan never paid whose start came from a span, `accrue_from` is that span's `from` and moves with it, but not past the start of another span. When payments were made between the old start and the new `from`, `accrue_from` stays, and they cover the days before it as any payment does. A span that starts before `accrue_from` takes it back. Deleting that span or moving it later returns `accrue_from` to what the loan was set up with: the month of `first_due_on`, or without one the start worked out from the day it was lent. Another span that starts earlier still holds it. A loan set up as not being paid, with a typed unpaid figure, keeps `accrue_from` when its last span is deleted. On a loan that was paid, moving `from` to the last payment's date or before it is refused when that payment isn't in the register, because it may have paid interest. When it is in the register with no interest part, `accrue_from` goes back to the payment before the span, or to `from` when there is none, except on a monthly loan whose stretch begins on the due date that payment was made on. There the payment covered that due date, and the stretch's first row is for the next one: 1200000 at 6.8%, due on the 1st, 10000 paid on Jan 1 and not paying from then gives Feb 1 **6743** and no Jan 1 row. With an unpaid figure typed for the last payment, every day before it is already in that figure, so `accrue_from` stays and nothing is refused. A payment recorded, edited, moved or deleted before a span that set the loan's start back moves the start in the same step, as saving Loan details would, so a later save or method change moves nothing. One exception: the start does not move later past interest already added or waiting from before the new start. Only saving Loan details takes that out, and its confirm names it. A loan may be set up with a last payment that is not in the register, and a stretch that begins before the first day that payment left uncovered (not the same-day case above). The start then stays after that payment, because it may have paid interest. When a payment dated that day is recorded, edited or moved into the register with **no interest part**, the start moves in the same step to where setup would put it with the payment already there: after the payment before the stretch, or on the stretch's first day when there is none. `last_paid_on` is that earlier payment, or empty, and `set_up_paid_on` keeps the set-up date (INT-11.1). Months newly due are added in the same step, with the toast and Undo (INT-6.1, INT-6.9). A payment with an interest part moves nothing, then or on a later method or payment-day change. Neither does one covered by a typed unpaid figure or by a balance that includes it. The exception for added interest applies only when a row holds days the new start would not charge. Monthly, 24000000 at 5.125%, due on the 1st, set up on Jan 1 with a last payment on Dec 31 and not paying from Nov 15: only Jan 1 is charged, until 5000 of principal is recorded on Dec 31. That moves the start to Nov 15 and adds Dec 1 **102500** at once.
  - Known limit: where a stretch of not being paid begins before a payment already recorded, an earlier payment is dated 15 days or less before a due date, and neither payment has an interest part, that due date's interest can be left out. It isn't added when the earlier payment was recorded before the stretch, and changing how interest builds or the payment day, then back, takes out a row already added. The confirm lists a row before taking it out. Example: 30000000 at 4.625%, due on the 1st, last payment Feb 1, payments of 180000 on Feb 1 and Jan 30, not being paid from Jan 31: the balance reads 29640000 where 29755625 is right. To correct it, delete the earlier payment and record it again as it was, then use any new figure offered for a later month. Another such change takes the interest out again, and the correction has to be repeated.
  - **A past span** is refused only when a payment with an interest part is dated inside it. A payment **after** `until` whose interest is more than built since `until` already covers days in the span: saving the span warns, names the payment and the overlap, and asks to move it to principal. A monthly loan needs no warning, because a row takes only what no payment has covered (INT-4.2). This refusal is for adding a span or moving its start over such a payment. Setting or moving `until` on a span that already holds one is allowed (INT-4.1h).
  - A monthly loan's **last** row is shared by days: `round_half_up(figure x days from the previous due date through until / days in the month due)`. The rest of that month, the days after `until`, is due on its due date. Figure 115625, 16 of 31 days: row **59677**, then **55948**. The first row of a span is not shared: it takes what is owing and the whole of its month. A month a payment already covered gets no row. Under the daily methods a row is just its days.
  - Ending a span adds that last row, dated `until`, and payments' interest builds from the next day.
  - **Shortening or deleting a span** lists the booked rows for days it no longer covers, and the payments inside those days that have no interest part though interest will be due on them once the change is made. The confirm gives both, because such a payment leaves the balance low by the lender's interest (INT-4.1d). A payment made at a 0% rate or with no rate, a second one the same day on a daily loan when the first left nothing owing, or an extra one on a monthly loan when nothing is owing and no due date has passed since the last payment, carries no interest and isn't listed. A monthly loan's due dates count through the payment's date, or its bill's date if that is later (INT-4.2), and not 15 days ahead: a month not counted stays due, and the next payment is pre-filled with it. On confirm the rows are changed or taken out in the same undo step, as INT-6.15 says. It is refused while a row that has to come out is cleared or reconciled. A row that begins before the day the loan's interest counts from, and is only partly in the stretch after a later start or an earlier end, is not worked out again and not taken out. It is cut to the days still in the stretch: `round_half_up(figure x days kept / days it covers)`; on a monthly loan by the days of the month due, as for a last row. An earlier end also dates it `until`. A row with the person's own figure stays whole, and a cleared or reconciled row refuses the change. Daily, 1200000 at 6.8%, row Dec 1 to 31 = 6930, interest counting from Dec 16: a stretch moved to start Dec 11 makes it round(6930 x 21/31) = **4695**, and one that ends Dec 10 makes it **2235**, dated Dec 10. When the later start is the day interest counts from or after it, every day left is charged from there, so the row is worked out again as usual.
    - A monthly row that holds only the first part of a month, because another record holds the rest or a stretch ends, is dated the last day it holds. Its expense falls in that day's month and year.
    - **A monthly loan's month does not charge the due date it starts on by itself.** When the only day a cut would leave a row is the due date before its own, the row comes out instead. A cleared or reconciled row refuses the whole change, and the person's own figure stays, as for any cut.
    - **A cut never takes another record's date.** Days another record already holds are not kept or counted a second time. If the days left would end on the `period_end` of another record (added, held or skipped), the cut record **keeps its own `period_end`** and only its row is dated the stretch's last day. Nothing is overwritten or added together. Two rows on one day are then right, because they are for different days (INT-3.6: a record is named by `period_end`, not by its row's date). This applies to every loan type.
    - Example. Monthly, due on the 1st, 24000000 at 5.125%, not paid from Jan 1. Rows of 102500 on Jan 1, Feb 1, Mar 1 and Apr 1 are kept as history after a last payment of Apr 2. The Apr 1 row holds Mar 1 to Mar 31. A stretch that now ends Mar 1 leaves it only Mar 1, so it **comes out** and the total is **307500**. One that ends Mar 2 leaves 2 of 31 days: **6613** on Mar 2, total **314113**.
- **INT-4.1g A balance that already includes the interest.** Someone adding a loan nobody has paid for months may type the lender's figure with the unpaid interest in it. Adding those months again would count them twice, on the balance and in Expenses. So before Loan details is saved the person sees what saving would add: the first date, the last date and the total. They can say the balance already includes it. The choice is there even when saving adds nothing, because a loan in payments with months unpaid still counts them in what it owes and in its next payment's interest.
  - **It doesn't** (the default): the balance is principal, and every day from `from` is added.
  - **It does:** `interest_included_through` is the day the loan was added. No interest is added, owed or suggested for that day or any day before it, and interest builds from the next day. The included interest is part of the balance the loan was added with, so it is never an expense, and later interest is charged on it. That is a limit. A lender charges no interest on unpaid interest until it capitalizes it, and we can't split the typed figure, so until the lender capitalizes it or it is paid off our later interest reads high. In the example below, if 13637 of the 1200000 is interest, the lender's February is 6189 and ours is 6260. A statement that shows principal and unpaid interest apart avoids this: type the principal and leave the answer at its default, and we add our estimate of the interest. An unpaid figure given with a last payment on or before that day is in the balance too, and isn't applied while it does. The answer moves neither `accrue_from` nor the span by itself. A payment dated on or before `interest_included_through` is covered by the balance and moves nothing (INT-4.1a), so a start such a payment had moved goes back when the balance is said to include the interest, and moves again when the answer is taken back. Saying it later comes to the same as saying it first. A start moved by a stretch that was already over before that payment stays where it is, because nothing we keep would move it there again when the answer is taken back. A monthly loan due on the 15th, added on Jan 1 with payments on Nov 14 and Dec 14 and a stretch from Dec 2 to Dec 6, counts from Nov 16 before and after its balance is said to include the interest.
  - A monthly loan's figure for the month that day falls in is shared by days as a span's last row is, and the days after it are due on the due date.
  - The answer is kept when the setup is edited. Changing it takes out the interest added for days it covers and adds the rest of that month again, or adds those days back, in the same undo step. A later span's first row changes with them when no payment came between. A row that ends before the day interest counts from, as set by a last payment the person typed, can't be worked out again, so it goes only when it is wholly in the balance. A row partly in the balance that runs past that day goes and is worked out again from it, so no day is counted twice. Saying the balance doesn't include the interest leaves a row that begins before that day. When the balance includes interest through the day before that day or later, the rows are added again from the day after the included day. A row that ends before that day and is only partly in the balance is cut to its days after the included day, as when a stretch is shortened (INT-4.1a): the row above, with a balance that includes interest through Dec 10, becomes **4695**. A cleared or reconciled row refuses it, as when a span is shortened. A balance that includes interest through the day a typed figure is about has that figure in it, so its typed entry is removed (INT-11.1). A cleared or reconciled one refuses the change.
  - 1200000 at 6.8% over 365 days, unpaid since Nov 1 and added on Jan 25, 85 days later. It doesn't: Nov 30 **6707** and Dec 31 **6930**, 13637 in all, and the balance is 1213637. It does: no rows, the balance stays 1200000 and Expenses 0. Then Jan 31 is **1341** (6 days) and Feb 28 is **6260**. Monthly, 30000000 at 4.625%, due on the 1st and added on Jan 20: Feb 1 is **41028** (11 of 31 days), and Mar 1 is 115625.
- **INT-4.1h A payment with interest inside an adding span.** Its interest part pays the interest built before its date that is in no row. The days of a deleted or skipped row are not paid. On a monthly loan it pays the month in progress, up to its figure. A period whose row is dated before the payment keeps its figure, booked, waiting or not yet added; a monthly row due on the payment's date is paid by it. A payment with an interest part that leaves the balance at 0 or below drops the entries waiting from before it, a typed one included, without recording them as skipped. Beside a waiting entry, interest of later payments above what had built since it is named, up to the entry's amount. The payment is never refused. Payments are taken in date order, each against what was left after the one before plus the exact days since. Interest reaching that figure, rounded, leaves nothing. A row is `round_half_up(what is left + exact days from the last payment)`; a row of 0 is not written, and is not treated as deleted. A booked estimate is offered Keep and Use (INT-6.6), where using 0 removes it. A cleared, reconciled or person's own row is not reduced.
  - A cleared, reconciled or person's own row holds its days. Payments dated in its period first pay up to what the period comes to without the interest paid in it, less the row; then the days of the period, on a daily loan those before the payment, on a monthly loan the month, that no such row holds; the rest is counted twice. Nothing else carries past the row, and a difference of up to 1 `u` for each payment in the period is nothing. Example: monthly 6800, 1000 paid Dec 20, the Jan 1 row of 5800 cleared: Feb 1 is **6800**.
  - INT-4.1e counts as new what this bullet and the ones above let the payment pay. Its uncovered added interest and what would still be owed count such rows whatever their date.
  - Whether a payment is a payoff is judged on the balance that day, after that day's payments, without any interest row of ours dated on or after it. A cleared, reconciled, kept or retyped row is left out like any other. Waiting entries don't count, and one day's payments are judged together. Example: rows 6707, 2683 and 6930 with 2684 of principal and 4247 of interest paid on Dec 20, then principal of 1213636 on Dec 1. With Jan 31 cleared, December stays **2683**, nothing is offered and the balance is 0.
  - A payoff, principal alone included, keeps what the principal already paid. The shortfall is measured with every booked row dated on or after the payment at what it now charges on money owed before the payment. It is shared over those rows oldest first, each up to its amount. A row's share is used up by that row even when the row is lowered by less, because later borrowing adds to what it charges. It is never passed to another row. A row that holds no more than what money borrowed since the payoff charges it, before any later payment, has no share: it is worked out as though the payoff had not paid it. A later payoff measures its shortfall on the balance as it then stands, so what an earlier one paid over counts only as far as it is still there. Known limit: a payoff entered after a later borrowing's figure has been used, or a rate cut after an overpaid payoff, can leave a row too high by up to what the payoff paid beyond the balance, with nothing offered. The person can retype the row. What no row, waiting entry or settled period takes is an overpayment. A cleared, reconciled, kept or retyped row takes its turn like any other, but is never changed or offered another figure. What is left goes into what the payoff settled in waiting entries and periods not yet added, oldest first. The limit, in all, is what that day's interest left unpaid: what was still unpaid just before that day's payments in those entries and periods and in the month in progress (on a daily loan, the days before the payment), whether or not a row for them is booked, less the interest of that day's payments, never below 0. A waiting one stays waiting at that figure, and a period not yet added is added at it. Anything more is an overpayment. After a payoff with an interest part, a booked row dated before it is never offered more than its present amount. A save that works rows out again uses their amounts from before the save, whatever date each has after it. Example: balance 1211637 with a 6930 row, principal 1211637 and interest 1: the row stays.
  - Known limit: beside a typed figure and a payoff, when payments are entered after the rows they lower and the offers are left unanswered, Use can be offered in turn on a row and on the typed entry, a little at a time, for as many as 100 presses in a tested case. That case ends, and Keep ends it with one press for each offer.
  - Known limit: after a row is retyped and reconciled, a figure is typed and a payoff of principal alone follows, offers can appear where there should be none. Use on the typed entry's offer can change nothing, and Use on another can leave the loan below 0. Keep on any one of them ends them all.
  - Known limit: after a payoff entered late, or a typed figure with a payoff of principal alone, clearing a row, moving a payment or changing a stretch's dates can change what another row or typed entry is offered, and an offer can be wrong. Nothing changes unless Use is pressed.
  - Nothing worked out again, by a save or as an offer, lowers a row a payoff's principal has paid, whatever the row's date. Ending, shortening or deleting a stretch is the exception: days that are no longer added come out of their rows even if a payoff paid them. The confirm names each row, and each payment with no interest part, and the balance can then read below 0. Splitting such a payment records the interest built before it (INT-4.1d). Whatever is still below 0 after that was paid for days after it, and is an overpayment. When the lower figures of our rows dated before the payoff would take the balance below 0, the shortfall goes back into them first, oldest first, each up to its amount before. Example: Nov 30 6707, paid off on Dec 1 with principal 1206707, then a change to 365.25 days, which makes November 6702: the row stays **6707** and the balance 0. With the payoff deleted, **6702** is offered.
  - What a principal-only payoff paid of days before it that are in no row yet counts as paid from then on, so no later payment pays it again.
  - A payment inside an adding span that finds nothing owed settles nothing: no row or waiting entry changes, and no covered day moves. Example: rows 6707, 6930 and 6930 from Nov 1 on 1200000, principal of 1220567 on Dec 8, then 50 of interest on Dec 20. The balance is 0 and nothing is offered.
  - Known limit: after a payoff of principal alone that comes to more than is owed, as entered or once a change of a stretch's dates takes rows out, interest dated after it doesn't come off the month or days it is for. A row for them stays, or is added by the next daily run, at up to what the payoff paid over. The right amount isn't offered, part of that interest is counted twice, and the overpayment reads short by the same amount (on 6800 a month, 6800 over and 3000 of interest leave a 6800 row and 0, where 3800 and −3000 are right). To correct it, type the right amount over the row, or delete the row when nothing is left for it.
  - A typed entry never reduces what a payoff gives back to rows. Example: the same rows, principal of 1220567 and interest of 1603 on Dec 8, 18368 typed, principal of 18368 and interest of 3683 on Jan 1, 500 typed. The entries are **18368** and **500**, every row stays, and the balance is **500**.
  - A later payment that finds the balance at 0 or below gives back to a row at most the interest still owed just before it, less its own interest part. When nothing is owed, or it has no interest part, it gives nothing back, and whatever it pays beyond what the rows then come to is an overpayment. Example: Dec 31 6930 on 1204707, 1204707 of principal on Dec 20, then 4148 of principal and 100 of interest on Dec 28: December is **4148** and the balance 0. Example: Dec 31 and Jan 31 both 6930 on 1204707. A payoff entered late for Dec 20 with principal 1208955 makes December 4248 and January 0. Principal of 2000 on Jan 10 leaves both as they are, and the balance is **-2000**.
  - A month a payoff settled stays settled if an earlier payment is deleted.
  - Interest above what was owed at its payment pays nothing, and INT-4.1e reports it as counted twice.
  - A payment with an interest part that leaves the balance at 0 or below settles all interest through its date, on a monthly loan the month in progress too. Principal alone settles no days.
  - Example. 1200000 at 6.8% daily, rows Nov 30 6707, a typed entry 940 and 2000 of principal, balance 1205647. On Dec 20, principal 1205647 and interest 4248 leave 0, and December adds no row. Interest of 1000 alone makes December **5930** and Loan details **8895**. Interest of 6000 is warned: 1752 is counted twice, and December is **2683**. 3000 on Dec 10 and 1000 on Dec 20 make it **3918**.
  - Example. Monthly, 6800 due Jan 1 and 6800 of interest paid that day: no Jan 1 row, **6800** in all.
  - Example. Monthly, due on the 1st, not paid from Dec 1: 1000 of interest on Dec 20 makes Jan 1 **5800**. A payoff of 1200000 principal and 4168 interest adds nothing more.
- **INT-4.1b** An interest row typed or imported in the loan account outside a span is warned: the person must learn this interest is already counted another way. An interest part on a payment inside a span is checked by INT-4.1e, against what INT-4.1h says is not yet in a row. Nothing is blocked.
- **INT-4.1e Added interest is never charged again.** A lender's statement shows the first payments after a deferment as all interest, because it has not yet counted them. We already have. While uncovered added interest is above 0, the **most** the payment flow suggests is the unpaid figure it pre-fills (INT-4.3 for daily loans, the uncovered months for monthly), which already takes off interest paid since the span ended. Above it, saving needs a confirm that gives the amount already counted when it was added and offers to put it under principal. Example: INT-10.6's student loan has 13181 added and builds 3128 by Mar 15. A 10000 payment is interest 3128, principal **6872**. Typed the lender's way (interest 10000) it would count 6872 as a cost twice and the balance would not fall. A second payment on Mar 29 is suggested **3128** again, 14 more days on 1200000. A limit of "all that built since the span ended" would be 6255 and let 3127 be counted twice. **A later payment already has interest.** The field stays blank (INT-4.2), and we still warn. Let N be what this payment would be pre-filled with if no payment after it were recorded, T what a payment on the date of the latest later payment with interest would be pre-filled with on the same footing, and L the interest on the payments after this one. What is new is `max(0, min(N, T - L))`; when `T - L` is within 1 cent of N, it is N, which is rounding. Typed interest above what is new is already counted, up to the added interest still uncovered: counted twice is `min(typed - new, uncovered, left)`. `left` is what the loan would still owe after the payment as typed: the balance on the payment's date before this payment, less its principal, floored at 0. Interest counted twice always leaves at least that much owed, so a payment that brings the loan to exactly 0 as typed counts nothing twice. Nothing is said when the amount counted twice is no more than the rounding allowance: **1 cent for each added row that still holds uncovered interest** (payments cover the oldest first, so these are the newest rows). **Use** fills `max(new, typed - left)`. The rest of the payment is principal. Nothing more is counted twice after Use, so one press settles it, and Use never takes a loan below 0. Each loan on a bill is checked on its own. The confirm names each later payment with interest, by date and amount. We never change their lines. A later payment with no interest part changes none of this: the field is pre-filled as usual.
- **INT-4.1c** When a loan in payments gets no payment for 90 days, we ask once whether the loan is not being paid right now, offering to add its interest to the balance. We never switch by ourselves. Let `last` be the later of the last payment's date and `accrue_from`. We ask when `today - last >= 90` and `unpaid_asked_on` is empty or earlier than `last`, then store today in it. A later payment moves `last` past it, so a new gap is asked about again. Nothing else resets it. It is not asked while the rate in effect is 0, or while the loan's linked bill has its next date after today (loans.md LN-4).
- **INT-4.1f "Are you paying again?"** Asked for a `not_paying` span only.
  - **What counts as a payment:** a live transfer into the loan from a budget account, whole or the principal line of a split, dated inside the span and on or after `from`. A transfer from another off-budget account (a refinance, a sale) and borrowing out of the loan don't count.
  - **Yes** sets `until` to the day before the payment. The last row is added through that day (INT-4.1a), rows already booked for later days are removed as when a span is shortened, and payments build interest from the payment's date. So this first payment is all principal. It covers added interest, which is already in Expenses, and is not booked again. On a monthly loan whose rate is 0, the span and the rate end and start as INT-4.10 says. When that payment has an interest part, its days are already added in full, so INT-4.1e's confirm offers to put it under principal.
  - **No** (a one-off) leaves the span as it is. The payment is treated as any payment inside a span (INT-4.1h).
  - Either answer stores `asked_paying` on the span, in one undo step with what it changed. It is not asked again for that span. Closing the question without answering stores nothing. Several payments waiting get one question, dated the earliest. It is not asked when the payment leaves the balance at 0 or below.
- **INT-4.1d** A payment recorded as one whole transfer on a loan in payments takes the whole amount off the balance, which is too much. We offer to split it. We never split one that exists. A bill that pays the loan writes the split in the first place (loans.md LN-3). This is not a setup question. If the person keeps it whole, they must learn that the balance now reads low, and about how much of this payment was interest. More Options lets them add the interest to the balance from that date. That doesn't put back escrow or fees, which only splitting does. We don't say how far off the balance is, because the escrow and fees count too and several such payments add up. On INT-4.5's 2000000, two 45000 payments kept whole on Feb 10 and Mar 10 leave it **23257** low. A 204000 mortgage payment with 115625 interest and 45000 escrow leaves it **160625** low. The oldest one is offered first.

### INT-4.2 How a loan's interest builds

`base` for a day is the balance owed at the end of that day, less added interest that has not been capitalized (INT-4.6), floored at 0. Escrow and fees are never in it.

**Days before the loan's first row** stand at what it owed on the first day it owed anything, before that day's payments, plus the interest added by the day being charged. So a loan added today that hasn't been paid for months is charged on the balance it was added with all along. Interest we add never counts as the loan's first row.

| Method | Interest |
|---|---|
| `monthly` (most mortgages) | Each payment carries `round_half_up(base x rate_e8 / 1200000000)` (DEBT-4 with the finer rate) |
| `daily_simple` (auto and student loans; `daily_365` or `daily_36525`) | Each day adds `base x rate / days in year` |

For `daily_simple` a payment on day `P` covers the days from the previous payment date `P0`, included, to `P`, excluded: `P - P0` days. So the last payment's own day is counted, and this one's is not. "Owed today" counts the same way (INT-4.3). Federal student aid states it as principal times a daily factor times days since the last payment ([studentaid.gov](https://studentaid.gov/understand-aid/types/loans/interest-rates); seen only in a search excerpt, as the page did not load). CFPB says simple interest on an auto loan is charged [daily or monthly](https://www.consumerfinance.gov/ask-cfpb/whats-the-difference-between-a-simple-interest-rate-and-precomputed-interest-on-an-auto-loan-en-841/). Day counts differ: we default to 365, and [Edfinancial](https://edfinancial.studentaid.gov/payments-interest-and-fees) divides by 365.25. A regular mortgage payment carries 30 days' interest on the unpaid balance ([Fannie Mae F-1-09](https://guide-servicing.fanniemae.com/svc/f-1-09/processing-mortgage-loan-payments-and-payoffs)).

With tracking on, the payment flow **pre-fills** interest, marked "estimate", and principal is the remainder (DEBT-2.1). The person's number wins. This replaces DEBT-3's "last payment's interest" and DEBT-4's "never pre-filled" for tracked loans only. An interest part saved exactly as pre-filled remembers that figure (`computed`, INT-11) and is tagged estimate until the payment is cleared (INT-3.3).

A payment covers interest first, then escrow, fees and principal (DEBT-2.1a), so the pre-filled interest is never more than `total - escrow - fees`. No interest is charged on carried interest.

**Nothing is pre-filled** inside a span, or for a payment dated before another that already has an interest part (the later one may cover these days). We say which.

**`daily_simple`.** A payment that puts anything to principal leaves carried at 0, whatever interest figure the lender used. Otherwise `carried = max(0, carried + interest built - interest paid)`. The pre-fill is carried plus the days since the last payment. Known limit: a payment of principal alone, on its own day, also leaves carried at 0, so the interest built before it is left out of what is owed today and of the next pre-filled figure. On 1200000 at 6.8% over 365 days, last paid Jan 1, with 50000 of principal on Jan 16, Feb 1 fills in 3428 where a lender that kept that interest owed would ask 6781. Type the statement's figure over Interest on the next payment. Where a bill has already posted it, correct the interest on that payment.

**`monthly`.** Each due date (the interest day) after `accrue_from` carries one **month** of interest. Nothing is stored for a month. What is covered is worked out by reading the loan's payments, added rows and their records in date order, so an edit, a delete or a backdated entry needs no upkeep.

- **Start.** Covered through the due date before `accrue_from`, with what a typed figure about that payment leaves owing (INT-11.1).
- **Figure.** `round_half_up(base x rate_e8 / 1200000000)`. The base is read on the previous due date (for the first, the due date `accrue_from` follows) and the rate on the day after it, the first day of the month the payment is for, because a monthly payment pays the month before it ([HUD ML 89-24](https://www.hud.gov/sites/documents/89-24ml.txt)). With no rate on that day, the one on the due date. A rate that changes later in that month counts from the next one. The one exception is interest stopping with a stretch of not paying (INT-4.10). On 30000000 at 4.625%, changing to 5.625% from Mar 1, the Mar 1 payment is **115625** and the Apr 1 payment, on the same balance, **140625**. Daily loans count each day at its own rate.
- **Which months a payment looks at.** A payment with no bill takes every uncovered due date up to its date. If there is none and nothing is owing, it takes the next one when that is 15 days away or less. A due date on or before the payment's date, or its bill date, whose month's figure is 0 counts as none here: with no other due date up to then and nothing owing, the payment looks ahead as though none had passed. Only the figure matters: a month settled by a payment, a row or a deleted or skipped record stays settled. A payment with an interest part that leaves the balance at 0 or below settles every month not yet settled, through the month in progress, however small that part is and however far off the month's due date is (INT-4.1h). On a due date, the month in progress is the one due that day.
- **A payment of bill dates** (loans.md LN-5): **each date takes the month it would have taken on its own**, oldest date first. A date takes every uncovered due date up to itself. If there is none, and this is the first payment of that date, it looks one ahead, to the next due date when that falls **before the bill comes round again** (no later date: when 15 days away or less). The payment also takes every uncovered due date up to its own date. So two dates paid together take what two payments would.
  - The row's money is divided among its dates (loans.md LN-3), and each date's money is split after the ones before it are counted. Money that finishes its date keeps back the escrow still due on that date, interest due takes what it can of the rest, and what is left is principal. Money that leaves its date short pays interest due first, then escrow. Money for an old date covers every month due by the row's own date before any principal, so it can pay a later date's interest. At 4500000 on 30000000, with 45000 escrow and 204000 due on the 1st: 30000 for January on Jan 1, then 204000 on Feb 1 (174000 finishes January, 30000 starts February), then 174000 give interest **30000**, **159000**, **36000**, escrow **0**, **45000**, **45000**, principal **0**, **0**, **93000**, and March is **112151**.
  - Read back, a date that took a month still ahead of the row counts as a payment of its own, with that date's money, so part of one counts toward its month. At 4625000 on 30000000, due on the 1st, with a bill on the 1st and 45000 escrow: 204000 for February and 30000 toward March, paid together on Feb 1: interest 145625, escrow 45000, principal 43375, and on Mar 1 March still needs **85458** (115458 less 30000). The same holds as two rows.
- **One bill looks ahead.** Where several bills pay one loan, only the one that pays it the most does, so a smaller extra-principal bill never takes next month's interest. Of two equal bills, the one whose date comes first after one due day and before the next looks ahead. The last date paid in full, which sets escrow, is kept for each bill on its own (loans.md LN-3).
  - Known limit: where two bills pay one loan on the same day, the order they are recorded in by hand, or one posting while the other waits, can move a month's interest. The smaller recorded first, without covering the month, fills the bigger with the rest of that month and the whole of the next (125000 where 112500 is due). To correct it, type what is left of the month over the interest on the bigger (12500). Less interest than the month typed on the bigger, then the rest on the smaller, can count the rest toward the next month, which is then filled in short by that much (11782 where 111782 is due, with 100000 on the smaller). To correct that one, edit the month's two payments so the bigger has the whole month's interest (112500) and the smaller is all principal; the day's totals don't change. Typing the right figure over the next month's interest instead only moves the shortfall to the month after.
- **Interest due** is the figures of the due dates taken, plus anything owing.
- **One day's payments.** On a monthly loan, one day's payments count as one payment, in any order. When one of them has interest and no principal, interest left after the months that payment takes is not dropped: it counts toward the next month, as a part payment of it, if that month is due in 15 days or less. Payments for different dates of a bill stay apart. On a day when two or more bills pay the loan and it isn't left at 0 or below, payments count as one only up to the first payment for a second bill. That one and each after it count, and are pre-filled, on their own, in the order entered, so the order can change what each takes. A payment of principal alone, on a day when a payment for a different bill has interest, only lowers the balance: it settles no interest and doesn't count with any other payment, whatever order they were entered in. A payment with no bill counts as different from every bill. A day that leaves the balance at 0 or below is still judged on all its payments together. Except as above, a payment's interest is pre-filled with what that day's payments come to as one, less the interest the day's other payments already have, and never below 0. A payment with no interest part settles and forgives nothing, and isn't reported as missing interest, when another payment counted with it has one. This holds for daily loans too. Where two bills pay the loan on the same day, the one that pays it the most posts first, and payments posted together keep that order.
- **Interest recorded once the balance is 0.** Outside an adding span, on a loan whose balance is 0 or below, a payment with an interest part settles all unpaid interest that is in no row, whatever its size: every month through the one in progress, carried interest and a typed figure. What it pays beyond that settles nothing more, and no row changes.
- **Pre-fill.** The interest due, held to `total - escrow - fees` (a part payment to its total, loans.md LN-5). Nothing due is blank.
- **A payment that reaches principal leaves nothing owing.** Its interest fills what is due oldest first. The oldest is settled whatever the figure, so a lender below ours leaves nothing behind. Each further month is settled when what is left is at least half of it, and stays uncovered otherwise. Money beyond what is due settles following months by the same test, which is a prepaid installment, when the payment totals at least the loan's stored payment or its bill's amount (the lower of the two where it has both), or at least everything the loan received in the month that ended on the second most recent due date on or before the payment. The part of a payment's interest that INT-4.1e counts twice is not money beyond what is due: it is for interest already added to the balance, so it settles no month. It is `min(interest beyond what is due, uncovered added interest, balance less this payment's principal)`, and nothing when that is within INT-4.1e's rounding allowance. A smaller one settles no further month, so the next month charges its own. A loan with neither a stored payment nor a bill keeps the test alone. A payment that leaves the balance at 0 or below prepays nothing. Interest beyond what is due through the month in progress settles no later month, even when money is borrowed again.
- **A payment that reaches no principal** covers its months, and `owing = max(0, due - interest)`. Money beyond what is due goes to following months by the prepaid-installment tests above, and closes none of them short: what such a month still lacks stays owing. It is owing at once, so it shows as unpaid and is pre-filled before that month is due.
- **A payment with principal and no interest part** (a whole transfer, or an interest figure cleared to 0) settles only due dates up to its own date, or its bill date, except as One day's payments says. A payment with neither changes nothing.
- **An added row, or the record of one deleted or skipped**, settles what it covers and anything owing: the whole month, or, for a span's last row, only through `until` (INT-4.1a), so the rest of that month is still due. What the person did with it is final.

| Case (30000000 owed, 4625000, due on the 1st) | Interest pre-filled |
|---|---|
| Regular payment on Feb 1, January paid | 115625 |
| Same, paid Jan 22, or Feb 5 | 115625 |
| Extra principal on Jan 15 | blank |
| Extra on Jan 28 | 115625, and Feb 1 is then blank |
| Bill dated Dec 25, when the money leaves | 115625 for January, principal 43375 |
| Same bill, Dec 25 missed, both dates paid together on Jan 25 with 408000 | 231250 for January and February, principal 86750 |
| A second bill of 20000 on the 20th | blank |
| Payment on Mar 1, February missed | 231250 due, 159000 pre-filled (204000 less 45000 escrow) |
| 408000 on Mar 1 with 90000 escrow | **231250**, and nothing is left unpaid |
| Lender says 115625 on the Mar 1 payment of 204000 | February settled, March still due |
| Lender charges 106250 every month | Each month settled, nothing builds up |
| New loan closed Mar 10, first payment May 1 | 115625 on May 1, principal 43375 |

**Every two weeks.** Payments of 79500 toward interest and principal, the first on Jan 1, January already paid:

| Date | Interest | Principal | Owed after | Month |
|---|---|---|---|---|
| Jan 1 and Jan 15 | blank | 79500 each | 29841000 | January is paid |
| Jan 29 | 79500 | 0 | 29841000 | February, figure 115319 |
| Feb 12 | 35819 | 43681 | 29797319 | February paid |
| Feb 26 | 79500 | 0 | 29797319 | March, figure 115012 |
| Mar 12 | 35512 | 43988 | 29753331 | March paid |

Each month is paid once. Pre-filling a whole month every time would book about 26 months of interest a year.

**Limits.** Under `daily_simple`, deleting an old payment does not reopen its days if a later payment put money to principal (under `monthly` it does). Under `monthly` and outside a bill, two months caught up in one payment sent before the second is due pre-fill one, and the other shows on the next payment. With a bill dated before the due day, skipping a missed date leaves later bills a month behind until that month's interest is typed. A first payment more than 15 days before the first due date, outside a bill, pre-fills nothing. An interest-only lender charging less than we work out leaves the difference showing as unpaid. Correcting the rate clears it. Typing the statement's figure does not.

**A month under a new payment day** takes off what an earlier row already charged of it: the share of the month's figure for the days of that month from the row's `holds_from` **through its `holds_through`**. A daily loan's count resumes the day after `holds_through`, not the day after the row's date. So changing the payment day or method loses no day and counts none twice. When `holds_through` is empty, a row whose end is a stretch's `until` charged through its end, and any other row whose end is not a due date under the current day charged through the day before it. 1190000 at 6.8%, month figure 6743:

| Case | Old row covers | Taken from the new month | New row |
|---|---|---|---|
| Due 10th to 20th, after a Jan 10 row | through Jan 9 | round(6743 x 21/31) = 4568 | Jan 20 = **2175** (10 days) |
| Due 20th to 10th, after a Jan 20 row | through Jan 19 | round(6743 x 10/31) = 2175 | Feb 10 = **4568** (21 days) |
| A stretch's last row dated Jan 10, due 20th | through Jan 10 | round(6743 x 22/31) = 4785 | Jan 20 = **1958** (9 days) |

**A month a fixed row holds part of.** A monthly loan's month that a cleared, reconciled or own-figure row, or a skipped or deleted record, holds only part of still owes the month's figure less the share for the days held: the days from `holds_from` through `holds_through` that fall in the month, over the days in the month. This applies when the setup charges the month and no payment has covered it. Such a record takes what was owing from before only when its `holds_from` shows it did.

### INT-4.3 Owed today

- `daily_simple`: `unpaid = carried + round_half_up(base x rate x days since the last payment / days in year)`.
- `monthly`: `unpaid = carried + round_half_up(base x rate x days / 365)`, where carried is anything owing plus the figures of uncovered due dates up to today, and days count from the later of the last due date and the last covered one, 0 if that is still ahead. The rate, for every day counted, is the one the next due date's month uses (INT-4.2, INT-4.10), even if it changed since. On 30000000 due on the 1st, on Feb 28: with 0% changing to 4.625% on Feb 16, unpaid is **0**. With 4.625% changing to 0% on Feb 16, it is **102637** (27 days at 4.625%).
- On the balance: the same daily figure, counting days since the last interest row, with nothing carried. A monthly loan uses the same rate as the `monthly` bullet.

`owed today = balance owed + unpaid`. With no payment yet, days count from `accrue_from`, and carried starts at what the person typed as unpaid from a statement (INT-11.1), else 0.

It is shown beside the balance with the facts that it is an estimate and includes interest. It is in no total (INT-10). A loan with nothing owed shows none.

### INT-4.4 Monthly loan, extra principal, mortgage with escrow

Mortgage: owed 30000000, rate 4625000, `monthly`. Payment 204000 = interest 115625 + escrow 45000 + principal 43375. Owed becomes 29956625. Expense 160625, debt paydown 43375. Next month's interest is **115458**.

Extra principal (auto loan below): a payment of 145000 on Feb 10 is interest 12315 and principal 132685. Owed 1867315. The next 28 days build **10385** instead of 10942. The extra changes nothing about the interest already due.

### INT-4.5 Daily simple auto loan, late, missed and short payments

Owed 2000000, rate 7250000, `daily_365`, payment 45000, last paid 2027-01-10. All dates 2027.

| Case | Interest | Principal | Owed after |
|---|---|---|---|
| On Feb 10 (31 days) | **12315** | 32685 | 1967315 |
| Then Mar 10 (28 days on 1967315) | **10942** | 34058 | 1933257 |
| Instead paid Feb 21, late (42 days) | **16685** | 28315 | 1971685 |
| Instead Feb missed, paid Mar 10 (59 days) | **23438** | 21562 | 1978438 |
| Instead 10000 paid Feb 10 | 10000 | 0 | 2000000, carried 2315 |
| then 45000 on Mar 10 | 2315 + 11123 = **13438** | 31562 | 1968438 |

A late fee is its own `fees` part. A missed payment adds no row: the balance stays 2000000 and "owed today" keeps growing.

For a `monthly` mortgage due on the 1st, January paid: on Mar 1 with February missed, carried is 2 x 115625 = **231250**. One payment that day with 115625 of interest pays February and leaves **115625** owed. If the lender's February figure was 115600, nothing of February is left over.

### INT-4.6 Deferment, simple and capitalized

A loan on the balance takes a row each interest day. Its `compounding` is one of:

- **simple**: the base leaves out uncovered added interest. A span may have one `capitalizes_on` date: from that day the base includes the added interest **dated before it**. Interest added after that date stays simple. Capitalization writes no row, because the balance already holds the interest.
- **capitalizing**: the base includes added interest at once.

Student loan: owed 1200000, rate 6800000, days of 365.25, simple, deferred Jan 1 to Jun 30 2027, capitalizes Jul 1.

| Interest day | Days | Row | Added so far |
|---|---|---|---|
| Jan 31 | 31 | -6926 | 6926 |
| Feb 28 | 28 | -6255 | 13181 |
| Mar 31 | 31 | -6926 | 20107 |
| Apr 30 | 30 | -6702 | 26809 |
| May 31 | 31 | -6926 | 33735 |
| Jun 30 | 30 | -6702 | 40437 |

Owed on Jun 30 is **1240437**. July builds 7159 on the capitalized balance, against 6926 had it not capitalized. Had the deferment run on, August would again build **7159**, because July's row is not capitalized (compounding would give 7200). Unpaid interest on unsubsidized federal loans may capitalize at the end of a deferment ([Edfinancial](https://edfinancial.studentaid.gov/payments-interest-and-fees)). We never assume it does: the person sets the date from their servicer. A subsidized period is a 0% rate entry.

Later payments cover added interest first, for the base. In the books they are principal. Forgiven added interest leaves the base too: after the plan forgives the whole 40437 (a +40437 entry in the loan), owed is 1200000 and July builds **6926**, not 6692.

If the loan leaves deferment on Jul 1 and goes back to "in payments", the July payment's interest part covers July only. The rest of the payment is principal and pays down the 40437 already added, as `debt_principal`. That 40437 is **not** booked as interest again.

### INT-4.7 Payments recorded as whole transfers

The auto loan of INT-4.5 on the balance, interest day the 10th: the transfer of 45000 takes owed to 1955000, and, with `accrue_from` Jan 11 (interest through Jan 10 already counted), the interest row for Jan 11 to Feb 10 is **12306** (30 days on 2000000 and 1 on 1955000) and takes it to **1967306**. That is 9 below the split, because the payment's own day earns on the lower balance and falls inside this row's days. Expenses take the 12306 either way. The difference is that debt paydown reads 45000 though the debt fell 32694 (RC-6.6). Splitting is the better record. The interest day of 10 keeps the arithmetic beside INT-4.5. Loan details gives a daily loan's rows the month's last day (INT-4.1a).

### INT-4.8 A promotion at 0%

Owed 200000, `monthly`, due on the 1st, rate 0 from the start, 12.99% (12990000) from 2027-07-01. The July 1 payment is for June: no interest. The August 1 payment is for July: 200000 x 12990000 / 1200000000 = **2165**.

### INT-4.9 Deferred interest is not 0%

A "no interest if paid in full" offer can charge interest back to the purchase date ([CFPB](https://www.consumerfinance.gov/archive/blog/how-understand-special-promotional-financing-offers-credit-cards/)). Do not enter it as 0% and expect us to catch that. We don't model it. These are mostly cards, which are out of scope.

### INT-4.10 Not paying, and interest doesn't grow

No new kind of span. **A 0% rate entry from a date** (INT-2.8) is how interest stops, and another entry is how it starts again.

- The sheet for a loan not being paid asks whether interest is still charged. **No** writes a 0% entry from the date and, if an end is given, an entry restoring the rate then. The entries show in the rate history.
- The balance stays put. No row is added and nothing is booked as income or expense: no money was charged, so nothing was waived in the books. Owed today equals the balance plus interest unpaid from before.
- **So that interest cannot restart unnoticed**, writing a 0% entry with no end date for a loan not being paid also sets "check the rate" (INT-2.9) to every 6 months if it was never or 12.
- Payments meanwhile are all principal. The 90-day question is not asked. Pause the loan's bill if nothing is due.
- **A stretch that switches partway** is a new entry on that date. A span may run across it: it adds rows only for days, or on a monthly loan months, whose rate is above 0.
- **A monthly loan stops and starts by whole months.** A month runs from the day after a due date through the next due date.
  - **Stopping.** When a `not_paying` span starts after a month's first day and before its due date, and the rate is 0 both on the day it starts and on that due date, the whole month is at 0%. The 0% entry keeps the date it was given.
  - **Starting again.** When payments start again on a loan whose rate is 0 (a first payment date in Loan details, or Yes at INT-4.1f), the span ends on the last due date before the first payment and the rate returns the day after it, whichever day this is entered. The month of the first payment is charged in full, and no part-month row is added. Due on the 1st: a first payment on Jun 1 returns the rate from May 2 and carries May's interest. One on Jun 5 returns it from Jun 2 and carries none, and Jul 1 carries June's. When the 0% entry is dated after the day the rate would return, as when a rate stopped partway through a running stretch, the rate returns on the payment's date instead, and the entry stays.
  - **Both in one month.** When no due date falls between the stop and the first payment, the span is removed and the month is charged in full. The 0% entry stays in the history and the rate returns on the payment's date. A stop dated on the month's first day is the exception: the rate returns on that day and replaces the 0% entry, since otherwise the month would be read at 0%.
  - **Anything else**, including a change to 0% with no span starting and an end date typed with no first payment, follows INT-4.2's rule.
- **A daily loan's** stopped rate returns on the date of the first payment, whenever that date is entered, so no day before it builds interest.
- **US federal subsidized loans** are not charged interest in school at half time or more or in the grace period ([34 CFR 685.207](https://www.law.cornell.edu/cfr/text/34/685.207)(b)(3); loans first paid out from July 1, 2012 to June 30, 2014 do charge it in grace), or during a deferment ([20 U.S.C. 1087e(f)(1)(A)](https://www.law.cornell.edu/uscode/text/20/1087e)). **Forbearance does charge it** ([Master Promissory Note](https://studentaid.gov/sites/default/files/MasterPromissoryNoteMPNDirectSubsidizedLoansandDirectUnsubsidizedLoans-en-us.pdf), seen in a search excerpt). So a move from deferment to forbearance is one entry putting the rate back, and a span if nothing is being paid.
- Example: 1200000 at 6.80%, days of 365.25. Deferment from 2027-01-01 at 0%, forbearance from 2027-03-01 at 6.80%, with a span from 2027-01-01. January and February add nothing. March adds **6926**.
- **Elsewhere.** Canada Student Loans have charged no interest since April 1, 2023, though some provincial parts do ([NSLSC](https://www.csnpe-nslsc.canada.ca/en/things-you-need-to-know)). The same 0% entry covers any interest-free loan. We model no other country's scheme.

### INT-4.11 Subsidized and unsubsidized together, and waived interest

**One account per treatment.** A servicer bills the group as one amount, but during deferment only the unsubsidized part grows. Enter each as its own loan account with the servicer's balance for it: STU-S 800000 and STU-U 1200000. STU-S gets the 0% entry and STU-U the span. March adds 0 and 6926. Never blend the two into one rate. In repayment each has its own bill or share (loans.md LN-2). Someone already tracking one account moves the subsidized balance to a new one with a transfer between loan accounts, which changes no figure.

**Interest the plan forgives.** Under the Repayment Assistance Plan, interest an on-time payment doesn't cover is not charged, for all loans, unless the payment advanced the due date ([34 CFR 685.209](https://www.law.cornell.edu/cfr/text/34/685.209)). Under Income-Based Repayment it is not charged on subsidized loans for the first three consecutive years. These are the rules as read on 2026-12-27.

A 0% entry cannot say this, because interest up to the payment is still charged. Without it, unpaid interest piles up on screen, and when a later payment is large enough, the pre-fill books forgiven interest as an expense in place of principal. Nobody would notice. So a rate entry has one more choice, under More Options: whether interest a payment doesn't cover is forgiven (`waives_unpaid`). From that date, carried interest is 0 after every payment dated while it is in effect. It is dated with the rate, so ending it leaves earlier forgiveness alone. It applies to the daily methods only.

- Example: STU-U 1200000 at 6.80%, last paid 2027-03-01. A 5000 payment on 2027-04-01 (31 days) builds 6926: interest 5000, principal 0. Forgiven 1926, carried 0. Without the choice carried is 1926.
- **The matching principal payment** under that plan (up to $50 when a payment lowers principal by less) moves no money of yours. Enter it in the loan account from the statement, say +5000. Net worth rises, and it is not income or debt paydown (loans.md LN-13.1).
- **When repayment starts:** add the rate entry back, end the span, set `capitalizes_on` if the servicer says interest was added to principal, and resume the bill.

## INT-5 Savings

- **INT-5.1 Daily balance.** Each day earns on its end-of-day balance, counting rows dated that day. So money earns from the day it arrives and not on the day it leaves. A balance of 0 or less earns nothing that day. Regulation DD requires interest on the full principal each day, by the daily balance or average daily balance method, at no less than 1/365 of the rate ([12 CFR 1030.7](https://www.law.cornell.edu/cfr/text/12/1030.7)).
- **INT-5.2 Compounding.** `daily` (the default): each day earns on the balance plus interest built so far in the period. `when_paid`: each day earns on the balance only. We ask only when the person typed an interest rate, where it changes the figure (S-2). With an APY the two are close and not equal: at 4.40% APY, 25000000 over 28 days is 82716 compounding daily and 82728 when paid monthly (over 31 days, 91595 and 91591). We use `daily` and don't ask, and the bank's line replaces our figure when it differs. With `when_paid`, daily balance and average daily balance give the same result, so there is no balance-method setting.
- **INT-5.3 Paid.** Monthly or quarterly, on the interest day. The default is monthly on the last day. [Ally](https://www.ally.com/content/dam/pdf/bank/ally-bank-deposit-agreement.pdf), for one, compounds daily and credits savings every statement period, so the person sets the day their statement shows.
- **INT-5.4 Day count.** The daily rate is the rate over 365, on leap day too, as Ally's agreement says. 12 CFR 1030.7 also allows 366 in a leap year. A bank that does pays about 1/366 less than we work out (9 on S-8).
- **INT-5.5 Rounding.** The period's total is rounded half up to a cent, once. The fraction is dropped, not carried. A bank that carries it can differ from us by a cent.
- **INT-5.6 Where a period starts.** `accrue_from` is the day after interest was last paid. Setup asks, and offers the most recent interest day before today. A quarterly account's quarters run from it. Nothing earlier is booked unless the person picks an earlier date.
- **INT-5.7 Which periods exist.** Periods tile from `periods_from`, which starts as `accrue_from`. Every one of them without a `booked` or `rejected` record is still due, however old. Changing the interest day or frequency first writes a `held` record for every period already ended and unanswered, then sets `periods_from` to the day after the latest record, all in one undo step. So a January still waiting when February has been imported keeps its own dates, and only later days are retiled. A period that comes to nothing gets a record too. One exception: while no period has been answered, picking a new date interest last arrived is setup again (INT-11.1). It moves `accrue_from`, and periods before it stop waiting.

### INT-5.8 Worked examples

Balance 1000000, APY 4400000 (rate 4306203), daily compounding, 365, paid monthly, unless a row says otherwise. 2027.

| Case | Period | Interest |
|---|---|---|
| S-1 January | Jan 1 to 31 | **3664** |
| S-2 Interest rate 4.40% typed, compounding daily, then `when_paid` | Jan 1 to 31 | **3744**, then **3737** |
| S-3 February after S-1 was booked (balance 1003664) | 28 days | **3321** |
| S-4 February after January was rejected | 28 days | **3309** |
| S-5 Opened empty, 1000000 deposited Jan 15 | 17 earning days | **2008** |
| S-6 +500000 on Jan 11, -300000 on Jan 21 | Jan 1 to 31 | **4514** |
| S-7 APY 4.00% (rate 3922282) from Jan 16 | Jan 1 to 31 | **3495** |
| S-8 February 2028, leap year | 29 days | **3427** |
| S-10 Balance -100 from Jan 11 on | Jan 1 to 31 | **1180** |

### INT-5.9 How close

With the right rate, day count and dates, expect a savings month to land within a few cents. It can be further off when the bank changed its rate without us hearing, held a deposit, books on a business day other than the interest day, or pays by balance tier. A loan's "owed today" can be off by about a day's interest or more (397 on the auto loan above). These are expectations, not measurements.

The one mark an estimate carries is the "estimate" tag (INT-3.3). No line explains how a figure was worked out, on the waiting row, on the edit sheet or after a bank's figure replaces ours.

## INT-6 The daily run

- **INT-6.1 When.** With the bills run, on opening the budget. Savings periods are asked or booked by the account's setting; a loan's rows inside a span are always booked without asking. A period is **due** when INT-5.7 tiles it, it has no record with status booked or rejected, and today is after its interest day, so the day's balance is final. The row is dated the interest day. A change to an account's rate, setup or stretches that makes one of its periods due adds it in the same undo step, when the daily run would add it without asking.
- **INT-6.2 Oldest first.** Due periods are booked or answered in date order, so earlier interest is in the next period's balance. Only the oldest waiting entry can be confirmed or rejected; "Confirm all" takes them in order. Later ones are worked out as if the earlier were accepted. **Add All** adds waiting entries oldest first and stops before the first one that asks a question or says later payments may already have paid it (INT-4.1h). That one is answered on its own. The button counts only what it will add. Add All Interest on Accounts stops the same way in each account.
- **INT-6.3 Never twice.** One record per `(account, period_end)`. The row and the record are written in one SQLite transaction. `booked` and `rejected` close a period. `held` means it still waits and is never booked automatically. A period that comes to 0 gets **no record**, so a deposit entered later is still noticed.
- **INT-6.4 Ask or automatic (savings).** Ask is the default. Switching to automatic leaves entries already waiting as they are. Later periods queue behind them until each is answered, then book themselves, so the order holds and nothing books that the person had not agreed to. Automatic asks, rather than books, when the interest day is on or before the account's last reconciled date. After a catch-up the toast gives how many months were added.
- **INT-6.5 Reconciling.** Reconciling a tracked account first shows the waiting entries dated on or before the statement date. A waiting entry dated on or before the last reconciled date carries that fact: the account was reconciled past it, so a matching balance may already hold this interest. Otherwise a waiting 3664, a reconcile that writes +3664 and then a confirm would add it twice. This holds for loans too: a loan row dated on or before the last reconciled date waits and asks, as does a match under INT-6.8. These are guards against counting twice, not consent.
- **INT-6.6 Later edits.** A booked entry is never changed by us unless the person confirms it: by choosing **Use** here, or by confirming a change to the loan's setup that names it (INT-6.15). When an earlier transaction or rate changes what a period works out to, the account shows what the period comes to now (3495) and what was recorded (3664), with **Keep 36.64** and **Use 34.95**, offered only while the row carries the estimate tag. Use changes the row to the new figure. Keep makes the recorded figure the person's own (INT-3.6): the tag goes and nothing asks about that period again. Example: after S-1 is booked, entering 4.00% from Jan 16 (S-7) offers 3495. After Keep, a deposit that would make it 3600 is silent. A row that begins before the day a loan's interest counts from can't be worked out again, so nothing is offered for it, after a rate change too, and an entry still waiting keeps what it came to. The one exception is a new last payment or first due date that falls inside a row or entry (INT-11.1). Using one offer can change what another row or typed entry comes to, and that one is then offered again, even if it was already used. Using every offer ends at the same figures in any order.
- **INT-6.7 Closing and deleting.** Closing a tracked account first resolves every waiting entry, then offers to add the bank's final interest, which books a row **with a record** for the part period to the close date, so it is in the memo and tax lists like any other. A closed or deleted account books, offers and holds nothing (BL-6 rule 11). History stays.
- **INT-6.8 Don't double what is already there.** Before booking or offering a period, look in the account, from 3 days before to 7 days after the interest day, for a row of the right sign that no record holds, that is **not a transfer, a starting balance or a reconciliation row**, and that is any of: in the account's interest category; has "interest" in its payee or notes, any case ("INTEREST PAID" counts); shares its payee with a row already booked for this account; or is within 50 cents or 10% of our figure. A schedule alone is no sign: a paycheck share sent to savings on the 1st is linked to one and is not interest. If there is one, never book automatically. The waiting entry shows it and asks whether it is that period's interest. Yes records the period with that row and, on budget, sets the interest category as INT-7.5 does. No adds ours. There is no default. Without that exception a monthly transfer into savings about the size of the interest would stop automatic booking every month. Setup also looks for a schedule that already posts this interest and offers to end it or to leave automatic off.
- **INT-6.9 Undo and delete.** Undoing a confirm removes the row and the record together. Undoing an automatic booking leaves the record `held`. When the change that made the period due is undone too, a record with no figure of its own (INT-11.1) is ignored and the next change to those settings removes it: for savings, one that ends before `accrue_from`; for a loan, one that ends before `accrue_from` or on a day no span covers. Deleting an interest row marks the period rejected, so it never returns by itself. Moving the row to another account does the same. Splitting it keeps the period booked, at the person's own figure. Every row we add, confirmed or automatic, shows the undo toast, and a catch-up is one toast and one undo step. A change that takes interest rows out and adds others says both before it is saved, with the net change. Its toast counts only rows for periods that had none; when nothing was added it says the interest changed, with Undo.
- **INT-6.10 Off.** No more bookings or waiting entries. Booked rows stay. Turning it on again starts a new `accrue_from`. The gap is never filled unless the person picks an earlier date. A month already added keeps all its days when that date falls inside it, so it is not counted again and no smaller figure is offered for it.
- **INT-6.11 One or the other.** A tracked account takes no value updates, and an account with valuations cannot be tracked (VAL).
- **INT-6.12 Moving on or off budget.** Savings moving on budget: the person picks the income category first, and it is set on every interest row in the same undo step. They are asked even when no interest has been added yet, unless an income envelope is already named for it, because the next interest needs one. Without it those rows would read as negative spending (CLS-4 row 15). The ST-11.6 preview applies that category to the past interest rows **before** it classifies, and counts them among the rows that change and the entries that start counting. Example: 12 rows totalling 43200, 3664 of it in the latest full month, preview as Income 3664 for that month, never Expenses -3664. A loan with booked added interest cannot move on budget, where a loan is not handled: The person must learn that added interest keeps it off budget.
- **INT-6.13 The sidebar.** The Accounts row counts the interest entries waiting for an answer, savings periods and held loan rows alike, one for each period; a loan question or a balance that is due is listed under Needs you but is not counted. It is a count and no money. Zero shows nothing.
- **INT-6.14 Rates and waiting months.** Each waiting entry names every rate its days used. Where the waiting entries are shortened, none that asks a question, has no rate, or says later payments may have paid it is left out. What stands for the others gives how many there are, their total, and their rates when any differs from those shown. The core supplies the total. The INT-6.6 rows are shortened the same way, and what stands for the others gives how many there are, the total recorded and the total they now come to. Accounts is not a shortened list: each account shows its oldest entry and how many wait, without rates, and its own page names them.
- **INT-6.15 A setup change redoes our own estimates.** This applies when the person saves Loan details, uses a rate we found, or adds, moves or deletes a stretch. A row is **still our estimate** when it is booked, not cleared or reconciled, not split or moved, and its amount is the figure we recorded. The account is worked out twice from the same register, under the setup as it was and as it will be. Both times the rows that are still our estimate are set aside, so they can be dated and figured afresh around everything else: the person's rows, cleared rows, and skipped or deleted periods.
  1. **A row that begins before the day interest counted from**, under the setup as it was, is never redone, and neither is a row the setup as it was would not itself produce (one from an earlier setup's start). Such a row stays in place while the rows after it are judged and worked out, since the days it holds are not theirs. INT-4.1a's cut, and the same cut in INT-4.1g, is the only thing that changes either.
  2. **A row the new setup no longer charges** (its days left a stretch, or a new method or payment day starts later than `holds_from`) comes out. A cleared or reconciled one refuses the whole change. When only a stretch's end moves earlier, a row holding the person's own figure stays whole while any day it holds is still charged: same amount, same date, holding all its days, so no payment is suggested interest for them, and the confirm says it stays. It comes out only when none of its days is still charged. A cleared or reconciled row that is only partly in the stretch refuses the change. A later start and a new last payment follow INT-4.1a and INT-11.1. Where `holds_from` is empty, the first day the row works out to charge stands for it.
     - A new last payment or first due date keeps rows that end before the new start, and works out again one that runs across it (INT-11.1).
     - Going from monthly to daily takes out a month's row that holds days before the daily start, and going back brings it back.
     - Days the person deleted stay deleted, including when the balance stops including its interest (INT-4.1g): only the rest of that month comes back.
  3. **A row that is still charged** is compared date by date between the two workings. Same date and amount: left alone, even if it differs from what is recorded, so an offer the person has not answered (INT-6.6) stays theirs to answer. Different: **the same transaction is changed** to the new date and amount, in the same undo step, so a note, payee or category the person gave it stays; its record is replaced. Where one row becomes several, the one sharing the most days keeps the transaction. A cleared, reconciled or own-figure row stays as it is, and nothing is refused. An estimate whose days the new setup charges only in a row that is not yet due comes out, and that row is added when it is due.
  4. **Rows newly due** are added in the same step (INT-6.1).
  - A rate the person changes in the same save is used in both workings, so only the setup makes a difference. The 0% and restoring entries that the paying and stopped-interest answers write are part of the setup, and are in the second working only.
  - A held record with no figure of its own is set aside in both workings (INT-6.9). Saving removes one whose dates no longer match a period. A new period that takes over days of both a waiting record and added rows goes with whichever holds more of its days, and a tie stays added. Days neither held don't count. A period that takes over waiting days only waits for an answer. A held record with a figure is fixed, like a cleared row.
  - **The confirm** opens when the save changes or takes out an interest row already in the register, or when a row stays although the new setup would date or figure it differently. It shows each row changed (old date and amount, new date and amount), each row added or taken out, each row staying and why, and the net change to interest. A save that only adds rows needs none: the first and last date and the total beside Save are enough. A save that does none of these says nothing. Without a confirm nothing changes, and when the loan changed since the list was shown nothing is saved and the new list is shown. `setLoanTerms` has no confirm, so it refuses when the save would change or take out any interest row.
  - No save adds an entry dated on or before the account's last reconciliation, because such an entry waits for an answer (INT-6.5).
  - A rate change or a transaction edit never does any of this; it still offers Keep and Use (INT-6.6).
  - **Method there and back.** 30000000 at 4.625%, monthly, due on the 1st, not paying from Dec 31, today Jan 2. Row Jan 1 = 115625. Save daily: that row becomes Dec 31 **3801**. Save monthly: it becomes Jan 1 **115625** again. With the Dec 31 row cleared first, it stays, Jan 1 still owes **111895** (INT-4.2), and the confirm says the cleared row stays.
  - **A mistaken stretch deleted.** 24000000 at 5.125%, monthly, due on the 16th, not paying from Dec 16, row Dec 16 = 102500. A one-day stretch on Nov 27 makes it Nov 27 **41000** and Dec 16 **61500**. Deleting it takes Nov 27 out and puts Dec 16 back to **102500**. Had the person kept or retyped 61500, it stays 61500.
  - **A moved stretch.** 1200000 at 6.8% daily, never paid, not paid since Nov 1. Rows Nov 30 6707 and Dec 31 6930. Moving the start to Nov 11 changes Nov 30 to **4471**, interest down **2236**, and Dec 31 is not listed.
  - **Waiting and added days in one new period.** A daily loan has January added and February undone, then goes monthly, due on the 2nd. The Feb 2 period holds 30 days of the January row and 1 waiting day, so the January row is changed to it. The Mar 2 period holds no added days, so it waits.

## INT-7 When the bank's own interest line arrives

One period must never hold both our figure and the bank's.

- **INT-7.1 Sure match.** Transfers, starting balances and reconciliation rows are never interest. A staged row is the period's interest when it is in a tracked account, has the right sign, is dated from 3 days before to 7 days after the interest day, and either has OFX type `INT`, or its payee or memo contains "interest", or its payee matches one the person matched before. This uses the type to offer a match, never to classify (IMP-2.1).
- **INT-7.2 Possible match.** Same sign and window, none of those signals, and within 50 cents or 10% of our figure. The review asks whether it is the interest, with no default, and the import waits for an answer.
- **INT-7.3 Ours is booked and still an estimate.** Default for a sure match: **Use the bank's figure**. The row takes the bank's amount and date and is marked cleared, keeps its category, and stores the import id. No row is added. This differs from IMP-6.5, which keeps the entered amount, because the amount was our estimate and not the person's entry.
- **INT-7.4 Ours was entered or edited by the person, or reconciled.** Link only (IMP-6.6): amount, date and category stay, the row is marked cleared and takes the import id, and no row is added. The window for a match is INT-7.1's **or** 3 days either side of the row's own date, so an edited date still matches. An equal amount links silently. A different one shows both amounts (3671 and 3664), keeping theirs by default or taking the bank's.
- **INT-7.5 Waiting, rejected, or not yet due.** The imported row is added and the period is recorded as booked with it, replacing a rejected record. In an on-budget savings account the import **sets the interest category**, an exception to IMP-3.1. Without it a waiting 3664 met by the bank's +3671 would land uncategorized, as -3671 of spending (CLS-4 row 15), and not 3671 of income.
- **INT-7.6 Refusal.** Nothing is refused. A second interest line for a booked period (a bonus, a correction) is added as an ordinary row after the review says one is already there. The same file twice is skipped by id (IMP-6.1). A staged row that IMP-6.4's first pass matched to the imported row holding a period's interest stays a match, left out by default. It is not offered as a second interest line. A different amount is not a match, so it is added as INT-7.6 says.
- **INT-7.7 Loan files.** A loan in payments already takes interest from its payments. An interest row imported into its account defaults to **Leave out**, because this loan's interest comes from its payments.

Example: we booked 3664 on Jan 31. The bank's file has +3671 on Jan 31, type `INT`. Result: one row of 3671, cleared, and February works out on 1003671.

Limit: a bank line with none of INT-7.1's signals, more than 50 cents and more than 10% from our figure, that nobody put in the interest category, is not recognized. If it is imported after we booked, both rows stand. If it is imported while the month still waits, the month goes on waiting, and adding our figure, by hand or automatically, leaves both rows. It is the only way the model (INT-14) counted a savings period twice. Reconciling the account is the safety net.

**Marking a row as interest.** A row typed by hand or added in Actual has no record. In a savings account it can be marked, which records its period. In a loan account it can be marked only when dated inside a span.

## INT-8 The guided estimate

For an account whose rate the person doesn't know. For a loan we first suggest looking at the lender's statement, which usually prints it.

### INT-8.1 Steps

1. The person confirms a balance and its date `d1`. We pick the reminder: the day after the next interest day if they know it, else 30 days. For savings the estimate assumes interest paid **monthly**: it is not offered for an account set to every 3 months, whose one payment covers three of the periods it would read as one.
2. On the reminder they give the new balance and date `d2`, and either the interest line the bank shows or confirm that everything between is recorded.
3. We work out a rate. They accept it or not. Nothing is saved as a rate until they accept.

### INT-8.2 Savings

`interest = the bank's interest line`, or `B2 - B1 - rows dated after d1 through d2`. Money in and out between the two points is fine when it is recorded, because each day uses its own balance. A forgotten deposit reads as interest, so the second route always shows the figure and asks whether it is what the bank paid.

The interest must be a whole period's: what arrives on Jan 31 covers the month, including days before `d1`. If no interest day falls between, say that none has been paid yet and when to check again.

`APY = (1 + interest / average daily balance)^(365 / days) - 1`. A figure rounded to a cent could have been anything within half a cent, so we solve at both ends.

**Which number we offer** (savings and loans): the one with the fewest decimals inside that range, and of several, the one nearest its middle. Predictions use the number offered, not the unrounded solution.

Example: balance 1000000 all January, interest 3664. The range is APY 4.3996% to 4.4009%. We offer **4.40% APY**.

### INT-8.3 Compounding cannot be told apart

One payment is one equation with two unknowns, rate and compounding, so either fits. February on 1003664 comes to **3321** with 4.40% APY compounding daily and **3321** with a 4.314% rate compounding when paid. On a large balance the two differ by more than a cent (INT-5.2), by about as much as one day's difference in timing moves.

So we do not guess. We infer the APY, which is nearly the same either way, assume daily compounding, and say nothing about it. A frequency is stated as found only if exactly one candidate fits every payment given to the cent.

### INT-8.4 Loans

`interest = payments - escrow - fees - (owed1 - owed2)`, with owed figures from the lender.

`daily_simple`: `rate = interest x days in year / sum of daily base`. `monthly`: `rate = interest x 12 / base`.

Example: owed 2000000 on Jan 10, 45000 paid Feb 10, owed 1967315. Interest 12315. Daily simple gives 7.25% (the unrounded solution, 7.249960%, is inside the range with it). Monthly gives 7.389%. **One payment cannot choose.** After a second, shorter month (Mar 10, 28 days) daily simple predicts 10942 and monthly 12114, which is decisive. Until then we offer both, and that one more statement will tell them apart.

### INT-8.5 Results that make no sense

We offer no rate, and say why, when:

| Result | What the person must learn |
|---|---|
| Interest below 0 | The balance grew less than the money recorded, so something may be missing |
| Interest of 0 | No interest showed up between these dates |
| Rate above 100%, or 1,000% for a loan | It would be over that a year, so both balances need checking |
| Two payments no single rate fits | The two don't point to one rate, which may have changed. We offer the newest alone |

A savings rate above 15% or a loan rate above 40% is offered with the fact that it is unusually high and the balances are worth checking. These two limits are our own sanity checks, not market facts.

## INT-9 Rounding and integers

No floating point anywhere. Sums and products are checked, and an overflow is an error.

- **INT-9.1 Accrual unit.** Interest builds in units of 1/10,000,000,000 of a cent in a 128-bit integer. A day adds `round_half_up(base_units x rate_e8 / (100000000 x 365))`, or `x 100 / 36525` under `daily_36525`.
- **INT-9.2 To cents.** A booked period, an "owed today" figure and a payment's interest are each rounded half up to a cent **once**, at the end. Days are never rounded to cents.
  - The **smallest unit** of a budget's currency, `u`, is `10^(2 - places)` stored units when the currency has fewer than 2 places, and 1 otherwise. So `u` is 100 for JPY, KRW and IRR and 1 for dollars. Every interest figure that can become money is rounded half up to a multiple of `u`, **once**, from the unrounded figure: `u x round_half_up(exact / u)`. Never round to a cent first. Days are never rounded.
  - This covers added and waiting entries (loan and savings), a payment's proposed interest, unpaid and owed-today figures, `new` in the counted-twice check and its Use figure, a monthly loan's month, every share of a figure (part months, INT-4.2, INT-11.1, and a row cut to the days it still holds, INT-4.1a and INT-4.1g), and forecast or preview interest. Wherever a spec says a cent for an interest figure or a tolerance on one (INT-4.1e and its allowance for each added row, INT-6.8, INT-7.2, INT-8), it means `u`. In a whole-unit currency INT-6.8 and INT-7.2 match within 50 units or 10%, INT-8 solves a rate within half a unit either side, and two methods both fit within 2 units.
  - The currency's places decide this, not `hideFraction`. A dollar budget with fractions hidden still works in cents.
  - No remainder is carried. A figure that rounds to 0 adds no row, and a row cut to one is taken out and listed with the rows taken out (INT-2.8).
  - Entries already in the books are never rewritten. A booked estimate is offered Keep / Use (INT-6.6), and redone by a setup change (INT-6.15), only when `recorded`, rounded to `u`, differs from today's figure. The person's own, typed and imported figures are stored as they are, hundredths included (CLS-12.17).
  - Where an older row left a fraction, a last payment proposes the exact total, with both decimals (CLS-12.17).
  - Example, a loan of 900000 at 6.5% in yen, daily, not paid in January and February: 4968.49 and 4487.67 add **5000** and **4500**. Interest from Mar 1 to 13 is 2083.56, so Mar 14 proposes **2100**.
  - Example, savings of 1000000 at 4.40% APY in yen: the first month adds **3700**. A row of 3664 added before this rule stays, no Use is offered, and against a statement of 1003700 the difference shows **0.36**.
- **INT-9.3 Converting APY.** `rate_e8 = round_half_up(n x (x - 1) x 100000000)`, where `x` is found by bisection on integers in units of 10^-18 as the largest value with `x^n <= 1 + APY`. The powers are by repeated squaring, truncating. The results in INT-2.10 are test values.
- **INT-9.4 Leftovers.** A period's sub-cent fraction is dropped. It is not owed to anything, so no total has to absorb it. A payment's parts still sum exactly, with principal as the remainder.

## INT-10 Statements and reports

**The rule: recorded figures are made from transactions only.** Booked interest is a transaction and counts. Waiting entries, unpaid loan interest and "owed today" are estimates and are **never added into any balance, total or figure**, anywhere.

### INT-10.1 Past dates

Adding, editing or deleting a rate changes **no recorded figure on any date**. Past figures change only when a transaction changes: a confirmation or catch-up books a row dated in the past (as any backdated entry does), and we say what was added (INT-6.4). Estimates shown beside figures do follow the current rate history, and say they were worked out today.

### INT-10.2 Balance sheet and net worth

| Item | Treatment | Why |
|---|---|---|
| Booked interest, added loan interest | In the balance | It is a transaction |
| Unpaid loan interest | Beside: "owed today" on the loan, and on a statement only as below. Not a liability line, not in totals | Ryan's decision, and it is an estimate that depends on a rate we may have wrong |
| Waiting savings entry | On the account and in the sidebar count. Not on a statement | Not confirmed |

**One fact on a balance sheet and in the PDF.** A loan whose principal alone would mislead carries its unpaid interest as of that date, as an estimate: a loan in payments with no payment for more than 45 days, or a `monthly` loan with two or more months unpaid. Example: INT-4.5's auto loan, last paid Jan 10, shows nothing on Jan 31 (21 days) and, unpaid, its interest on Feb 28. The 45 days is our allowance for a late monthly payment. Otherwise a normally paid loan is out by less than one period's interest, as lenders' own principal balances are, and nothing is said.

Nothing else is captioned: not booked estimates, which are in the books and tagged in the register, and not waiting entries.

### INT-10.3 Net profit and debt paydown

| Money | In Net profit | In Debt paydown | Where else |
|---|---|---|---|
| Interest paid in a split | Yes, expense | No | |
| Interest added to a loan | **Yes, expense with no cash** | No | Line under Debt paydown (INT-10.8) |
| Savings interest, on budget | Yes, income | No | |
| Savings interest, off budget | No | No | Owner's equity (E5i) |
| Payment that pays off added interest | No | Yes, as principal | So it is counted once |

The income statement shows added interest as its own line inside Expenses, "Interest added to loans", with no category and no envelope. Any breakdown of expenses by envelope (ST-10.8) carries one extra line, "Interest added to loans (no envelope)", so its parts still sum to `expense_total`. The Net profit report and the income statement carry no line or footnote about interest earned off budget.

**Classification totals (CLS-6).** `noncash_interest` is minus the sum of the added-interest rows. `expense_total` includes it, and `net_cash_flow = net_profit + noncash_interest - debt_paydown - savings_total`.

**Where Veritas differs from Actual.** In Actual an off-budget row is not spending. Actual's own cards and custom reports stay exactly as Actual computes them (INT-10.8). Only Veritas's statements and Veritas cards count it.

### INT-10.4 Cash flow

Added loan interest is in Net profit and moved no money, so ST-6's operating section reads Net profit, then a line adding back interest added to loans. Its closing still equals the on-budget balances. Off-budget savings interest has no line. On-budget savings interest is cash and is in Net profit.

### INT-10.5 Owner's equity

The identity is unchanged: `closing = opening + E1 + E2 + E3 + E4 + E5 + E6 + E7`. Added loan interest is inside E1. ST-4's E5 is shown as up to three lines that sum to E5, each hidden when zero:

| Line | Rows |
|---|---|
| E5 "Changes in asset value" | source `offbudget_revaluation`, other accounts |
| E5i "Interest earned off budget" | source `offbudget_interest` |
| Other changes in loan balances (loans.md LN-13.1) | source `offbudget_revaluation` in a loan account: forgiveness, a settlement, a servicer's credit |

### INT-10.6 Worked example that ties all four (2027)

Accounts on Dec 31 2026: CHK 500000 and SAV 1000000 (on budget, SAV asks, APY 4.40%), HYS 500000 (off budget, automatic, APY 4.40%), STU -1200000 (on the balance, INT-4.6), CAR -2000000 (in payments, INT-4.5, last paid Dec 10). Net worth **-1200000**.

January: pay +400000, groceries -60000, car payment Jan 10 of 45000 = interest 12315 + principal 32685. SAV +3664 confirmed. HYS +1832 booked. STU -6926 added.

| Balance sheet, Jan 31 | |
|---|---|
| CHK | 795000 |
| SAV | 1003664 |
| HYS | 501832 |
| Total assets | 2300496 |
| STU | 1206926 |
| CAR | 1967315 |
| Total liabilities | 3174241 |
| **Net worth** | **-873745** |

No balance carries a caption. The car has built 8206 (21 days on 1967315), which shows only as its owed today. The savings and STU interest rows carry the estimate tag in the register, since none is cleared.

| Income statement, January | |
|---|---|
| Income (400000 + 3664) | 403664 |
| Expenses (60000 + 12315 + 6926 added) | 79241 |
| **Net income** | **324423** |

| Owner's equity, January | |
|---|---|
| Opening | -1200000 |
| E1 | 324423 |
| E5i | 1832 |
| **Closing** | **-873745** |

-1200000 + 324423 + 1832 = -873745, the balance sheet.

| Cash flow, January | |
|---|---|
| Opening budget accounts | 1500000 |
| Net profit | 324423 |
| Add back interest added to loans | 6926 |
| Debt paydown | -32685 |
| **Closing** | **1798664** = 795000 + 1003664 |

Debt paydown card: paydown 32685, interest added in these dates 6926, spending in the same payment 12315, owed on loans 3174241, down 25759 from 3200000 (32685 paid less 6926 added). Where your money went: spending 72315 + debt paydown 32685 = 105000, and 403664 - 105000 = 298664, the change in budget cash. Money flow: sources income 403664 and added to loans (no cash) 6926, together 410590; outflows groceries 60000, interest paid 12315, interest added 6926, debt paydown 32685, unallocated 298664. Tax: interest income 3664.

**February, one entry booked and one waiting.** Pay +400000, groceries -60000, car payment Feb 10 = interest 12114 + principal 32886. HYS +1660, STU -6255. SAV's February interest of 3321 is waiting.

| | While waiting | After confirming (dated Feb 28) |
|---|---|---|
| CHK / SAV / HYS | 1090000 / 1003664 / 503492 | 1090000 / **1006985** / 503492 |
| STU / CAR | -1213181 / -1934429 | the same |
| **Net worth** | **-550454** | **-547133** |
| Income / Expenses | 400000 / 78369 | **403321** / 78369 |
| Net income | 321631 | **324952** |
| Equity: -873745 + E1 + 1660 | -550454 | -547133 |
| Cash: 1798664 + E1 + 6255 - 32886 | 2093664 | 2096985 |

**Paying off added interest.** Deferment ends Feb 28. On Mar 15 a 20000 payment has interest 3128 (14 days on 1200000, days of 365.25) and principal 16872. STU goes to -1196309. Expenses take 3128. The 16872 is debt paydown and covers the 13181 added earlier. Across the three months the loan's interest in Expenses is 6926 + 6255 + 3128 = **16309**, each once.

### INT-10.7 Tax summary

- Interest income counts booked rows in an income category with the `interest_income` bucket, in the calendar year of the row's date, which is the day it was credited (TAX-1). Interest credited in January for December counts in January. The IRS treats interest credited to an account you can withdraw from as income when available ([Topic 403](https://www.irs.gov/taxtopics/tc403), read 2026-12-26).
- Waiting entries are not counted. If any are dated in the year, the summary gives how many of them are for savings on budget. The others never reach a bucket.
- If counted rows are still tagged estimate, the summary gives their total, so nobody files an estimate unknowingly.
- Off-budget savings interest is listed below the totals, as interest in accounts off budget, outside the total (January and February example: 3492). It is not added to a bucket. If any of those rows are still tagged estimate, the summary gives their total too, beside that line and apart from the counted rows' estimate total.
- Loan interest reaches a bucket only when **paid**, as a split part whose category or tag has one. Added and unpaid interest never do, although added interest is in Expenses. We add no bucket for it and say nothing about what is deductible. A payment that covers added interest is principal in our books, so in a year with one the summary must point to the lender's year-end statement for interest paid (TAX-8).

### INT-10.8 Report cards, custom reports, Money flow, Wrapped

| Surface | Booked savings interest | Interest paid | Added loan interest | Estimates |
|---|---|---|---|---|
| Where your money went (RC-2) | On budget: in income, not a part | Spending | Not spending (no cash), so `income + unreviewed_in - Total` still equals the change in budget cash (RC-1.8: spending is `expense_total - noncash_interest`) | Never |
| Debt paydown | No | Spending in the same payment, as now | Raises Owed on loans. Line below | Under Owed on loans, the unpaid interest of loans that meet INT-10.2's condition |
| Net profit card (RC-7) | In income (on budget) | In expenses | In expenses | Never |
| Bills, Goals, budget | No change | No change | No change | Never |
| Money flow | Income source | Expense | A source for what was added to loans with no cash, and an equal expense node | Never |
| Actual cards and custom reports | As the row it is | As the row | As the row, as Actual would | Never |
| Wrapped | Income, net worth line | Not a discretionary day (DEBT-6) | In expense totals; never discretionary, not a top category | Never |

**The added-interest line.** The Debt paydown card, and each loan, show the interest added to these loans in these dates (12306) when it is not zero (INT-4.7). It is beside Debt paydown and never part of it. The Net profit table's label drops "(principal)", because a whole transfer's paydown contains interest.

A projected added amount (INT-12) is a projected expense with no category, so it has no FC-1 baseline. The AI snapshot's expenses include added interest, and its convention C-5 says so.

**Actual's own cards and reports** read the rows exactly as Actual would, with no line, caption or estimate of ours. An Actual card that includes off-budget accounts will count an added-interest row as money out, because Actual does. We don't correct it.

### INT-10.9 Statement PDFs

Statements and the Net profit report carry no footnote or asterisk about interest: none for estimates, none for off-budget interest. No waiting or unpaid amount is ever in a column. The only addition is INT-10.2's fact on a loan that principal alone would misstate. Every statement still ties without any note (INT-10.6).

## INT-11 New stored fields

All native tables, each with an Actual twin (INT-13).

| Table | Fields |
|---|---|
| `account_interest` (one per account) | `account_id`, `active`, `posting` (ask, auto), `interest_day` 1-31, `paid_every` (monthly, quarterly), `compounding` (savings: daily, when_paid; loan on the balance: simple, capitalizing), `loan_method` (monthly, daily_365, daily_36525 for student loans), `category_id`, `accrue_from`, `periods_from`, `unpaid_asked_on`, `rate_check_months` (empty = never), `rate_confirmed_on`, `remind_on`, `known_balance` with `known_balance_on`, `earlier_balance` with `earlier_balance_on` (the balance before it, kept while two methods still fit, INT-8.4), `last_paid_on`, `first_due_on`, `interest_included_through` (INT-4.1g, empty when the balance is principal), `set_up_paid_on` (INT-11.1, usually empty) |
| `account_rates` | `account_id`, `effective_from` (null = from the beginning), `rate_e8`, `basis`, `waives_unpaid` (INT-4.11). Unique on account and date |
| `interest_spans` | `account_id`, `from`, `until` (optional), `capitalizes_on` (optional), `reason` (not_paying, whole_transfers), `asked_paying` |
| `interest_periods` | `account_id`, `period_start`, `period_end`, `status` (booked, rejected, held), `transaction_id`, `computed` (empty when the person entered or kept the figure, INT-3.6; on a `held` record set only for a new last payment, INT-11.1, signed as the row would be), `holds_from`, `holds_through`. Unique on account and `period_end` |
| `account_unpaid_figures` | `id`, `account_id`, `never_paid`, `day`, `figure`, `status` (booked, held, rejected), `computed` (may be 0; empty once the person entered or kept the amount), `transaction_id`. It travels through export and import with the other interest tables. Unique on `id` (INT-11.1) |
| `loan_payment_parts` (existing) | adds `loan_id` (the loan each part belongs to) and `computed` (optional): the interest figure we pre-filled, when saved unchanged |

Every part carries its `loan_id`, so a payment with no principal line is still a payment to that loan: last-payment dates, the 90-day question and daily interest read parts by loan. Daily, 2000000 at 7.25%, last paid Jan 10: 10000 on Feb 10 is all interest, and 35000 on Feb 20 takes **6288** (2315 carried and 10 days), not 16288. A part counts only while its line is live and the payment has no principal line to another account.

`holds_from` and `holds_through` are the first and last day whose interest a loan's figure holds, both included. `holds_through` is not the row's date: when another record holds every day from some day on, `holds_through` is the day before it, so a stretch's last row can be dated after its `holds_through`. Savings leave them empty.

- A **monthly** row for a whole month runs from the previous due date through the day before its own due date (the days INT-4.2 shares a month over).
- A **stretch's last** monthly row runs from the previous due date through `until`.
- A **daily** row runs from the day counting started through its own date.
- When the figure includes interest left unpaid from before that we worked out and carried ourselves, `holds_from` is the first day any of that unpaid interest is for.
- A typed unpaid figure is in no row (INT-11.1).

They are **set** when we write or rewrite the record: a row added, confirmed, updated, redone or cut, and on a skipped or held record. They are **kept** when the person edits, keeps, clears or splits the row: the figure changes, the days do not. They are **cleared** only with the record itself, and **empty** on a record rebuilt by Count in Net profit (INT-13) or read from a file without them.

Not stored because it is derived: which months of a monthly loan are covered and what is owing (INT-4.2), whether an account is savings or a loan (ST-9.1), and the bank's payee for matching (the payees of rows already booked). The difference shown in INT-5.9 is the row's amount less `computed`.

`loan_terms.rate_bps` is replaced by `account_rates` (pre-alpha, no upgrade path for Veritas's own copies beyond INT-2.3 for files from outside). No accrued money is stored. Everything estimated is worked out from rows, rates and settings.

Every change, including confirm, reject, keep, rate edits and a change of interest day, is one undo step.

### INT-11.1 What setup fills

| Asked | Fills | So that no figure is wrong |
|---|---|---|
| Savings: the date interest last arrived | `interest_day`, `accrue_from` = the next day | If the date is the month's last day or last weekday, the day is 31 (last day). With no date: 31, and `accrue_from` the 1st of this month |
| Daily loan: the last payment's date | `accrue_from` = **that date** | A payment's own day is the first day of the next stretch (INT-4.2), so not the day after |
| New daily loan, no payment yet: the date the money was lent | `accrue_from` = that date | Interest starts when the money is lent, not at the first due date |
| Monthly loan: the last payment's date | `accrue_from` = the day after the last due date that payment covered: the latest on or before it, or the next one when INT-4.2 would have looked ahead to it (with the loan's bill, if it has one) | Paid Dec 28 or Jan 5 for Jan 1, January is paid once. A bill on the 16th keeps its place in a 30-day month and a 31-day one |
| New monthly loan: the first payment's due date | `accrue_from` = the day after the due date before it | Closed Mar 10 with a first payment May 1, May carries one month, not March and April too |
| Loan: whether its balance already includes the unpaid interest | `interest_included_through` = the day the loan was added, or empty | Months already in the balance are never added to it again (INT-4.1g) |
| Loan: how often to check the rate, or never because it is fixed | `rate_check_months`, empty for never | Changes no figure |
| Loan: the date added interest starts being charged (optional) | a span's `capitalizes_on` | One date means one capitalization. Compounding as it is added (`capitalizing`) is a different figure (August in INT-4.6: 7200, not 7159) and stays a choice under More Options |
| Kind of loan (ST-11.10's label) | `loan_method`: mortgage is `monthly`, student loan `daily_36525`, others `daily_365` | A default, shown on the loan and changed under More Options |

**Changing a loan's setup.** `last_paid_on` keeps the last payment the start was worked out from, so nothing has to guess it. It is empty for a loan never paid, and `first_due_on` keeps the first due date a monthly loan was set up with, or the first one after that day when none was given. A daily loan keeps the day it was lent, unless the person gave a first due date before changing to daily, which it keeps, and a loan set up as not being paid has none. No span changes `first_due_on`. A span can move the start back past the last payment the loan was set up with. When it begins on or before that payment's date, and before the first day the payment left uncovered, the start is worked out from the payment before the span, or is the span's first day when there is none (INT-4.1a). `last_paid_on` is then that earlier payment, or empty, and `set_up_paid_on` keeps the one the loan was set up with. `set_up_paid_on` is **set** when a stretch first moves the loan's start by the payment it was set up with. A new method or payment day **keeps** it, even when it equals `last_paid_on`, whether or not that payment is still in the register and whether or not the new method or day needs it, and works the start out from it and the stretches there now. It is **cleared** when Loan details is saved with a different last payment or first due date, and when changing or deleting a stretch leaves none that begins on or before that payment's date (not counting one that was already over when the loan was set up). The loan then counts from that payment again, so a month that payment was for is never owed twice. Changing the method or payment day and changing it back leaves the loan counting from the same day, with the same `last_paid_on` and unpaid figures, so every figure is the same. The exception is a row or waiting entry from before `last_paid_on`: one that ends by that day or, counted by days, begins before it. One way of building may have an entry on its date where the other charges nothing, so a change of method and back can change it or take it out. The confirm names each such row in the books, and Undo puts it back. 2000000 at 7.25% daily with rows of 397 on Dec 31 and Jan 1, and a last payment of Jan 2: after monthly, due on the 18th, and daily again, Dec 31 stays and Jan 1 comes out. `set_up_paid_on` may be filled in where it was empty, with the date `last_paid_on` already has, when the other way of building moved the start in between, and it is kept. It only remembers the payment: one recorded that day with an interest part still moves nothing. The one exception is a start held back by added interest (INT-4.1a), which any save of Loan details releases. 2000000 at 7.25% daily, last paid Dec 31, not paying since Dec 17, that payment then deleted: interest **14699**, and still **14699** from Dec 17 after a save as monthly on the 16th and one back to daily. An unpaid figure typed for that payment's day stays with it. Interest another span added for days the set-up payment then covers again is taken out in the same step, including a row that runs past the new start, which is charged again from there, and the confirm names it. A new method or payment day works the start out the same way, from the set-up payment and the spans there now, as if the loan had been set up that way. A last payment inside a span covers no month due after it, so a monthly loan then starts the day after the last due date on or before it. That is worked out again when a span comes to hold the last payment or no longer does.

- **A new method or payment day** works out `accrue_from` again from `last_paid_on`, as if the loan had been set up that way. For a loan never paid, a monthly one starts from `first_due_on`, moved to the new payment day in the same calendar month, or from the day it was lent when that date isn't after it. A daily one starts from the day it was lent. Every payment and added row since then is read again under the new method. No figure we worked out is carried over. The unpaid figures the person typed stay. Payments made after `last_paid_on` and before the new `accrue_from` come off them: their interest reduces the figure, one that reaches principal clears it, and one inside a span leaves it. When a span set the start of a loan never paid, the figure has every payment before that start in it. When a new method or payment day moves the start later, every interest row booked or waiting since the old start that begins before the new one is taken out, even one that runs past it, and the new setup charges from the new start; the confirm names each row, a row that is cleared or reconciled refuses the change, and a skipped or deleted month stays that way. Rows that begin on or after the new start follow INT-6.15. A skipped or deleted row keeps its dates: the new setup charges nothing for the days it covered, and the month that runs past them is charged for the rest. When a span set the start of a loan never paid, it stays the start.
- **A new last payment or first due date** is setup again. The register's date counts. A last payment typed before one the register has is refused, and the message names the latest such payment. At setup every payment in the register counts for this. Later only those through the day the loan's interest is counted from do, or through the payment it starts from when that is later, so a typed date that no payment in the register contradicts can still be corrected to an earlier one. Example: with a payment on Jan 10 in the register, a last payment of Dec 16 is refused, so the 25 days between them (5589 on 1200000 at 6.8%) are not added. Added interest that ends before the new `accrue_from` stays as it is, added or waiting. A row the person retyped or cleared that ends before the start a new last payment gives stays as it is, whatever else the same save changes, because the new date makes it history and only the person removes it. A waiting one's `held` record gets its figure in `computed`, because those days can't be worked out again (INT-6.6). A row or waiting entry with days on both sides of the new `accrue_from` is worked out again from it, the one exception to "never worked out again" (INT-4.1a, INT-6.6), so it comes to the same whether or not it was added. A cleared or reconciled row refuses the save; a figure the person typed stays whole, and we say it covers days before the payment. On 1200000 at 6.8% over 365.25 days, not paid since Jan 10, with January added as 4915 and February's 6255 waiting, a last payment of Feb 10 with 447 unpaid leaves January as it is, February waiting at **4245**, and nothing added for the 447.
- **A typed unpaid figure** is all the interest unpaid just after a day D, including interest already added or waiting. Call it U. Each figure is a record of its own (INT-11). No row ever holds any of it. An adding span is any span that adds interest, the whole-transfers kind included.
  - **D** is the latest payment date the form shows when the figure is typed, or for a loan never paid the day interest counts from. It moves with the only payment on D, but never from on or after the Loan details date to before it, where it stops at that date; when that date is edited, showed D, and no payment is on D; and, for a never-paid figure, when the start of the adding span beginning on D is edited. Otherwise it stays.
  - **What is already unpaid.** *In the books*: uncovered added and waiting interest of rows ending before D and of earlier figures' entries, whatever their date. A stretch's last row for a part month, dated D, is in the books too, whole and at what it holds, whether it is ours, cleared, reconciled, kept or retyped: it is interest already added. *Still open*: days before D not in such a row, and what is left of a month a payment counted toward. A is both. Interest from before D that a row dated after D carries, or that a payoff's principal paid in its place, is in A, whether that row is ours, cleared, reconciled, kept or retyped. It is never more than the row holds plus what the payoff paid of it. The added interest counted in A is at most the balance at D with every booked row, without this figure's own entry or an entry for a figure about a later day, and never below 0. No payment on D covers the figure, except a never-paid one.
  - **Below A.** A figure never lowers a row. It changes nothing when an adding span covers D, or the next one has begun with no payment between D and its start.
  - **Entry.** When an adding span covers D or starts after it, the figure makes a typed entry: dated D, or when the loan was still being paid on D, the first day of the next adding span. It is `max(0, U - A - P)` rounded to `u`, where P is what payments after D and before that date paid of the figure. A payment's interest part pays the figure before any later month, and is counted in P even when the same payment pays the loan off. The payoff's principal can give the entry back only what that interest left of it. A figure still owing doesn't stop a payoff taking a month: it takes the month it would take with no figure (INT-4.2). That month's row is offered only what the principal paid beyond the balance and what was left of the figure, never more than its present amount.
  - **Next payment.** Otherwise, and until the entry's date arrives, what is unpaid beyond the books is `max(0, U - in the books)`, in place of what had built before D, lower or not. Later payments take it from there.
  - A figure whose entry exists or was deleted, or with a later last payment typed in Loan details, gives nothing to a payment. That later payment also covers the entry: none is dated after it, and one dated on or before it stays. The confirm says when a change causes either.
  - Of two figures about one day only the larger counts. A never-paid figure is not part of this.
  - An entry not yet in the books is matched against the register as other interest is (INT-6.8). It names no rates.
  - A setup or span save redoes a booked estimate (INT-6.15). A register change adds an entry that was 0, and otherwise offers Keep and Use, where 0 removes it and keeps the figure. A booked typed entry within `u` of what it now works out to stays as it is and is offered nothing, and every figure worked out after it counts it as it is, not at the new figure. A deleted entry returns only when a figure is typed. An entry dated on or before the last reconciliation waits (INT-6.5). A cleared or reconciled one refuses a change the person types. A counts what is in the books, so an entry used before an earlier row is offered another figure once that row is used, and every order ends at the same figures. 1200000 at 6.8% daily, not paying from Nov 1, with 3397 of principal and 6099 of interest paid on Dec 7 and 9782 typed for Dec 22: November is in the books at 3126 and offered 6707. Using the entry first makes it 6429, and it is offered **3119** once November is used. Using November first offers 3119 at once. Both end at 6707, 3119 and 9782 unpaid.
  - Marking a row cleared or reconciled, or removing the mark, by hand or by an import, never adds, removes or changes an interest entry by itself. Where it makes a different figure right, including an entry where there was none, we offer it. An entry where there was none waits, with **Add** and **Skip** (INT-6.9).
  - A cleared, retyped or kept entry is fixed at its amount E: payments before its date pay the figure only up to `max(0, U - A - E)`, and the rest of their interest pays days. Its difference from the worked-out amount is shown and added nowhere.
  - A balance that includes interest through D or later (INT-4.1g) holds the figure, which is not applied while it does.
  - The days before D in a row across it are our running figure while we can work it out, then `max(0, figure - the days from D on)`. A row holding the person's own figure, or an older one of ours, splits at D as ours does, and what it differs from our figure is shared by days: the days before D are our running number plus `(row - ours) x days before D / days the row holds`, rounded half away from zero, never below 0 or above the row. A row a payoff keeps above what it now works out to is split the same way. The days from D on take the rest. When our figure can no longer be worked out, it too is `max(0, figure - the days from D on)`. Nothing used to work out a typed entry reads that entry's own recorded amount.
  - Example. 1200000 at 6.8% daily, not paying from Nov 1, with 2 of interest paid Nov 3 and 447 typed for that day. We work November out to **6705**, and the running number before Nov 3 is 445. With our row, or one typed back to 6705, the days before are **445** and the entry **2**, and 6706 gives the same. Retyped to 6805 the days before are **452** and there is no entry, to 5000 they are **331** and the entry **116**, and to 9000 they are **598** and there is no entry.
  - It never changes how a recorded payment divides between interest and principal.
  - **Loan details** shows, at the latest payment date (the day interest counts from when never paid): uncovered typed entries, plus figures still in the next payment, plus other uncovered added interest for days before it, plus days before it not yet in a row, rounded to `u`. Where that is more than a figure the person is typing, they are told by how much. This line, and the one for a figure higher than the loan holds, shows only while they type a figure that differs from the pre-fill, not on opening.
  - Example. Rows Nov 30 6707 and Dec 31 6930 from Nov 1 at 6.8% on 1200000, 2000 paid Dec 16, U = 9000: A = **8060**, the entry is **940** on Dec 16 and December stays **6930**. With U = 8000 there is no entry, December stays **6930** and Loan details shows **8060**.
  - Example. A 1000 payment on Jan 10 that was all interest, U = 5000 for Dec 16, not paying from Jan 11: the entry is **4000** on Jan 11 and January **10507**. Deleting the payment offers **5000**.

## INT-12 Forecast, goals and the AI snapshot

- **Forecast, loans.** FC-2 uses the rate the payment flow would (INT-4.2), including future entries. A tracked `monthly` loan uses `rate_e8 / 1200000000`. A tracked daily loan uses the days since the previous payment, so the forecast and the payment flow agree. A loan on the balance projects payments as all principal and also projects its added interest as a non-cash expense that raises the debt, Without that, a deferred loan would look free. This is an exception to FC-3's "no non-cash changes".
- **Forecast, savings.** No separate projection of interest. Past interest on budget is already in the FC-1 income baseline, and adding ours would count it twice. Off-budget interest is not projected.
- **Goal ETAs.** Unchanged. Interest arrives in To Budget, not in a goal's envelope.
- **AI snapshot.** A tracked account carries its current rate and basis, its home or posting mode, and, under separate names that say estimate, unpaid interest and waiting entries with the date worked out. Balances exclude them. Booked rows still tagged carry `estimate: true`. The conventions block states that balances don't include estimated interest. Left-out accounts drop all of it (SNAP-0.8). With "percentages only", the estimate amounts are omitted.

## INT-13 Export and the trip back

| Format | What goes | Loss line |
|---|---|---|
| **Actual** | Booked rows as ordinary transactions. Twins of every table in INT-11. With note lines on (export-audit.md EXA-8, on `ws/export-audit`, not yet built), the loan line shows today's rate. For loans only, `veritas_account_meta.loan_rate_bps` also gets today's rate rounded to basis points for reading; the twin wins coming back | Actual doesn't show rate history or settings and won't add interest. They come back on import here |
| **JSON** | Every INT-11 table and field | None for this feature |
| **CSV** | Rows only | XL14 |
| **OFX** | Rows only. Interest rows are written with `TRNTYPE` `INT` (amends OEX-2.1) | XL14 |
| **YNAB** | Rows only. YNAB's loan rate is not set from the file | XL14 |

- **XL14** (fact) Interest rates and settings aren't in this file. Recorded interest is, as ordinary rows.
- **XL15** (fact) How many interest entries are waiting and so aren't in this file. In every format but JSON and Actual, whose twins rebuild them.

Edited in Actual: a booked row that was deleted marks its period rejected on import, so we never put it back. A changed amount or date wins and is the person's own figure (INT-3.6): it carries no estimate tag, and no recalculation offers to replace it. A dropped twin table loses rates and settings and keeps every row, with tracking off, so nothing is booked twice. Rows added in Actual are met by INT-6.8. A row typed or added there as interest has no record until marked (INT-7).

**A trip through Actual that drops the twin tables** would move added interest back out of Net profit. So the export writes the note `Veritas loan interest` on those rows, as VAL-11.2 does for value updates. An import that finds the note with no record gives how many rows look like added interest that Net profit doesn't include, and offers to restore the records, never silently. The note is the person's own text, then a space, then the marker, or the marker alone. An import that has the records takes the marker off. Restoring lost records takes it off too and keeps the person's text. A restored record's period runs through the row's date. A rebuilt record starts the day after the earlier record before it: the account's last record that ends before it, whatever its status. The first one on a monthly loan starts the day after the due date before its own, using the loan's payment day, or the row's day of the month when there are no settings. On a daily loan the first starts on the 1st of its month, or on the stretch's first day when that is later. With neither settings nor a label, the loan is treated as daily. `holds_from` and `holds_through` are left empty. If the file also lost the loan's settings, its interest stays off. If the note was removed too, nothing can tell, and Net profit for those months is higher than before.

Actual has no rate, loan or interest feature. It shows loans as off-budget accounts whose rows cannot be categorized (`reference/actual/packages/docs/docs/accounts/index.md:9`), and its bank matching needs an exact amount within 7 days (`reference/actual/packages/loot-core/src/server/accounts/sync.ts:943-974`). So an estimate that reaches Actual and then meets the bank's different figure there will appear twice. We can't prevent that from outside Actual. When tagged rows exist, the export notes give how many are estimates to check in Actual before a bank sync.

## INT-14 Tests the builder must write

1. INT-2.2's three figures, and `loan_rate_bps` 625 becoming 6250000.
2. Every row of INT-2.10, both directions, with no float in the code path.
3. Rate history: same-day replace, past and future dates, delete middle and only, 0% makes no row, no rate is not 0%.
4. S-1 to S-8 and S-10.
5. INT-4.4 and INT-4.5, every row: carried interest, the missed installment, a lender figure below ours leaving nothing carried, and a backdated rate leaving settled interest alone. The span rules of INT-4.1a, two spans, and 59677.
6. INT-4.6's six rows, July both ways, August 7159 simple and 7200 capitalizing, and capitalization writing no row.
7. No double count: a payment inside a span pre-fills interest 0; INT-4.7 lands on 1967306 whole against 1967315 split; INT-4.1e's 3128 and 6872, and the confirm above it; INT-10.6's payoff.
8. INT-10.6 in full: balance sheet, income statement, equity, cash flow and tax, before and after confirming, with all four ST-3 checks.
9. A rate added after the fact leaves every recorded figure on every past date byte for byte.
10. No estimate reaches any total: balance sheet, report cards, Actual cards, snapshot balances, tax buckets.
11. Daily run: twelve months at once; run twice; only the oldest answerable; a zero period noticed after a later deposit; undo then reopen; delete then reopen; close with a waiting entry and a final row; off then on; reconcile with a waiting entry; a changed interest day; every INT-6.8 match; a move on budget, savings and loan, with the preview's 12 rows and Income 3664.
12. Imports: INT-7.3 to 7.7, the 3664/3671 case, the same file twice, a possible match with no answer blocking the import.
13. Guided estimate: INT-8.2, 8.3, 8.4 (12315, then 10942 with 7.25) and every row of 8.5.
14. Export and import: Actual through the oracle's canonical dump with all tables equal; row deleted and row edited in Actual; twin dropped; JSON equal; XL14 and XL15 appear when they apply.
15. Overflow is an error at the largest balance and rate.
16. INT-4.2's pre-fill table and the two-week table, every row; a backdated rate reopening nothing; deleting the latest payment and an older one; a row on the balance deleted, skipped and edited to 113000, each leaving the next month at its own figure. Bills dated 1 to 15 days and 16 days before the due day, month after month with no blank; the two-week table as a bill; the smaller second bill. Missed dates paid together and one at a time, and in parts, on bill days 1 to 31, each ending on the same months as paying every date on time.
17. INT-4.1e's second payment: 3128, not 6255.
18. January waiting, switch to automatic: it still waits, February queues, both book in order; an interest day changed, then undone.
19. A monthly transfer into savings the size of the interest does not stop automatic; Yes sets the category.
20. A past span before a later payment with interest is accepted; a payment inside refuses it; the overlap warning; shortening and deleting a span, and the refusal on a cleared row.
20a. INT-4.1g both ways: what is said before saving is what is then added, the answer kept through an edit, changed and undone, and refused on a cleared row.
20b. A monthly loan due on the 15th, last paid on Dec 12 for Dec 15 with no interest part. A span from Dec 12 moves `last_paid_on` to Nov 12. Deleting it returns the settings and unpaid figure to what they were, and moving it to Dec 17 gives the same as setting it there first. Undo steps back through each. A typed unpaid figure stays. `set_up_paid_on` survives a trip through Actual and through JSON, and a file without it reads as before.
21. INT-10.6's Money flow 410590, RC-2.4 for January, the envelope breakdown summing to 79241 and Actual's cards unchanged by the records. A whole-transfer loan's interest is in Net profit exactly once. INT-4.1f both answers, undo, and no second question. Toast and sidebar count. The note marker trip. No statement note for interest. INT-10.2's caption at 45 and 46 days. The added-interest line: $69.26 and $123.06. No "(principal)" label.
21a. INT-4.10's 0, 0, 6926; INT-4.11's two accounts, the 5000 payment with carried 0 and with 1926, and a waiver ended without reviving forgiven interest.
21b. INT-4.10 on a monthly loan, 30000000 at 4.625%, due on the 1st. A 0% stretch from Feb 4 adds nothing on Mar 1, and one from Mar 1 adds 115625 for February. A first payment on Jun 1 or on Jun 5, entered before or after that day, gives the same rate history: Jun 1 carries 115625, Jun 5 carries 0 and then Jul 1 carries 115625. A stop on Feb 4 with a first payment on Feb 20 charges February 115625. A stretch from Feb 4 that was building when it began, with 0% entered later from Feb 20 or from Mar 1, adds 115625 for February. A change to 0% on Feb 4 with no span leaves February at 115625. INT-4.3's two Feb 28 figures, with a daily loan unchanged.
22. Keep removes the tag and nothing asks again. The 90-day question: once per gap.
22a. INT-3.6: no tag and no offer after Edit; the 3671 on Feb 1 example; a moved date keeps the period; an edited automatic row loses the tag; imports of an equal and a different figure; a monthly loan row edited low settles its month.
23. Every INT-11.1 row, with Dec 28 and Jan 5 on a monthly loan and a new loan's first due date. INT-11's 6288. Forgiven added interest giving 6926. The 0% entry setting the rate check.
24. **A model test**, random and seeded, beside the examples: payments (on time, early, late, missed, double, every two weeks, short, in parts, prepaid, whole, lender's figure above and below), spans, backdated rates and payments, edits, deletes, imports, reconciles, mode switches, a changed interest day and undo. It asserts that no month or day is charged twice (but for INT-7's stated limit), that interest booked plus what is owing equals the figures of the months covered when the pre-fill is accepted, that every past period is offered, and ST-3's four checks after each step.

## INT-15 Questions for Ryan

None open.

## INT-16 Changes to other specs when this is built

Written into the specs below on 2026-12-28.

- classification.md CLS-2 and CLS-4: source `offbudget_interest` on row 11; a new row before it for a loan row with an interest record (`expense`, `no_cash`). CLS-6: `noncash_interest` and net cash flow.
- statements.md ST-6 (add-back line), ST-8 (the Money flow pair), ST-10.8 (the no-envelope line). report-cards.md RC-1.8, RC-2.4, RC-2.5, RC-7.
- statements.md ST-1 and ST-10.1 (no interest footnotes, and "Debt paydown" without "(principal)"), ST-3 and ST-3.1 (the one loan caption is core-written and prints in PDFs), ST-4 (E5i and loans.md LN-13.1's line), ST-9.1 rule 2 and RC-3.1 with it (reads `loan_rate_bps`; it reads the other loan details and the stored kind instead, and migration.md wherever it relies on that rule), ST-11.6 (INT-6.12: the preview applies the income category to past interest rows before classifying, and counts them).
- valuations.md VAL-2.1 (INT-6.11), VAL-5.2 and VAL-5.4 (E5's three lines).
- debt.md DEBT-1, 3 and 4 (`rate_e8`, history, pre-fill), DEBT-2.1a (carried interest and INT-4.1e), DEBT-2.2's last sentence (we add the adjustment now), DEBT-2.6 (unpaid interest is now estimated beside the balance and can be added).
- forecasting.md FC-2 (finer rate, history, daily loans by days), FC-3 (INT-12).
- loans.md LN-5, LN-16, LN-17: bills.md BL-6 rules 2, 7, 8 (and its decided item 1) and 10 (part payments, occurrence amounts), BL-2 (editable split lines), BL-1 and FC-2; classification.md CLS-4.1 (the question in both directions).
- loans.md LN-3: bills.md BL-6 and forecasting.md FC-2 read the same split the payment writes. export-audit.md: XL16.
- import-export.md IMP-3.1 (INT-7.5) and IMP-6.5 (INT-7.3).
- tax-buckets.md TAX-8, report-cards.md RC-2.6 and RC-6 (with the added-interest line), snapshot.md SNAP-1 and SNAP-8, ynab-import-export.md OEX-2.1 and XL lines.
