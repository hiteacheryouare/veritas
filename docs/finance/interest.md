# Interest rates and automatic balances (issue #293)

Status: draft for issue #293. Owner: Fred. Builds on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-n), forecasting.md (FC-n), valuations.md (VAL-n), bills.md (BL-n), tax-buckets.md (TAX-n), import-export.md (IMP-n), ynab-import-export.md (XL-n) and report-cards.md (RC-n, on `ws/reports-r4`). Amounts are integer cents. Examples are made up. Sentences in quotes that a person would read are drafts for the content writer.

Decided by Ryan on 2026-12-26:

1. On interest day a savings account asks first. A person can switch an account to automatic.
2. Between payments a loan's balance stays principal, with "owed today, interest included" beside it as an estimate. A loan nobody is paying gets its interest added.
3. Credit cards are not in this version.

## INT-1 Definitions

| Term | Meaning |
|---|---|
| Tracked account | An account with interest settings (INT-11) and at least one rate. It is a **savings account** or a **loan**. |
| Savings account | An open account that ST-9.1 places as an asset, on or off budget, with no valuations (VAL) and ST-11 type other than `credit` or `loan`. |
| Loan | An off-budget account that RC-6.10 places as a loan. An on-budget loan is refused, with Move Off Budget offered (RC-3.1). |
| Rate entry | `(account, effective_from, rate_e8, basis)`. |
| `rate_e8` | The annual rate as a fraction times 100,000,000. 4.625% is 4625000. One basis point is 10000. |
| `basis` | `nominal` (the interest rate, what banks call the interest rate or APR on a deposit) or `apy`. |
| Interest day | The day of the month the lender or bank books interest, 1 to 31. 31, or a day the month lacks, means the month's last day. |
| Period | The days from the day after one interest day through the next interest day, both ends included. |
| Interest entry | A real transaction that books a period's interest. |
| Waiting entry | A period that has ended and that the person has not yet confirmed or rejected. It is not a transaction and is in no figure. |
| Unpaid interest | For a loan whose interest is paid by its payments: interest that has built up and that no payment has covered. It is an estimate and is never stored as money. |
| Owed today | Loan balance owed plus unpaid interest. An estimate. |

Not tracked in this version: credit cards, valued accounts, tiered rates, minimum-balance rules, deferred-interest promotions (INT-4.9), precomputed-interest loans and negative rates.

## INT-2 Rates and their history

- **INT-2.1 Entry.** A person types a percentage with up to 5 decimals, from 0 to 100. It is stored exactly as `rate_e8`, with its basis. Negative values and more decimals are refused.
- **INT-2.2 A basis point is not fine enough.** Mortgage rates move in eighths of a percent. At 4.625% on 30000000, one month is 30000000 x 4625000 / 1200000000 = **115625**. Stored as 462 basis points it is 115500, and as 463 it is 115750. Both are wrong by 125 every month.
- **INT-2.3 The old field.** `loan_rate_bps = n` becomes the first entry: `rate_e8 = n x 10000`, `basis = nominal`, `effective_from` empty. An empty date means "from the beginning" and only one entry per account may have it. Example: 625 becomes 6250000. DEBT-4 and FC-2 read the history, not the old field.
- **INT-2.4 Which rate a day uses.** The entry with the latest `effective_from` on or before that day. The effective day itself earns at the new rate. A day before the first dated entry, with no undated entry, has no rate. It accrues nothing and the screen says so. No rate is not 0%.
- **INT-2.5 Two on one day.** One entry per account per date. A second one replaces the first, as one undo step (as VAL-2.4).
- **INT-2.6 Past and future dates.** Both are allowed. A future entry applies when its date arrives. A past entry changes estimates, waiting entries and unbooked periods at once. It never changes a booked entry (INT-6.6).
- **INT-2.7 Deleting.** The entry before it now covers those days. Deleting the only entry turns tracking off, after a confirm.
- **INT-2.8 0%.** A valid rate. It accrues nothing and creates no zero-amount transaction.
- **INT-2.9 Checking a loan's rate.** A loan may ask every 1, 3, 6 or 12 months, or never (the default for a new loan is 12). "Still 6.25%?" Yes stores `rate_confirmed_on` and writes no rate. No opens a new entry. The reminder changes no number. It belongs on the existing "Update all values" sheet (VAL-12.4) as its own section (question 2, INT-15). Changing a savings rate is one field and Return, effective today unless the person picks another date.

### INT-2.10 APY, APR and the interest rate

The interest rate says how fast interest builds. APY says what a year of it comes to after compounding. With `n` compoundings a year:

- `APY = (1 + rate / n)^n - 1`
- `rate = n x ((1 + APY)^(1/n) - 1)`

`n` is 365 for daily compounding, and the number of payments a year (12, 4 or 1) when interest compounds only when it is paid. Regulation DD defines APY from interest earned over a term: `APY = 100 [(1 + Interest/Principal)^(365/Days in term) - 1]` ([12 CFR 1030 Appendix A](https://www.law.cornell.edu/cfr/text/12/appendix-A_to_part_1030)).

For a **loan**, we ask for the interest rate and never the APR. A loan APR includes fees and points, so it is usually higher than the rate interest builds at ([CFPB](https://www.consumerfinance.gov/ask-cfpb/what-is-the-difference-between-a-mortgage-interest-rate-and-an-apr-en-135/)). Draft copy under the field: "Use the interest rate, not the APR."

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
| Savings, on budget | positive, payee "Interest", an income category | row 12, `income` | Income, Net Profit and To Budget rise. Tax bucket of the category |
| Savings, off budget | positive, no category | row 11, `adjustment`, source `offbudget_interest` | Net worth and equity rise. Not Income, not Net Profit, not in tax totals |
| Loan | negative, no category | row 11, `adjustment`, source `loan_interest_added` | Debt and net worth change. Not spending, not debt paydown |

- **INT-3.1** The two sources are decided in `classify` (CLS-7) from the interest record (INT-11). No report decides for itself. A hand-typed row without a record stays `offbudget_revaluation`.
- **INT-3.2** The category for on-budget savings is chosen at setup and must be kind `income`. The default is the existing "Interest" category, whose starter bucket is `interest_income` (starter-categories.md). If none exists the person picks or creates one.
- **INT-3.3** A posted row is uncleared. While it is uncleared and its amount equals the figure we worked out, the register tags it "estimate", with the same marker and wording as forecasting.md FC-2. Clearing, reconciling, editing the amount or taking the bank's figure (INT-7) removes the tag.
- **INT-3.4** A waiting entry can be confirmed as it is, confirmed with the bank's figure typed in, or rejected. A typed figure is stored as the amount and carries no estimate tag once cleared. Rejecting writes no row and the period is never offered again, though the person can still book it from the account.
- **INT-3.5** Nothing here touches an envelope's budget. Interest on an on-budget account goes to To Budget by Actual's own math.

## INT-4 Loans

### INT-4.1 One home for a loan's interest

Each loan books interest in **exactly one** of two places at any date. This is what stops it counting twice.

| Home | When | How interest is booked | Veritas writes |
|---|---|---|---|
| **In payments** (default) | The person pays the loan and splits each payment | The interest part of the split, an `expense`, when paid (DEBT-2.6) | No interest row in the loan account, ever |
| **On the balance** | Nobody is paying (deferment, forbearance), or payments are recorded as one whole transfer | An interest row in the loan account on interest day | The row, asked or automatic |

- **INT-4.1a** The home is dated (`on_balance_from`, `on_balance_until`). For payments dated inside an on-balance span, the payment flow and FC-2 set interest to 0, so principal is `total - escrow - fees`. Rows outside the span are never added by us. Switching to the balance, the first row covers from the last payment date and includes any carried interest. Switching back, a last row dated `on_balance_until` covers the part period, and payments' interest builds from the next day.
- **INT-4.1b** Typing or importing an interest part for a payment inside the span, or an interest row in the loan account outside it, is warned: "This loan's interest is already counted another way." Nothing is blocked.
- **INT-4.1c** When a loan in payments gets no payment for 90 days, we ask once: "Not paying this loan right now? We can add its interest to the balance." We never switch by ourselves (question 3, INT-15).
- **INT-4.1d** A payment recorded as one whole transfer on a loan in payments takes the whole amount off the balance, which is too much. We offer to split it. We never split it ourselves. This includes bills that post on their own.

### INT-4.2 How a loan's interest builds

`base` for a day is the balance owed at the end of that day, less added interest that has not been capitalized (INT-4.6), floored at 0. Escrow and fees are never in it.

| Method | Interest |
|---|---|
| `monthly` (most mortgages) | Each payment carries `round_half_up(base x rate_e8 / 1200000000)` (DEBT-4 with the finer rate) |
| `daily_simple` (auto and student loans) | Each day adds `base x rate / days in year` |

For `daily_simple` a payment on day `P` covers the days from the previous payment date `P0`, included, to `P`, excluded: `P - P0` days. A servicer states it the same way, as principal times a daily factor times days since the last payment ([studentaid.gov](https://studentaid.gov/understand-aid/types/loans/interest-rates)). Day counts differ: CFPB describes [daily or monthly simple interest](https://www.consumerfinance.gov/ask-cfpb/whats-the-difference-between-a-simple-interest-rate-and-precomputed-interest-on-an-auto-loan-en-841/), [Chase](https://www.chase.com/content/dam/chase-ux/documents/business/autoloan-simple-interest.pdf) and others divide by 365, and [Edfinancial](https://edfinancial.studentaid.gov/payments-interest-and-fees) divides by 365.25. A regular mortgage payment carries 30 days' interest on the unpaid balance ([Fannie Mae F-1-09](https://guide-servicing.fanniemae.com/svc/f-1-09/processing-mortgage-loan-payments-and-payoffs)).

With tracking on, the payment flow **pre-fills** interest (unpaid carried plus the new days, or the month's figure), marked "estimate", and principal is the remainder (DEBT-2.1). The person's number wins. This replaces DEBT-3's "last payment's interest" and DEBT-4's "never pre-filled" for tracked loans only.

A payment covers interest first, then escrow, fees and principal (DEBT-2.1a, and Edfinancial's order for student loans). Interest not covered is **carried**, without interest on it: `carried = max(0, carried + interest built - interest paid)`. A payment with no identified interest part is assumed to have cleared it.

### INT-4.3 Owed today

For a loan in payments, under both methods, `unpaid = carried + round_half_up(base x rate x days since the last payment / days in year)`. For a loan on the balance it is the same without `carried`, counting days since its last interest row. `owed today = balance owed + unpaid`. With no payment yet, days count from `accrue_from`, and `carried` starts at the figure the person typed from a statement, or 0.

It is shown beside the balance as "About $X owed today, interest included (estimate)". It is in no total (INT-10).

### INT-4.4 Monthly loan, extra principal, mortgage with escrow

Mortgage: owed 30000000, rate 4625000, `monthly`. Payment 204000 = interest 115625 + escrow 45000 + principal 43375. Owed becomes 29956625. Expense 160625, debt paydown 43375. Next month's interest is **115458**.

Extra principal (auto loan below): a payment of 145000 on Feb 10 is interest 12315 and principal 132685. Owed 1867315. The next 28 days build **10385** instead of 10942. The extra changes nothing about the interest already due.

### INT-4.5 Daily simple auto loan, late, missed and short payments

Owed 2000000, rate 7250000, days of 365, payment 45000, last paid 2027-01-10. All dates 2027.

| Case | Interest | Principal | Owed after |
|---|---|---|---|
| On Feb 10 (31 days) | **12315** | 32685 | 1967315 |
| Then Mar 10 (28 days on 1967315) | **10942** | 34058 | 1933257 |
| Instead paid Feb 21, late (42 days) | **16685** | 28315 | 1971685 |
| Instead Feb missed, paid Mar 10 (59 days) | **23438** | 21562 | 1978438 |
| Instead 10000 paid Feb 10 | 10000 | 0 | 2000000, carried 2315 |
| then 45000 on Mar 10 | 2315 + 11123 = **13438** | 31562 | 1968438 |

A late fee is its own `fees` part. A missed payment adds no row: the balance stays 2000000 and "owed today" keeps growing.

For a `monthly` mortgage, two missed installments are each one month's interest on the unchanged balance: 2 x 115625 = **231250** when both are paid.

### INT-4.6 Deferment, simple and capitalized

A loan on the balance takes a row each interest day. Its `compounding` is one of:

- **simple**: the base leaves out added interest that no payment has covered yet. An optional `capitalizes_on` date ends that: from that day the base includes it. Capitalization writes no row, because the balance already holds the interest. It changes only what later interest is worked out on.
- **capitalizing**: the base includes added interest at once.

Payments made later cover uncapitalized added interest before principal, for the base only. They are still principal transfers in the books.

Student loan: owed 1200000, rate 6800000, days of 365.25, simple, deferred Jan 1 to Jun 30 2027, capitalizes Jul 1.

| Interest day | Days | Row | Added so far |
|---|---|---|---|
| Jan 31 | 31 | -6926 | 6926 |
| Feb 28 | 28 | -6255 | 13181 |
| Mar 31 | 31 | -6926 | 20107 |
| Apr 30 | 30 | -6702 | 26809 |
| May 31 | 31 | -6926 | 33735 |
| Jun 30 | 30 | -6702 | 40437 |

Owed on Jun 30 is **1240437**. July builds 7159 on the capitalized balance, against 6926 had it not capitalized. Unpaid interest on unsubsidized federal loans may capitalize at the end of a deferment ([Edfinancial](https://edfinancial.studentaid.gov/payments-interest-and-fees)). We never assume it does: the person sets the date from their servicer. A subsidized period is a 0% rate entry.

If the loan leaves deferment on Jul 1 and goes back to "in payments", the July payment's interest part covers July only. The rest of the payment is principal and pays down the 40437 already added, as `debt_principal`. That 40437 is **not** booked as interest again.

### INT-4.7 Payments recorded as whole transfers

The auto loan of INT-4.5 on the balance, interest day the 10th: the transfer of 45000 takes owed to 1955000, and the interest row of 12315 takes it to **1967315**. The balance matches the split exactly. The difference is only where the interest shows: here it is beside Net Profit (INT-10.3), not in spending, and debt paydown reads 45000 (RC-6.6). Splitting is the better record and the screen says so once.

### INT-4.8 A promotion at 0%

Owed 200000, `monthly`, rate 0 from the start, 12.99% (12990000) from 2027-07-01. June: no interest. July's payment: 200000 x 12990000 / 1200000000 = **2165**.

### INT-4.9 Deferred interest is not 0%

A "no interest if paid in full" offer can charge interest back to the purchase date ([CFPB](https://www.consumerfinance.gov/archive/blog/how-understand-special-promotional-financing-offers-credit-cards/)). Do not enter it as 0% and expect us to catch that. We don't model it. These are mostly cards, which are out of scope.

## INT-5 Savings

- **INT-5.1 Daily balance.** Each day earns on its end-of-day balance, counting rows dated that day. So money earns from the day it arrives and not on the day it leaves. A balance of 0 or less earns nothing that day. Regulation DD requires interest on the full principal each day, by the daily balance or average daily balance method, at no less than 1/365 of the rate ([12 CFR 1030.7](https://www.law.cornell.edu/cfr/text/12/1030.7)).
- **INT-5.2 Compounding.** `daily`: each day earns on the balance plus interest built so far in the period. `when_paid`: each day earns on the balance only. With `when_paid`, daily balance and average daily balance give the same result, because the average times the days is the sum of the days. So there is no balance-method setting.
- **INT-5.3 Paid.** Monthly, quarterly or yearly, on the interest day. The default is monthly on the last day, with daily compounding, which is what [Ally](https://www.ally.com/content/dam/pdf/bank/ally-bank-deposit-agreement.pdf) and [Marcus](https://www.marcus.com/content/dam/marcus/us/en/pdfs/Marcus_Deposit_Account_Agreement.pdf) describe.
- **INT-5.4 Day count.** `365` (default, leap day included, as Ally), `actual` (366 in a leap year, as Marcus, and allowed by 12 CFR 1030.7) or `365.25`.
- **INT-5.5 Rounding.** The period's total is rounded half up to a cent, once. The fraction is dropped, not carried. Banks differ: Marcus says it carries the fraction into the next month, so we can differ from it by a cent.
- **INT-5.6 Where a period starts.** `accrue_from` defaults to the day after the most recent interest day before today, so the first entry covers a whole period. Nothing earlier is booked unless the person picks an earlier date.
- **INT-5.7 Changing the interest day or frequency.** Periods always start the day after the last resolved period, so no day is counted twice or skipped.

### INT-5.8 Worked examples

Balance 1000000, APY 4400000 (rate 4306203), daily compounding, 365, paid monthly, unless a row says otherwise. 2027.

| Case | Period | Interest |
|---|---|---|
| S-1 January | Jan 1 to 31 | **3664** |
| S-2 Same, `when_paid` monthly (rate 4313684) | Jan 1 to 31 | **3664** |
| S-3 February after S-1 was booked (balance 1003664) | 28 days | **3321** |
| S-4 February after January was rejected | 28 days | **3309** |
| S-5 Opened empty, 1000000 deposited Jan 15 | 17 earning days | **2008** |
| S-6 +500000 on Jan 11, -300000 on Jan 21 | Jan 1 to 31 | **4514** |
| S-7 APY 4.00% (rate 3922282) from Jan 16 | Jan 1 to 31 | **3495** |
| S-8 February 2028, leap year, day count 365 | 29 days | **3427** |
| S-9 Same, day count `actual` | 29 days | **3418** |
| S-10 Balance -100 from Jan 11 on | Jan 1 to 31 | **1180** |

### INT-5.9 How close, and how we say it

With the right rate, day count and dates, expect a savings month to land within a few cents. It can be further off when the bank changed its rate without us hearing, held a deposit, books on a business day other than the interest day, or pays by balance tier. A loan's "owed today" can be off by about a day's interest or more (397 on the auto loan above). These are expectations, not measurements.

So we measure: each time the bank's figure replaces ours we keep the difference and show it, "Last month we were 7 cents low." Each figure carries one line saying how it was worked out: "4.40% APY on each day's balance, Jan 1 to 31." Draft copy for the word: "estimate".

## INT-6 The daily run

- **INT-6.1 When.** With the bills run, on opening the budget. A period is due when today is **after** its interest day, so the day's balance is final. The row is dated the interest day.
- **INT-6.2 Catching up.** Every due period since the last resolved one, oldest first, so booked interest is in the next period's balance. Waiting entries are worked out as if the earlier ones were accepted and are worked out again when one is rejected or changed.
- **INT-6.3 Never twice.** One record per `(account, period_end)`. The row and the record are written in one SQLite transaction. A record in any status closes the period.
- **INT-6.4 Ask or automatic.** Ask is the default. Automatic still asks, rather than books, when the interest day is on or before the account's last reconciled date, so a balanced statement is not unbalanced behind the person's back. After a catch-up we say what was added: "We added interest for 3 months."
- **INT-6.5 Undo and delete.** Confirming is one undo step, and undoing it removes the row and the record together. Undoing an automatic booking leaves the period **waiting** and it is not booked automatically again. Deleting an interest row marks the period rejected, so it never returns by itself.
- **INT-6.6 Later edits.** A booked entry is never changed by us. When an earlier transaction or rate changes what a period works out to, the account shows "With what's recorded now, January comes to $34.95. We recorded $36.64." with an Update button, offered only while the row carries the estimate tag. Example: after S-1 is booked, entering 4.00% from Jan 16 (S-7) offers 3495 and changes nothing until pressed.
- **INT-6.7 Closed and deleted accounts.** Nothing is booked, offered or left waiting (BL-6 rule 11). Before closing, we ask for the bank's final interest as a typed row. History stays.
- **INT-6.8 Off.** No more bookings or waiting entries. Booked rows stay. Turning it on again starts a new `accrue_from`. The gap is never filled unless the person picks an earlier date.

## INT-7 When the bank's own interest line arrives

One period must never hold both our figure and the bank's.

- **INT-7.1 Sure match.** A staged row is the period's interest when it is in a tracked account, has the right sign, is dated from 3 days before to 7 days after the interest day, and either has OFX type `INT`, or its payee or memo contains "interest", or its payee matches one the person matched before. This uses the type to offer a match, never to classify (IMP-2.1).
- **INT-7.2 Possible match.** Same sign and window, none of those signals, and within 50 cents or 10% of our figure. The review asks "Is this the interest?" with no default, and the import waits for an answer.
- **INT-7.3 Ours is booked and still an estimate.** Default for a sure match: **Use the bank's figure**. The row takes the bank's amount and date and is marked cleared, keeps its category, and stores the import id. No row is added. This differs from IMP-6.5, which keeps the entered amount, because the amount was our estimate and not the person's entry.
- **INT-7.4 Ours was edited or reconciled.** Link only (IMP-6.6). Nothing changes and the difference is shown.
- **INT-7.5 Waiting, or not yet due.** The imported row is added and the period is recorded as booked with it. The daily run then has nothing to do.
- **INT-7.6 Refusal.** Nothing is refused. A second interest line for a resolved period (a bonus, a correction) is added as an ordinary row after the review says one is already there. The same file twice is skipped by id (IMP-6.1).
- **INT-7.7 Loan files.** A loan in payments already takes interest from its payments. An interest row imported into its account defaults to **Leave out**, with "This loan's interest comes from your payments."

Example: we booked 3664 on Jan 31. The bank's file has +3671 on Jan 31, type `INT`. Result: one row of 3671, cleared, and February works out on 1003671.

Limit: a bank line with an unfamiliar name, imported after we booked, and more than 10% from our figure, is not recognized. Reconciling the account is the safety net.

## INT-8 The guided estimate

For an account whose rate the person doesn't know.

### INT-8.1 Steps

1. The person confirms a balance and its date `d1`. We pick the reminder: the day after the next interest day if they know it, else 30 days.
2. On the reminder they give the new balance and date `d2`, and either the interest line the bank shows or confirm that everything between is recorded.
3. We work out a rate. They accept it or not. Nothing is saved as a rate until they accept.

### INT-8.2 Savings

`interest = the bank's interest line`, or `B2 - B1 - rows dated after d1 through d2`. Money in and out between the two points is fine when it is recorded, because each day uses its own balance. A forgotten deposit reads as interest, so the second route always shows the figure and asks "Is this what the bank paid?"

The interest must be a whole period's: what arrives on Jan 31 covers the month, including days before `d1`. If no interest day falls between, say so: "No interest has been paid yet. Check again after the 31st."

`APY = (1 + interest / average daily balance)^(365 / days) - 1`. A figure rounded to a cent could have been anything within half a cent, so we solve at both ends and offer the shortest number inside that range.

Example: balance 1000000 all January, interest 3664. The range is APY 4.3996% to 4.4009%. We offer **4.40% APY**.

### INT-8.3 Compounding cannot be told apart

One payment is one equation with two unknowns, rate and compounding, so either fits. February on 1003664 comes to **3321** with 4.40% APY compounding daily and **3321** with a 4.314% rate compounding when paid. More months rarely separate them by more than a cent, which rounding swallows.

So we do not guess. We infer the APY, which is the same either way, assume daily compounding, and say: "We can't tell how often your bank compounds. It makes less than a cent's difference here." A frequency is stated as found only if exactly one candidate fits every payment given.

### INT-8.4 Loans

`interest = payments - escrow - fees - (owed1 - owed2)`, with owed figures from the lender.

`daily_simple`: `rate = interest x days in year / sum of daily base`. `monthly`: `rate = interest x 12 / base`.

Example: owed 2000000 on Jan 10, 45000 paid Feb 10, owed 1967315. Interest 12315. Daily simple gives 7.25%. Monthly gives 7.389%. **One payment cannot choose.** After a second, shorter month (Mar 10, 28 days) daily simple predicts 10942 and monthly 12114, which is decisive. Until then we offer both with "One more statement will tell these apart."

### INT-8.5 Results that make no sense

We offer no rate, and say why, when:

| Result | Message |
|---|---|
| Interest below 0 | "The balance grew less than the money you recorded. Something may be missing." |
| Interest of 0 | "No interest showed up between these dates." |
| Rate above 100% | "That would be more than 100% a year. Check both balances." |
| Two payments no single rate fits | "These two don't point to one rate. It may have changed." We offer the newest alone |

A savings rate above 15% or a loan rate above 40% is offered with "That's unusually high. Check the balances." These two limits are our own sanity checks, not market facts.

## INT-9 Rounding and integers

No floating point anywhere. Sums and products are checked, and an overflow is an error.

- **INT-9.1 Accrual unit.** Interest builds in units of 1/10,000,000,000 of a cent in a 128-bit integer. A day adds `round_half_up(base_units x rate_e8 / (100000000 x 365))` (366 in a leap year under `actual`, and `x 100 / 36525` for 365.25).
- **INT-9.2 To cents.** A booked period, an "owed today" figure and a payment's interest are each rounded half up to a cent **once**, at the end. Days are never rounded to cents.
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
| Unpaid loan interest | Beside: a caption on the loan's line. Not a liability line, not in totals | Ryan's decision, and it is an estimate that depends on a rate we may have wrong |
| Waiting savings entry | Beside: a caption on the account's line | Not confirmed |

Captions, on screen and in the PDF, for any as-of date, computed to that date:

- "Doesn't include about $X of unpaid interest (estimate, worked out {today})."
- "Doesn't include about $X of interest waiting for you (estimate, worked out {today})."
- "Includes $X of interest we worked out and your bank hasn't confirmed (estimate)." for rows still tagged under INT-3.3.

**Where principal only misleads.** A normally paid loan is out by less than one payment period's interest, which lender statements also show separately. It misleads when a loan is not being paid and has not been marked, after missed payments, and in totals a person reads as "what would it take to be debt free". The smallest honest fix is the caption above, plus INT-4.1c. When a balance sheet has at least one unpaid-interest caption, add under Net worth: "Loan balances don't include unpaid interest." No number is added there.

### INT-10.3 Net Profit and debt paydown

| Money | In Net Profit | In Debt paydown | Where else |
|---|---|---|---|
| Interest paid in a split | Yes, expense | No | |
| Savings interest, on budget | Yes, income | No | |
| Savings interest, off budget | No | No | Memo below |
| Interest added to a loan | No | No | Memo below |
| Payment that pays off added interest | No | Yes, as principal | |

The Net Profit report and the income statement print, **below Net income and outside the column**, when not zero:

- "Interest added to loans, not in net income: $X"
- "Interest earned in accounts off budget, not in net income: $X"

**Why not inside.** An off-budget row is not income or spending in Actual, and Veritas's figures match what Actual computes. Putting it inside would also break `net cash flow = net profit - debt paydown - savings`, since no cash moved. The cost of this choice is real and we say it: added interest is a true cost that Net Profit never shows, because paying it off later is debt paydown. The equity statement shows it (INT-10.5) and the memo names it (question 1, INT-15). Nothing is counted twice.

### INT-10.4 Cash flow

Added loan interest and off-budget savings interest move no money in a budget account, so ST-6 has no line for them and its closing still equals the on-budget balances. On-budget savings interest is cash and is in Net Profit, the operating line.

### INT-10.5 Owner's equity

The identity is unchanged: `closing = opening + E1 + E2 + E3 + E4 + E5 + E6 + E7`. ST-4's E5 is shown as up to three lines that sum to E5, each hidden when zero:

| Line | Rows |
|---|---|
| E5 "Changes in asset value" | source `offbudget_revaluation` |
| E5i "Interest earned off budget" | source `offbudget_interest` |
| E5d "Interest added to loans" | source `loan_interest_added` (negative) |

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
| CAR | 1967315 (caption: about 8206 unpaid interest) |
| Total liabilities | 3174241 |
| **Net worth** | **-873745** |

The caption's 8206 is 21 days (Jan 10 up to Jan 31) on 1967315.

| Income statement, January | |
|---|---|
| Income (400000 + 3664) | 403664 |
| Expenses (60000 + 12315) | 72315 |
| **Net income** | **331349** |
| Memo: added to loans / earned off budget | 6926 / 1832 |

| Owner's equity, January | |
|---|---|
| Opening | -1200000 |
| E1 | 331349 |
| E5i | 1832 |
| E5d | -6926 |
| **Closing** | **-873745** |

-1200000 + 331349 + 1832 - 6926 = -873745, the balance sheet.

| Cash flow, January | |
|---|---|
| Opening budget accounts | 1500000 |
| Net Profit | 331349 |
| Debt paydown | -32685 |
| **Closing** | **1798664** = 795000 + 1003664 |

Debt paydown card: paydown 32685, spending in the same payment 12315, owed on loans 3174241, down 25759 from 3200000 (32685 paid less 6926 added). Where your money went: spending 72315 + debt paydown 32685 = 105000, and 403664 - 105000 = 298664, the change in budget cash. Tax: interest income 3664.

**February, one entry booked and one waiting.** Pay +400000, groceries -60000, car payment Feb 10 = interest 12114 + principal 32886. HYS +1660, STU -6255. SAV's February interest of 3321 is waiting.

| | While waiting | After confirming (dated Feb 28) |
|---|---|---|
| CHK / SAV / HYS | 1090000 / 1003664 / 503492 | 1090000 / **1006985** / 503492 |
| STU / CAR | -1213181 / -1934429 | the same |
| **Net worth** | **-550454** | **-547133** |
| Income / Expenses | 400000 / 72114 | **403321** / 72114 |
| Net income | 327886 | **331207** |
| Equity: -873745 + E1 + 1660 - 6255 | -550454 | -547133 |
| Cash: 1798664 + E1 - 32886 | 2093664 | 2096985 |
| SAV caption | "Doesn't include about $33.21 ..." | "Includes $33.21 ..." until cleared |

**Paying off added interest.** Deferment ends Feb 28. On Mar 15 a 20000 payment has interest 3128 (14 days on 1200000, days of 365.25) and principal 16872. STU goes to -1196309. Expenses take 3128. The 16872 is debt paydown and covers the 13181 added earlier, which is not booked again: across the three months the loan cost 13181 (E5d) + 3128 (expense), each once.

### INT-10.7 Tax summary

- Interest income counts booked rows in an income category with the `interest_income` bucket, in the calendar year of the row's date, which is the day it was credited (TAX-1). Interest credited in January for December counts in January. The IRS treats interest credited to an account you can withdraw from as income when available ([Topic 403](https://www.irs.gov/taxtopics/tc403), read 2026-12-26).
- Waiting entries are not counted. If any are dated in the year, say "{n} interest entries are still waiting and aren't counted."
- If counted rows are still tagged estimate, say "Includes $X of interest we worked out. Check your bank's year-end statement."
- Off-budget savings interest is listed below the totals, as "Interest in accounts off budget, not in the total above" (January and February example: 3492). It is not added to a bucket.
- Loan interest reaches a bucket only when **paid**, as a split part whose category or tag has one. Added and unpaid interest never do. We add no bucket for it and say nothing about what is deductible. A payment that covers added interest is principal in our books, so: "Use your lender's year-end statement for interest paid." (TAX-8).

### INT-10.8 Report cards, custom reports, Sankey, Wrapped

| Surface | Booked savings interest | Interest paid | Added loan interest | Estimates |
|---|---|---|---|---|
| Where your money went | On budget: in income, not a part | Spending | In no part (add to RC-2.6) | Never |
| Debt paydown | No | "Spending in the same payment" | Raises Owed on loans. RC-6.6 line | One line under Owed on loans when its date is today: "Doesn't include about $X of unpaid interest (estimate)" |
| Net profit card | In income (on budget) | In expenses | Not included. The report carries the memo | Never |
| Bills, Goals | No change | No change | No change | Never |
| Sankey | Income source | Expense | Not a flow | Never |
| Custom reports | As the row it is | As the row | As the row | Never |
| Wrapped | Income, net worth line | Not a discretionary day (DEBT-6) | Net worth line only | Never |

**Actual's own cards and reports** read the rows exactly as Actual would, with no memo, caption or estimate. An Actual card that includes off-budget accounts will count an added-interest row as money out, because Actual does. We don't correct it.

### INT-10.9 Statement PDFs

"estimate" appears in the captions of INT-10.2, the tax summary notes of INT-10.7 and the register tag. No estimated amount is ever printed in a statement column as though it were recorded. Booked interest still awaiting the bank is in the column, because it is in the books, and its caption says so.

## INT-11 New stored fields

All native tables, each with an Actual twin (INT-13).

| Table | Fields |
|---|---|
| `account_interest` (one per account) | `account_id`, `kind` (savings, loan), `active`, `posting` (ask, auto), `interest_day` 1-31, `paid_every` (monthly, quarterly, yearly), `anchor_month` (quarterly and yearly), `compounding` (daily, when_paid, simple, capitalizing), `day_count` (365, actual, 365.25), `loan_method` (monthly, daily_simple), `category_id`, `accrue_from`, `unpaid_at_start`, `on_balance_from`, `on_balance_until`, `capitalizes_on`, `rate_check_months`, `rate_confirmed_on`, `remind_on` (guided estimate), `known_balance`, `known_balance_on`, `bank_payee_id` |
| `account_rates` | `account_id`, `effective_from` (null = from the beginning), `rate_e8`, `basis`. Unique on account and date |
| `interest_periods` | `account_id`, `period_start`, `period_end`, `status` (booked, rejected, waiting_after_undo, nothing), `transaction_id`, `computed`, `bank_amount`. Unique on account and `period_end` |

`loan_terms.rate_bps` is replaced by `account_rates` (pre-alpha, no upgrade path for Veritas's own copies beyond INT-2.3 for files from outside). No accrued money is stored. Everything estimated is worked out from rows, rates and settings.

Every change, including confirm, reject and rate edits, is one undo step.

## INT-12 Forecast, goals and the AI snapshot

- **Forecast, loans.** FC-2 uses the rate in effect on each payment's date, including future entries, with `rate_e8 / 1200000000` monthly. A loan on the balance projects payments as all principal and also projects its added interest as a non-cash change to the debt, not an expense, with "Includes estimated interest added to {loan}." Without that, a deferred loan would look free. This is an exception to FC-3's "no non-cash changes".
- **Forecast, savings.** No separate projection of interest. Past interest on budget is already in the FC-1 income baseline, and adding ours would count it twice. Off-budget interest is not projected.
- **Goal ETAs.** Unchanged. Interest arrives in To Budget, not in a goal's envelope.
- **AI snapshot.** A tracked account carries its current rate and basis, its home or posting mode, and, under separate names that say estimate, unpaid interest and waiting entries with the date worked out. Balances exclude them. Booked rows still tagged carry `estimate: true`. The conventions block adds: "Balances don't include estimated interest." Left-out accounts drop all of it (SNAP-0.8). With "percentages only", the estimate amounts are omitted.

## INT-13 Export and the trip back

| Format | What goes | Loss line |
|---|---|---|
| **Actual** | Booked rows as ordinary transactions. Twins `veritas_account_interest`, `veritas_account_rate`, `veritas_interest_period`. With note lines on (export audit EXA-8), the loan line shows today's rate. `veritas_account_meta.loan_rate_bps` also gets today's rate rounded to basis points for reading only; the twin wins coming back | "Actual doesn't show rate history or interest settings, and won't add interest. They come back when you import the file here." |
| **JSON** | All three tables, every field | None for this feature |
| **CSV** | Rows only | XL14 |
| **OFX** | Rows only. Interest rows are written with `TRNTYPE` `INT` (amends OEX-2.1) | XL14 |
| **YNAB** | Rows only. YNAB's loan rate is not set from the file | XL14 |

- **XL14** "Interest rates and interest settings aren't in this file. Interest already recorded is, as ordinary rows."
- **XL15** "{n} interest entries are waiting for you and aren't in this file." / "1 interest entry is waiting for you and isn't in this file." In every format but JSON and Actual, whose twins rebuild them.

Edited in Actual: a booked row that was deleted marks its period rejected on import, so we never put it back. A changed amount or date wins. A dropped twin table loses rates and settings and keeps every row, with tracking off, so nothing is booked twice. Before booking, the daily run also skips a period that already holds a row in the account's interest category (on budget) or a row with payee "Interest" in that account within INT-7.1's window, and offers it instead.

Actual has no rate, loan or interest feature. It shows loans as off-budget accounts whose rows cannot be categorized (`reference/actual/packages/docs/docs/accounts/index.md:9`), and its bank matching needs an exact amount within 7 days (`reference/actual/packages/loot-core/src/server/accounts/sync.ts:943-974`). So an estimate that reaches Actual and then meets the bank's different figure there will appear twice. We can't prevent that from outside Actual. Say it in the export notes when tagged rows exist: "{n} interest entries are estimates. Check them in Actual before syncing your bank."

## INT-14 Tests the builder must write

1. INT-2.2's three figures, and `loan_rate_bps` 625 becoming 6250000.
2. Every row of INT-2.10, both directions, with no float in the code path.
3. Rate history: same-day replace, past and future dates, delete middle and only, 0% makes no row, no rate is not 0%.
4. S-1 to S-10, and average-balance equals sum of days for `when_paid`.
5. INT-4.4 and INT-4.5, every row, including carried interest.
6. INT-4.6's six rows, July both ways, and capitalization writing no row.
7. No double count: an on-balance loan pre-fills interest 0; INT-4.7 lands on 1967315 either way; INT-10.6's payoff example.
8. INT-10.6 in full: balance sheet, income statement, equity, cash flow and tax, before and after confirming, with all four ST-3 checks.
9. A rate added after the fact leaves every recorded figure on every past date byte for byte.
10. No estimate reaches any total: balance sheet, report cards, Actual cards, snapshot balances, tax buckets.
11. Daily run: twelve months at once; run twice; undo then reopen; delete then reopen; closed account; off then on; reconciled date; changed interest day.
12. Imports: INT-7.3 to 7.7, the 3664/3671 case, the same file twice, a possible match with no answer blocking the import.
13. Guided estimate: INT-8.2, 8.3, 8.4 and every row of 8.5.
14. Export and import: Actual through the oracle's canonical dump with all tables equal; row deleted and row edited in Actual; twin dropped; JSON equal; XL14 and XL15 exact.
15. Overflow is an error at the largest balance and rate.

## INT-15 Questions for Ryan

1. **Should interest added to a loan be inside Net Profit?** Now: beside it (INT-10.3). Inside would be truer as a cost and would differ from Actual, add a non-cash line to net cash flow and change CLS-4. Recommendation: beside.
2. **Loan rate checks on the "Update all values" sheet?** Recommendation: yes, as their own section, which may call for a new sheet title.
3. **After 90 days without a payment, ask to add interest?** Recommendation: ask once, never switch by ourselves.
4. **Should interest in an off-budget savings account count as income?** Now: no, as in Actual, with memo lines. A household that wants it in Income can put the account on budget, knowing that changes its whole history.

## INT-16 Changes to other specs when this is built

- classification.md CLS-4 row 11: two more sources, `offbudget_interest` and `loan_interest_added`.
- statements.md ST-1, ST-3, ST-4: memo lines, captions, E5i and E5d.
- debt.md DEBT-1, 3, 4: `rate_e8`, rate history, pre-filled estimate for tracked loans.
- forecasting.md FC-2, FC-3: INT-12.
- tax-buckets.md TAX-8, report-cards.md RC-2.6 and RC-6, snapshot.md SNAP-1 and SNAP-8, ynab-import-export.md OEX-2.1 and XL lines.
