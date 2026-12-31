# Loans, their bills and their whole life (issue #293)

Status: draft for issue #293, 2026-12-27. Owner: Fred. Interest itself is in interest.md (INT-n). This file builds on it and on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-n), bills.md (BL-n), forecasting.md (FC-n) and valuations.md (VAL-n). Amounts are integer cents. Examples are made up. This spec says what facts a screen must make available and writes no copy. The content writer does, under `.agents/VOICE.md`, and a note or caption exists only where a person would misread a figure or act wrongly without it.

## LN-0 What we build and what already works

Each need is decided by the first of these that gives right numbers without the person doing arithmetic or knowing accounting: **Works today** (an existing tool), **Better tool** (a small general improvement), **Feature** (no general tool can, or people would get wrong numbers without noticing), **Later** (with an honest workaround).

| Need | Result | Where |
|---|---|---|
| Say that a bill pays a loan | Works today: the bill's payee is the loan account | LN-2 |
| A linked bill writes interest, escrow and principal | **Feature.** The split changes every time, and one transfer is wrong without any sign of it | LN-3 |
| Pay extra to principal | Works today, once LN-3 exists: the split | LN-4 |
| Pay ahead | Works today: Mark Paid and Skip | LN-4 |
| Aim money at interest | Nothing new | LN-4 |
| Pay or receive part of one date | **Better tool**, any bill or paycheck: rent, tuition, insurance, a paycheck that arrives in two parts | LN-5 |
| Change the amount of one date | **Better tool**, with LN-5 and almost free: a school fee, a yearly premium, one odd phone bill | LN-5 |
| One bill with several lines, loans among them | **Better tool**, any bill: phone and internet, rent with utilities, dues with a donation | LN-16 |
| Say what a transfer coming into the budget was for | **Better tool**: money back from savings or investments, a house or car sold, money a friend returns | LN-17 |
| Not paying, and interest doesn't grow | Works today: a 0% rate from a date | interest.md INT-4.10 |
| Subsidized and unsubsidized together | Works today: two accounts | interest.md INT-4.11 |
| Interest a repayment plan forgives | **Feature**, one choice on a rate entry. Nothing else stops it piling up unnoticed | interest.md INT-4.11 |
| A home, its mortgage and what you own outright | Works today: a filtered Net worth card (decided) | LN-7 |
| Buy with a loan, or already own | Works today | LN-8 |
| Escrow, shortage, refund, mortgage insurance | Works today | LN-9 |
| The loan moves to another servicer | Works today | LN-10 |
| Refinance, consolidate, borrow | Works once LN-17 exists: two moves and ordinary spending | LN-11 |
| Sell, trade in, total loss | Works today, except money coming to checking (LN-17) | LN-12 |
| Payoff, overpayment refund | Works today, the refund with LN-17 | LN-13 |
| Forgiveness, settlement, repossession | Works today. One label fix | LN-13 |
| Move a card balance | Works today | LN-13 |

Gaps in what exists today, which give wrong results and are fixed with this work:

- **LN-G1.** A bill whose payee is a loan posts one transfer (`crates/veritas-rules/src/posting.rs:648`, `:787`). With an expense envelope, the whole payment is Spending and the loan falls by all of it. LN-3 fixes it.
- **LN-G2.** The payment pre-fill takes the newest principal line in the loan, whatever its sign (`crates/veritas-session/src/loans.rs:283-313`). Money borrowed from the loan would be read as the last payment. It, and FC-2's reader, must require money out of the budget.
- **LN-G3.** A transfer from outside the budget into checking can't be given an envelope from the transaction sheet, so borrowed money and money back from savings can't be filed (LN-17).
- **LN-G4.** The transaction sheet loads every split line with `abs()` and gives it the parent's direction (`TransactionEditorModel.swift:89`, `:225`). A split with money in and money out, a paycheck with deductions for one (CLS-10), comes back with all lines one way and won't save unchanged. Each line needs its own direction.

## LN-1 What the money does

- Payments go to fees or accrued interest first and then principal (34 CFR [685.211](https://www.law.cornell.edu/cfr/text/34/685.211) for federal student loans; [CFPB](https://www.consumerfinance.gov/ask-cfpb/how-is-my-student-loan-payment-applied-to-my-account-en-605/)).
- Extra money on a student loan moves the next due date forward unless the borrower asks otherwise, and the servicer shows $0.00 due ([685.211](https://www.law.cornell.edu/cfr/text/34/685.211)(a)(3), [Edfinancial](https://edfinancial.studentaid.gov/how-payments-are-applied)). The money is still applied to interest, then principal, when it arrives.
- A mortgage servicer must apply money the borrower marks as extra principal at once on a current loan, and toward what is overdue first on a late one ([Fannie Mae C-1.2-01](https://guide-servicing.fanniemae.com/svc/c-1.2-01/processing-additional-principal-payments)). On FHA loans a part prepayment is applied as the borrower asks: as advance monthly payments, which let that many installments be skipped, or toward principal ([HUD Handbook 4000.1 changes, Mortgagee Letter 2025-06](https://www.hud.gov/sites/dfiles/OCHCO/documents/2025-06hsgml.pdf)). A prepaid installment is its scheduled principal and interest, held for that month (Freddie Mac [8103.3](https://guide.freddiemac.com/app/guide/section/8103.3), search excerpt).
- Auto lenders differ. Some credit extra to the next bill ([CFPB examination procedures](https://files.consumerfinance.gov/f/documents/201908_cfpb_automobile-finance-examination-procedures.pdf)).

## LN-2 A bill that pays a loan

**The link is the payee.** A bill or schedule whose payee is the transfer payee of a loan account pays that loan (FC-2). Bills, the loan, the forecast and interest all use this one test. There is no second field. A repeating schedule kept on the loan itself is not a linked bill. The forecast projects it as the one transfer it posts (forecasting.md FC-2), and Pause and Resume on the loan act on it.

- **What counts as a loan.** An account set or labelled as an asset (House, Vehicle) never does, whatever envelope pays it. An off-budget account labelled credit card is never split and never waits: one plain transfer. A line of credit is a loan that is not a mortgage.
- **Money coming in never pays a loan.** A line of an incoming bill that draws on a loan account (student aid, a line of credit draw) is one plain line: no interest, no escrow, and no say in which bill takes the interest. A paycheck deduction that pays a loan is money going out, but it is not split yet: also one plain line (known limit).
- **Already a transfer to the loan.** It is linked. Nothing to do.
- **Paid to a lender's name with an ordinary envelope.** Edit the bill and pick the loan account as payee (the list holds account payees, `crates/veritas-session/src/payees.rs:120`). From then on its posts are loan payments (LN-3). **No past row changes.** The person must learn that earlier payments stay as spending and are not in the loan's balance. That is true only of earlier payments that are not transfers into any loan, so it is shown only when the bill has some. A wrong balance is corrected with one entry in the loan account.
- **The envelope.** The bill's one stored envelope (or, with lines, the line's) is the **principal** envelope and must be a debt paydown envelope. If it is not, ask once with CLS-4.1's answer "Loan/debt payment". Interest and escrow envelopes are not stored on the bill (LN-3). Example: a 204000 bill in an expense envelope reads Spending 204000 and, as a transfer, lowers the loan by 204000. Split it is expense 160625 (interest 115625, escrow 45000) and debt paydown 43375.
- **Several bills, one loan** (monthly plus an extra). Each is linked. Each post is split in date order, and interest.md INT-4.2 keeps a month or a day from being charged twice.
- **One bill, several loans.** One bill with a line per loan (LN-16). A bill then pays a loan when its payee **or one of its lines' payees** is that loan.
- **The loan's stored payment disagrees.** The bill wins for dates and amount (FC-2). The stored payment is used only when no bill exists. A bill never changes a rate.
- **Unlinking** (payee changed back). Past splits stay. Later posts are ordinary spending and the balance stops falling, which the person is told before saving.
- **Paid off or closed.** A linked bill posts nothing while the balance owed is 0, and the payment that clears it offers End Bill. A last payment smaller than the bill posts the interest, the escrow and what is owed. A payment (Mark Paid, or a bank row put toward the date) that takes every loan the bill pays to 0 **settles the date**, with no rest still due, though it is less than the bill. Some loan the bill pays must have owed something at some point, so a loan with no balance ever entered settles nothing this way, while ordinary lines paid after the loan is cleared still settle the date. Ordinary lines on the bill must be paid in full too, or their rest stays due. The date's record, if one is needed, is set to what was paid. A closed account is already refused (BL-6 rule 11). A bill with several loans follows LN-16.

## LN-3 What paying a linked bill writes

Linking is the consent. **Mark Paid** and posting on its own both write the DEBT-6 split, never one whole transfer.

- **The parts** are the payment flow's own pre-fill for the amount and date: interest by INT-4.2 for a tracked loan, and otherwise FC-2's loan rule (the rate, else the last payment's interest), so the register and the forecast agree. Escrow is what was paid on **this bill's** last date paid in full, all its payments added together (with no bill, the last payment's), so a part payment never becomes the pattern and an extra bill never borrows the main bill's escrow. A row that paid more than one date is passed over. A payment of several dates takes one date's escrow for each. The interest and escrow **envelopes** are those of the latest interest and escrow lines paid to that loan. This replaces DEBT-3's last row. Interest is covered first (DEBT-2.1a) and principal is the rest, never below 0 and never above the balance owed. The balance owed counts every entry through the row's own date. If the loan's first debt is dated after that day (an account added partway through), use the balance on the first day it owes anything. Every part records its loan (`loan_id`, INT-11).
- **Which envelope a payment starts with.** An envelope remembered from an earlier payment or stored on a bill's line is proposed only when it can be chosen now: not deleted, not hidden, and not in a hidden group. Otherwise that line starts with no envelope. This holds for principal, interest, escrow and fees, in Move money, Record payment and Mark Paid, and for any fallback envelope. No other envelope is substituted. Saving needs an envelope for every part with an amount, so it stays off until one is chosen, and a bill that would post into one of these on its own waits. A recorded payment keeps its envelope, and a bill's stored lines are not rewritten until the person saves a choice. Only these four parts of a loan payment follow this rule. An ordinary bill, and any other line on a bill that pays a loan, still posts into an envelope that is hidden, as Actual does. Example: the last payment is 30000, principal 27000 and interest 3000 from the goal "Loan interest". The goal is closed and its leftover goes to Dining. The next payment fills 30000, the principal envelope and no interest envelope.
- **Mark Paid** opens the split with the typed amount, and every part can be changed.
- **On its own**, interest we worked out is tagged estimate (INT-3.3). On a loan with added interest not yet covered, that figure is only the new interest, and what is left after escrow and fees is principal, which covers the added interest (INT-4.1e). There is nothing to ask, so the date does not wait for this.
- **It waits instead** when we would have to guess badly: a loan with no rate and no earlier payment whose split is known (so an interest-free loan waits the first time only); a mortgage with no earlier split payment (escrow would land in principal); an interest or escrow part to write and no earlier line of that kind, with a live envelope, to take the envelope from, so a loan bill's first payment is normally Mark Paid; or a loan with escrow where the amount to post is not what the rows of the pattern (below) add up to. That last one is a new monthly amount, a date with its own amount, or extra paid last time. Posting would send a change in escrow to principal every month (a bill raised from 204000 to 209000 with 45000 kept). It shows as due, like a manual bill, and Mark Paid asks. **What the screen needs** for the last one is one fact that covers every cause, since we store no old bill amount to tell them apart: what this bill was last paid with and what it would post now (250000 and 204000). Known limit: someone who pays more than the bill every month without raising its amount is asked every month. The first-payment wait, with no earlier line to take an envelope from, is a separate case and has no two figures. Known limit: a prepaid installment marked paid on one date (408000 with 90000 escrow) makes the next Mark Paid open with 90000 escrow, and accepting it keeps it.
- **Which loans count as a mortgage.** The label `mortgage`, and a loan with no label or an unknown one (ST-11.10), since we can't rule escrow out. `student_loan`, `auto_loan`, `personal_loan`, `other_loan` and `line_of_credit` do not.
- **The pattern** is read per bill, so an extra-principal bill never borrows another bill's figures. It is all the rows of one of this bill's dates (which one is set out below, with `paid_from` from LN-5.1), passing over a date any of whose rows paid another date too, or that lies between the dates such a row was recorded for. A row linked to the bill with no payment record stands alone, under its own date. If the rows of the bill's latest date come to exactly what is about to post, that date is the pattern. A payment's split is known when it has recorded parts, or a payment record that is not `undivided` (LN-5.10); with such a record and no parts it is 0 interest and 0 escrow. An `undivided` row with no parts is unknown: it is never a pattern, for this bill or as the loan's latest payment, and a date any of whose rows is one is passed over, like a date whose row also paid another date. Spending lines nobody named are unknown, and never a pattern. A whole transfer with no recorded parts and no payment record (Actual posts them) is unknown too: pass over it for a mortgage, and for any loan with no rate. Once the bill has such a date, a payment made with the loan's Record payment and not linked to it changes nothing. A date is short when it came to less than the bill's `paid_from` now and none of it reached principal. Interest and escrow come before principal, so a date below today's `paid_from` that reached principal had all of both, as happens after the bill's amount goes up. The pattern is the bill's latest date that is at or above `paid_from` or reached principal. There is one exception. When that latest date is below `paid_from`, the latest earlier date paid at the bill's amount now is used instead: at or above `paid_from`, and no more than the most the bill's amount allows (the amount itself for an exact bill, the top of its range otherwise), so it carries nothing extra. So 204000 with 45000 escrow, raised to 209000, fills in **45000**. January 204000, then February closed at 180000, still reads January. January 250000 and February 204000, raised to 210000, reads February. A bill with none yet, or whose dates were all short, takes the loan's latest payment, other than those short dates, from any source that can say what is needed: on a mortgage one that carried escrow, on a loan with no rate one that carried interest, judged on all the rows of that payment together. So an extra-principal payment is never the pattern, whichever bill or command made it (after a 20000 extra on Dec 20, January's 204000 still reads **112425**, **45000**, **46575** from the payment before it). On any loan, a payment with no interest and no escrow line is not the pattern while an earlier payment to the loan has either. It is the pattern only when no payment to the loan ever had one. Rows that paid several dates are passed over. When there is no such payment, the bill's own short date is the pattern as a last resort. It fills in Mark Paid, but nothing posts on its own from it, because its escrow may be too small or missing. On a loan whose interest is tracked, a date that reached no principal is passed over the same way as a short one, and is the same last resort, because interest owed from before can take the money its escrow needed. A date is not passed over for this when its interest is no more than balance x rate x 31 / 365, the most one month can carry, as on a mortgage that pays only interest. For example, after an earlier payment with 45000 escrow: January given an amount of its own of 130000 and paid (112500 interest, 17500 escrow), then 204000 on February, has escrow **45000**, as it does when 334000 pays both together. A mortgage with no escrow therefore waits for a new bill's first Mark Paid. A bill that does not take the interest (several bills, one loan) never borrows it: its escrow starts at 0. With neither, escrow is 0, and a mortgage waits.
- **Interest before tracking** (until INT-4.2 is built; replaced by it). Money for a bill date belongs to the month the date falls in **before any weekend move** (a May 1 mortgage posted Apr 30 is May's, in the register and the forecast), and a payment with no bill date to the month of its own date.
  - **With a rate:** `month_interest = round_half_up(base x rate_bps / 120000)`. `base` is the balance owed when that month starts (today's, if it has not started), counting every entry dated before then, draws included, whatever order they were posted in, plus principal already paid by then for that month's bill dates. If the loan's first debt is dated later, `base` is the balance on that first day (a car loan added Dec 20 at 1200000 and 600 bps: December interest **6000**).
  - **A date's share:** `month_interest` less the interest already recorded for that month's other payments, floored at 0, split over the bill's dates in that month still to be paid (floor, leftover cents to the earliest, FC-2), less what this date's own parts already recorded, floored at 0. A payment with no bill date takes all that is left of its month.
  - **Several dates in one row:** the row's money is divided among its dates first (LN-5.4, LN-5.10), oldest first. Each date's money is then split on its own, as a payment of that date: the interest still due on that date, then the escrow still due on it, then principal. A date takes its own month's share of interest (or, with no rate, the pattern's interest) and one date's escrow, each less what earlier rows put on that date. No money reaches a later date's interest or escrow while an earlier date in the row is short of its amount. Money above the last date's amount is principal. The row records the sums. To find what an earlier row put on each of its dates, go through the rows that paid one date first, then those that paid several, earliest last date first, and give each date, oldest first, no more of the row's interest and escrow than that date's money covers and it still needs, with anything left to the last date. Each date is worked out as if the dates before it in that row had already been posted: what the row gives them is recorded, and they are no longer still to be paid. Two missed 204000 dates paid with 408000 at 450 bps: interest **225000**, escrow **90000**, principal **93000**. A 100000 bill on Jan 2, 16 and 30 with 112500 of January interest: 30000 on Jan 2, rest still due, is all interest; then 270000 on Jan 30 carries **82500**, so January is 112500.
    - **Paid in pieces:** the same mortgage, January and February. 30000 on January, rest still due, then 204000 on Feb 1, then 174000. The balance is then **29907000**, and March is interest **112151**, escrow **45000**, principal **46849**.

      | Row | Dates | Interest | Escrow | Principal | Still due after |
      |---|---|---|---|---|---|
      | 30000 | Jan | 30000 | 0 | 0 | Jan 174000, Feb 204000 |
      | 204000 | Jan 174000, Feb 30000 | 112500 | 45000 | 46500 | Feb 174000 |
      | 174000 | Feb | 82500 | 45000 | 46500 | nothing |
      | **Total** | | **225000** | **90000** | **93000** | |
    - **One row that covers part of the second date:** 300000 on both dates is interest **208500**, escrow **45000**, principal **46500**. The 108000 left is **16500**, **45000**, **46500**.
  - **With no rate:** the interest of the pattern, less what this date's own parts already recorded, floored at 0.
  - **Several bills, one loan:** only the bill paying the loan the most takes a month's interest (its amount times how often its repeat comes in a full year, however much of that is left), and bills paying the same share it. The others are principal. A bigger bill outranks a smaller one in a month it runs in, or in one of the two months before it starts if the smaller one will still be running when it does and has never paid any of this loan's interest. A bill's end is read from its own repeat. A one-time bill never outranks a repeating one.
    - A 204000 bill ending Jan 1 and a 230000 bill from Feb 1: January's interest goes to the 204000.
    - An extra 20000 from Dec 20 beside a 204000 bill from Jan 1: December's 20000 is all principal.
    - An old 204000 bill from Jan 1 with no end, and a 300000 bill from Jun 1: January to May stay with the 204000. It takes January to March because the new bill is more than two months off, and April and May because it has then paid interest. An old bill ending in April keeps January to April.
    - A 204000 bill from Jan 1 that ends Feb 1 still ranks as twelve payments a year, above a 20000 monthly extra, so February's interest is its own.
    - Known limit: an old bill still running when the bigger one starts, which has never paid this loan's interest as a bill (rows Actual posted carry no split), posts as principal, without waiting, what it pays in the two months before. Giving it an end date before the new one starts, or entering the interest on one Mark Paid, avoids it.
    - Known limit: an extra that starts three or more months before the main bill is treated as the main one until then. On a mortgage it waits for its first Mark Paid. On another loan with a rate it posts the interest.
  - **Limits:** a rate is whole basis points. Interest a month's payments do not cover is not carried to the next month.
  - **Example** (30000000 owed at 450 bps, 204000 due on the 1st, escrow 45000): interest **112500**, principal **46500**. The next month: 29953500 owed, interest **112326**, principal **46674**. A second bill of 20000 to the same loan is all principal, before or after the 204000.
- **A loan marked as not being paid.** Offer to pause the bill. If it posts, INT-4.1f asks.
- **Which interest a bill payment takes.** For a `monthly` loan **each date it pays takes the month it would have taken on its own**, and the payment takes any month due by its own date (INT-4.2). So a bill dated the 25th for a loan due on the 1st pays next month's interest, a two-week bill pays it from the last date before the due day, and catching up two dates at once takes both months. The dates a row pays come from LN-5.4, so nothing more is stored. With two equal bills on one loan, the one whose date comes first after one due day and before the next is the one that looks ahead. "The first payment of a date" means no live row has paid it yet, so deleting a part and entering it again still looks ahead.
- **The envelope.** Mark Paid offers to fund the principal envelope (DEBT-6 A.6). The offer starts unticked, so money is budgeted only when the person asks and an envelope they already budget each month is not funded twice. A post on its own funds nothing.
  - **Paid from a gift or tracked transit card.** The card's envelope already gives budget to the principal's envelope (wallet.md GC-2.4), so the offer and the write are the principal **less what the card's money covers of it**, budgeted once: what this command moves there for the principal, not for other lines filed in the same envelope. 500 to an ordinary line and 1200 of principal in one paydown envelope, 300 of interest, 1000 in the card's envelope: it gives 500, 300 and **200**, so 1000 is offered. Nothing is offered when that is 0. Examples, 2000 paid as 300 interest and 1700 principal: the card's envelope holds 5000, it gives 1700 and nothing is offered; it holds 1100, it gives 300 to interest and 800 to principal, and **900** is offered from To Budget; a card with following off gives nothing and 1700 is offered. When the principal's envelope is the card's own envelope nothing moves, but the card's money pays the principal where it sits, so it still comes off the offer: `min(principal, what the envelope can give, the card's balance)`, after earlier lines, as in GC-2.4, whether or not following is on. A card and its envelope both at 5000 paying 2000 of principal are offered nothing, and both end at 3000.
- **The schedule id goes on the row, the split parent.** Actual's paid check counts it (`reference/actual/packages/loot-core/src/shared/schedules.ts:180-183` reads with `splits: 'all'`, and `server/aql/schema/executors.ts:225-245` then keeps parents). In BL-6 rule 6 and FC-2's median the parent carries the whole. Paid in {month} shows 204000 for the example, once.
- One undo step: rows, part records, the bill payment record and the bill's next date.

## LN-4 Extra money and paying ahead

**Due** is the bill's amount for each unpaid date. Money above it is **extra**. We store no "target". Two different things happen to extra money, and each already has a tool.

**The split.** Extra goes to principal, after the interest and escrow that are due. This is what a daily-interest loan does with it whatever the due dates say (LN-1), and it is what a mortgage does with marked extra principal. A payment of 250000 on the 204000 example is interest 115625, escrow 45000, principal **89375**.

**The due dates.** The bill's next date stays due in full. This is the default, with no choice and nothing stored. It matches how daily-interest money is applied in every case, never claims a lender moved a date we haven't seen, and errs toward showing too much due, which is the safe mistake (BL-6). Someone whose statement shows nothing due skips the date.

**Paying ahead.**

1. **Daily-interest loan.** Mark Paid with the whole amount, then **Skip** the covered dates, or for a date covered in part, change its amount (LN-5). Skip already exists, leaves Left to pay, the reminders and the forecast (BL-6), writes no row and can be undone. Interest keeps building, and the next payment pre-fills all of it. One bank line matches one row.
2. **Mortgage with a prepaid installment.** The same, and enter the interest and escrow the statement shows, which covers both months. Example, 30000000 owed at 4.625%, 408000 paid, two installments:

| | Interest | Escrow | Principal | Owed after |
|---|---|---|---|---|
| Recorded as the statement shows | 231083 (115625 + 115458) | 90000 | 86917 | 29913083 |
| Left as the pre-fill (extra to principal) | 115625 | 45000 | 247375 | 29752625 |

The first is right if the lender advanced the due date, the second if it applied the money to principal. INT-4.2 takes 231083 as both months paid.

3. **Two separate payments** (early, on different days). Mark Paid again: the card has moved to the next date.

- **Prepaid interest** (row 1 above) is an expense on the day it is paid, like all interest paid (DEBT-2.6). No prepaid asset is kept. For tax, the lender's statement is the record (TAX-8).
- **Interest as a target** matters only where interest has been added and not yet covered, and INT-4.1e and INT-4.6 already decide it: the money is principal in the books and covers added interest first. Unpaid interest that was not added is taken first by the pre-fill.
- **The 90-day question** (INT-4.1c) is not asked while the loan's bill has its next date after today.
- **An extra payment that belongs to no occurrence** is recorded with the loan's Record payment, not Mark Paid, so no date is cleared. It links only if it matches the bill (BL-5 rule 13).
- **Federal repayment plans** treat interest differently when a payment advances the due date (INT-4.11).

## LN-5 Part of one date, and one odd amount

For every bill and paycheck. **Mark Paid and Mark Received pay by amount** (LN-5.4), which replaces "any linked payment clears the whole date" (BL-6 rules 8 and 10) for them, and for a row the bill's own rule links when several dates wait (LN-5.10). With one date waiting and a payment in full, nothing changes.

**Two records** (LN-6): an **occurrence** `(bill, date, amount, paid_from)` holds one date's own figures, and a **payment** `(transaction, bill, date, through, undivided)` says which date a row pays, in `through` the last date it paid when it was made, and in `undivided` that LN-5.10 counted the row but left a loan's payment without parts it may have (LN-5.10). Every row a bill posts, or Mark Paid or Mark Received writes, or LN-5.10 counts, gets a payment record. **The amount is always read from the row**: its total in the bill's direction, 0 if deleted or turned the other way. **Remaining** is 0 once the rows reach `paid_from`, and until then the occurrence's `amount` less what they pay.

**A date with no occurrence record** has no stated amount. It is judged as BL-6 rule 2 does, and a recorded row that counts also pays it in full, with or without the schedule id. So raising the bill from 150000 to 160000 leaves every past date paid. An occurrence record is written when:

- a part is paid and the rest stays due, at the amount the bill had;
- a row pays more than one date (LN-5.4): one on each, at the amount the bill had, or at what the date got when "that's all" closes it short;
- the date's amount is changed (LN-5.9);
- Skip lets a rest go (LN-5.2);
- a command on the transactions takes a paid date below paid in full (LN-5.7).

- **LN-5.1 When is it part paid?** `paid_from` is the least that pays a date in full: an exact bill, its amount; an About bill, its amount less Actual's 7.5% allowance (bills.md BL-2 example 2); a Between bill, its low end. `amount` is what Actual would post (`getScheduledAmount`: the stated amount, or FC-2's midpoint). Both are fixed when the record is written. Below `paid_from`, Mark Paid asks whether the rest is still due. **Preselected: still due** for money out, **that's all** for money in, so we never overstate what is coming (BL-6 rule 4). About 12000 with 5000 paid: remaining 7000, closed once the rows reach 11100. Between 4000 and 6000 with 2000 paid: remaining 3000, closed at 4000. A remaining amount is marked about when `paid_from` is below `amount`. A date given its own amount (LN-5.9) is exact: it is paid in full at that amount or more, whatever the bill's own kind.
- **LN-5.2 How long, and how it ends.** The rest stays due until it is paid or let go. **Skip** on a date with a part paid lets the rest go: it sets the occurrence's `amount` and `paid_from` to what was paid. The next date has already moved and stays. Ending or pausing the bill keeps the rest showing. Deleting the bill removes its occurrence records and no transaction; payment records are kept.
- **LN-5.3 The bill's next date** moves on at once, even when the row covers the date, when a payment leaves a date part paid, or when another date dated today or earlier is still waiting or was paid by the same row. It goes to the date after the last one the payment put money on. With no date after it, the schedule completes and any rest still shows. So does an earlier date still missed. Otherwise it moves as BL-6 rule 10 says. A part-paid date is held by its occurrence, so it **never posts on its own**, in Veritas or in Actual, and cannot be posted twice.
- **LN-5.4 Paying.** Mark Paid and Mark Received name the first unpaid date (BL-6 rule 10). The row pays that date first. What is above that pays other unpaid dates **already due** on or before the row's date, oldest first. It clears no date it puts no money on. It never pays a date still to come: money above is extra, and the next date stays due in full (LN-4). Each further part is another Mark Paid on the same date. **With several dates missed or due, Mark Paid starts on the card's total** (what remains on all of them) and names the dates the typed amount pays. So one payment no longer clears every missed date whatever its amount, which replaces BL-6 rule 8's sentence and its decided item 1. A row the bill's rule links is counted the same way (LN-5.10). With one date waiting and a payment in full, everything is as BL-6 has it, except that a late payment dated inside the next date's window moves that date and drops the schedule id (LN-5.5).
  - **Post Today and Post for {date}** write what remains on the card's date and pay only that date.
  - **When the loan runs out first.** A date takes at most its interest, its escrow, its ordinary lines and what the bill's loans still owe. Once they owe nothing, a further date takes only the first three. So the card's total pays every date in it and the loan ends at 0. A date that took all it could is paid in full, and its record is set to what it took. A 450 bps mortgage owing 40000, with 204000 dates of Jan 1 and Feb 1 both missed and escrow 45000, asks for **130300**: January takes 85150 (150, 45000 and 40000 of principal), February 45150 (150 and 45000), and nothing is left due. With dues or a second loan on the bill the same holds, in any line order: a loan never takes more than it owes, and never loses a month's interest or escrow because another line has money over. Known limit: a smaller payment that already brings the loan to 0 can leave a later date waiting at its full amount. Mark Paid opens on 0 there, and Skip lets it go.
  - **"That's all"** closes the one date the row leaves short. Dates it puts nothing on stay waiting.
  - **Above the total of all dates due**, the extra belongs to the last date paid: on a bill with lines it goes to the remainder line, and on a loan to principal.
  - A row's money counts for its dates oldest first, so lowering it reopens the newest. A 32000 row for four 8000 dates, lowered to 20000, leaves **12000**.
  - A row pays its own date and recorded dates up to its `through`. Correcting the row's date afterwards changes neither. Within a row, its own date comes first, then the others, oldest first. Between rows, the one whose `through` is earliest goes first, and a row with none before them all, so money that can only go to early dates is never crowded out by money that can go later. Rent 150000 due Jan 1, Feb 1 and Mar 1, with 90000 paid on January, then 150000 and 150000 on Mar 5: **210000** is left after the second payment and **60000** after the third. The far side of a transfer a bill payment made is the same money and pays no date. A 32000 row for Dec 3 to 24, redated from Dec 24 to Dec 23, still pays Dec 24.
  - A typed amount of 0, or in the wrong direction, is refused. Skip is how a date is let go.
  - **Example** (bills.md example 3: Cleaner 8000, missed Dec 3, 10, 17, due Dec 24, each row dated Dec 24).

    | Mark Paid | Dates paid | Next date | Schedule id | Left to pay | Paid in December |
    |---|---|---|---|---|---|
    | 8000 | Dec 3 | Dec 10 | no | 32000 | 8000 |
    | 5000, still due | 3000 left on Dec 3 | Dec 10 | no | 35000 | 5000 |
    | 5000, that's all | Dec 3, closed | Dec 10 | no | 32000 | 5000 |
    | 12000, that's all | Dec 3, and Dec 10 closed with 4000 | Dec 17 | no | 24000 | 12000 |
    | 32000 | Dec 3 to 24 | Dec 31 | yes | 8000 | 32000 |
- **LN-5.5 The schedule id** goes on the row unless the row is dated inside the paid window of a date still waiting that it does not pay in full or close, which would make that date look paid to us or to Actual. After a move, that is the new next date or a later one. A part-paid date already behind the next date doesn't count. The rule is the same for a row counted under LN-5.10, on both legs of a transfer. Rent due Jan 1, 90000 paid Jan 1: the next date is Feb 1, whose window starts Jan 30, so the row **keeps** the id. The same row dated Jan 30 goes without it. The payment record links it either way.
- **LN-5.6 Figures.** Left to pay and Still coming in take the remaining, missed once the date has passed. Paid in {month} takes each part on its own date. The bill's card shows remaining, with how much is paid. The calendar shows the date with its remaining. The forecast takes the remaining, due now if past (FC-2). Reminders (BL-1) include it. FC-2's median for About bills reads a date's parts as one amount, and a row that paid several dates as one amount for each. A part is a payment, so the 90-day question restarts from it. Known limit: Left to pay counts a date's whole rest, including a share for a loan that needs less or nothing, so it can read higher than what Mark Paid opens on. Paid in {month}, the last payment (BL-6 rule 9) and the median take recorded rows with or without the schedule id.
- **LN-5.7 Undo, edit and delete.** Each action is one undo step. Deleting a row, or lowering its amount, raises the remaining, including on a date a bill posted in full on its own. That is how to say only part left the account. Deleting every row leaves the whole date due.
  - **On a date with no record**, the same step writes one, at the bill's amount and `paid_from`, when an edit takes the date from `paid_from` or more to below it, or when its last recorded row is deleted or turned the other way and no other linked row covers it. Lowering a payment that was already short ("that's all") writes none: the date stays settled. Phone 6500, its row lowered to 4000: **2500** remains. Paycheck About 240000 settled with 150000, corrected to 149000: nothing more is coming; deleted, the whole 240000 date is waiting again.
  - Deleting an account or a bill writes none.
  - **Correcting a row's date** changes no date it paid, and the same step keeps Actual from posting that date again. When the bill's next date is paid by our records and no row with the schedule id is in or after its paid window any more, the next date moves to the first one that isn't paid, or the schedule completes when none follows. A row moved into the paid window of a later unpaid date drops the id (LN-5.5). Rent posted on its next date Feb 1 and redated to Jan 29: the next date is Mar 1. Resuming a bill and editing its dates do the same.
  - Known limit: after a bill's amount is raised, lowering an older full payment on a date with no record does not reopen it, because the old amount is not stored.
  - Known limit: a row lowered in Actual and brought back is not noticed on a date with no record, which still reads paid.
- **LN-5.8 Imports.** A bank row equal to a remaining amount is offered as that payment, whoever it names, unless the bill's rule links it. For a bill that moves money to another account, a rule link does not stop the offer when the row keeps the bank's payee, since nothing reaches the other account. A smaller row with the bill's payee and account, within its date window, is offered as part of it. A rest is never paid down without the person. A row the bill's rule links today still links, as does a linked row made in Actual or typed. What it clears is LN-5.10, or, where that doesn't apply, what BL-6 rule 2 clears among dates with no record. A date with a record is paid by its payment records, with one exception. A date no payment record names (only its own amount was changed) is also paid by a linked row with no payment record dated from its paid-window start to the day before the next date's window starts, never ending before the date itself, and with no end after the bill's last date; a row pays one such date, the earliest. So Rent given 120000 for Feb 1, then posted by Actual at 150000, reads paid. A date Actual skipped cannot be told apart: it stays due until the person skips it. Accepting an offer writes the same payment record as Mark Paid, and a smaller row asks LN-5.1's question with the same preselection. A row for a bill that moves money to another account (savings) links to the row that account's own file already brought in, instead of writing a second one: the opposite amount, no more than 4 days apart, the nearest. A row that already has an envelope or a bill link is not taken. A payment to a loan (a bank row put toward the bill, Mark Paid, a post, or Record payment) joins a transaction already in the loan's account instead of adding a second one. That transaction must be money in; not linked, filed or split; no more than 4 days from the payment; and equal to the principal the payment comes to when divided as if it weren't there. If two or more fit, we ask, and a post made on its own waits. Known limit: if the lender's figure differs from our principal by even a cent, or shows the whole payment, it is not joined and the loan is credited twice until the person makes the principal in Mark Paid match or deletes the lender's row.
- **LN-5.9 One odd amount.** A coming date's amount can be changed. It is the same occurrence record with no payment yet, and `paid_from` equals the typed amount: a figure the person gave is not "about", whatever the bill's kind. It posts, forecasts and totals at that amount. If the bill's dates are edited so the date no longer exists, a record with no payment is dropped. Which bank rows the bill's own rule links is unchanged, as in Actual. What a linked row counts for is LN-5.10.
- **LN-5.10 A row the bill's rule links** (Ryan, 2026-12-27). Such a row clears only the dates its amount covers, oldest first, not every missed date. Actual clears them all. This departs from it on purpose.
  - **When it is counted.** Once, at the moment a row gains the bill's schedule id in Veritas: typed, imported (CSV, OFX, QFX or any bank file), linked by an edit, or by rules applied to existing rows. All of these must hold:
    1. two or more dates are **waiting**: unpaid dates, part-paid ones included, whose paid window has started by the later of the row's date and today;
    2. the row is dated on or after the paid window start of the oldest of them;
    3. the row goes in the bill's direction and has no payment record.
  - **With one date waiting nothing changes**: nothing is recorded, and the row clears what BL-6 rule 2 clears, whether it is a little under or over, About bills included.
  - **Which dates.** The oldest waiting date first, then further ones whose paid window has started by the row's date, so none still to come. This window, not the date itself (LN-5.4), because the row clears it today.
  - **How much each takes.** A date takes what remains on it. But when what is left of the row is no more than the most the date could cost (Actual's upper end: exact, the amount; About, 7.5% over; Between, the high end; a date's own amount, that amount), the date takes all of it, so a slightly higher bill never puts a sliver on the next. Anything above the last date the row can pay stays on that date (LN-5.4).
  - **A date left short.** Nobody is there to ask, so LN-5.1's preselection answers: money out, **the rest stays due**; money in, **that's all**. A date is paid in full at `paid_from` or more, as always.
  - **What is written**, in the same undo step: the payment record (first date and `through`), the occurrence records LN-5 lists (a rest kept, or several dates paid) and no others, the next date (LN-5.3), and the schedule id only where LN-5.5 allows it. A date the row puts nothing on gets no record and no change.
  - **The row itself is not rewritten** beyond that: its lines and envelopes stay as the rules wrote them. A loan bill's row is split for the dates it pays, as LN-3 splits several dates in one row, **only when it is counted here** (two or more dates waiting) **and its split is known**. Otherwise it stays as written, with one date waiting as before. A gift or tracked transit card's set-asides run on the row as this rule leaves it (wallet.md GC-2.5).
  - **Undivided.** A loan bill's row that is counted but left without its interest and escrow parts, when we can't say there are none, is marked `undivided` on its payment record. That covers a split we don't know (LN-3 would wait), a principal that could be more than one transaction (we would ask), and lines we can't write (the row is the other side of another split, or an envelope is missing). The record stays, because it counts the dates.
  - It is not `undivided` when we divided it, when the worked-out split is known to have no interest and no escrow, or when the person confirmed it as principal only in Mark Paid. Parts recorded on it later count as usual.
  - Mortgage, no rate and no earlier split payment, 150000 posting on its own, January and February waiting, a whole 150000 transfer linked: January is counted, the row is `undivided`, March **does not post** and Mark Paid does not open on 0 interest and 0 escrow as if they were known.
  - **Several rows.** One import counts its rows by date, then larger first, each seeing those before it, so the order in the file doesn't matter.
  - **Afterwards** LN-5.7 applies to a row with a record: lowering or deleting it brings the rest back. Raising it or changing its date pays no new date (`through`). A row with a record is never counted again, and rules applied again don't put back an id LN-5.5 left off. Unlinking it removes the record.
  - **Never counted:** rows already linked before this rule, rows linked in Actual and imported with the budget, and opening or restoring a budget. They clear what they cleared. A row the person accepts an offer for (LN-5.8) is counted by that answer instead.
  - **What to expect.** A missed date nobody recorded now stays until it is paid or skipped, and the next payment counts toward it first.
  - **Known limit:** rows imported in separate files out of date order can count for less. A row dated before the window of the oldest date still waiting pays nothing.
  - **Known limit:** Add Money pays the bill that reloads a card (wallet.md GC-3.5) unless there is a fee. With a fee it writes a split (GC-3.2), which the bill's rule doesn't match, so the bill stays due, as it does after a typed split.

  Rent exact 150000 due on the 1st, set to be entered by hand, January to March missed, today Mar 5, horizon Mar 31. Each row is dated as shown and linked by the bill.

  | Row | Paid | Next date | Schedule id | Left to pay |
  |---|---|---|---|---|
  | 150000, Mar 1 | January | Feb 1 | no | 300000 (Feb, Mar) |
  | 150000, Jan 1 | January | Feb 1 | yes | 300000 |
  | 300000, Mar 1 (linked by hand) | January, February | Mar 1 | no | 150000 |
  | 225000, Mar 1 (by hand) | January, 75000 of February | Mar 1 | no | 225000 |
  | 100000, Mar 1 (by hand) | 100000 of January | Feb 1 | no | 350000 |
  | 450000, Mar 1 (by hand) | January to March | Apr 1 | yes | 0 |
  | 500000, Mar 1 (by hand) | January to March, 50000 extra on March | Apr 1 | yes | 0 |
  | 150000 on Jan 1, Feb 1 and Mar 1 in one file, any order | all three | Mar 1, Apr 1 after the daily run | Jan yes, Feb yes, Mar yes | 0 |
  | 150000 on Mar 1, then that row deleted | none | Feb 1 | row gone | 450000 |

  Other cases, two dates waiting (January and February), row dated Feb 1, today Feb 3, horizon Feb 28.

  | Bill | Row | Result | Next date | Schedule id | Left to pay |
  |---|---|---|---|---|---|
  | Power About 12000 | 12500 | January. No sliver on February | Feb 1 | no | 12000 |
  | Same | 11500 | January (floor 11100) | Feb 1 | no | 12000 |
  | Same | 24000 (by hand) | January, February | Mar 1 | yes | 0 |
  | Rent 150000, February given 120000 | 150000 | January | Feb 1 | no | 120000 |
  | Rent 150000, 90000 already paid on January | 150000 | 60000 closes January, 90000 toward February | Mar 1 | yes (the part-paid date is behind the next date, LN-5.5) | 60000 |
  | Phone 6000 and internet 8000, bill 14000 | 14000 | January. The row keeps its two lines | Feb 1 | no | 14000 |
  | Paycheck About 240000 | 150000 | January closed at 150000. February still waiting | Feb 1 | no | Still coming in 0, February counted as 1 missed |
  | Mortgage 204000, 30000000 at 450 bps, escrow 45000 on an earlier payment | 204000 | January: 112500, 45000, 46500 | Feb 1 | no | 204000 |

  On a bill that posts itself, the dates a file's rows did not cover post as usual, in Veritas and in Actual.

| Case | Result |
|---|---|
| Rent 150000 exact, 90000 paid Jan 1 | Remaining 60000, due Jan 1. Next date Feb 1 |
| Then 60000 on Jan 15 | Paid. Paid in January 150000 |
| Then the 90000 row is deleted | Remaining 90000 |
| Instead, the first 90000 is corrected to 40000, nothing else paid | Remaining 110000 |
| Skip after 90000 | Occurrence amount 90000. Nothing due. Next date stays Feb 1 |
| 250000 on a 204000 bill due Feb 1, paid Feb 1 | February paid, 46000 extra. March due in full |
| Power About 12000, 11500 paid | Paid in full (floor 11100) |
| Paycheck About 240000, 150000 arrives | Preselected that's all. If kept: 90000 still coming |
| Loan bill 204000, month's interest 115625, paid 100000 then 104000 | First: interest 100000, escrow 0, principal 0. Second: interest 15625, escrow 45000, principal 43375. The same totals as one payment |
| Same bill, 130000 on Jan 25 and 74000 on Feb 1 | 115625, 14375, 0, then 0, 30625, 43375. March pre-fills 115458, escrow **45000**, principal **43542** |
| Bill 204000 on the 1st, February missed, Mark Paid Mar 1 starts on 408000 | Interest 231250, escrow 90000, principal 86750. April posts 204000 on its own with escrow 45000, the catch-up row passed over |
| Bill 204000 on the 25th, Dec 25 missed, both dates marked paid on Jan 25 (408000) | January and February: interest 231250, escrow 90000, principal 86750 |

The loan rows use 4.625%, which needs INT-4.2's finer rate. At 450 bps the same two payments give 100000, 0, 0 then 12500, 45000, 46500, or 112500, 17500, 0 then 0, 27500, 46500. The two rows that start on 408000 give 225000, 90000, 93000.

For a loan, each part is split on its own: interest still due first, then the escrow not yet paid for that date, then principal (DEBT-2.1a). A mortgage servicer may hold a part payment unapplied until a full one accumulates ([12 CFR 1026.36(c)(1)(ii)](https://www.law.cornell.edu/cfr/text/12/1026.36)). Our books show the money paid; the lender's statement may lag.

## LN-6 Stored data, undo and exports

All native, each with an Actual twin, schema 12.

| Table | Fields | For |
|---|---|---|
| `bill_occurrences` | `bill_id`, `date`, `amount`, `paid_from`. Unique on bill and date | LN-5 |
| `bill_payments` | `transaction_id`, `bill_id`, `date`, `through`, `undivided` | LN-5 |

Lines (LN-16) are stored in the bill's rule, where Actual keeps them. No new field.

**What Actual sees.**

- A linked bill is an ordinary schedule with a transfer payee, and our rows are ordinary rows. Actual's own posting of it writes **one whole transfer** (XL16). Coming back, INT-4.1d offers the split.
- **A part-paid date** reads as paid: Actual has moved on and does not show the rest (XL17). Of several dates waiting, each one a payment put money on reads as paid, and the first it put nothing on still shows as due, since the row then has no schedule id (LN-5.5).
- **A date with its own amount** shows and posts at the usual amount (XL18).
- A lost twin drops the records and keeps every transaction and next date. Remaining amounts are then gone, which XL17 must say.
- XL16 to XL18 are facts the export summary carries, when they apply: Actual posts a loan bill without splitting interest; Actual counts a partly paid date as paid; Actual uses the usual amount for a date you changed. Add them to export-audit.md.

**Oracle cases.**

1. A linked bill paid in Veritas with its split, the schedule id on the parent: Actual's schedule run posts nothing.
2. A linked bill not yet paid: Actual posts exactly one transfer.
3. A part-paid date, early and on time: Actual posts nothing for it, and posts the next date once.
4. A late rest dated inside the next date's window, left without the schedule id: Actual still shows the next date due.
5. A bill with lines, posted by Actual: line amounts equal Veritas's and a second run posts nothing. The same bill opened and saved in Actual's editor keeps its lines.
6. A date with its own amount: Actual posts the usual one, and coming back the date reads paid (LN-5.8).
7. Three missed dates and one row counted under LN-5.10: Actual posts nothing for the paid date, shows the next as due, and, for a bill that posts itself, posts each unpaid date once.

YNAB, CSV and OFX carry rows only, as today.

## LN-7 A home, its mortgage and what you own

The home is an asset account (House, off budget, with values, VAL), the mortgage a loan account, and the payment a bill that pays the loan (LN-2). The bill reaches the home through the loan.

**The balance sheet shows both in full and never nets them** (ST-3).

**What you own outright** (decided: the card, with no link field and no page for a home). Add a Net worth card to the dashboard, filter it to the accounts House and Mortgage, and name it "Home". It draws the value and the debt separately and their difference over time (ST-10.10; the filtered labels are "Positive balances", "Negative balances" and "Balance of matching rows"). House 36500000 and mortgage -32000000 read **4500000**.

- A second mortgage or a home equity line: add it to the filter.
- A car worth less than its loan reads below zero. That is true.
- No value history: the card is only as current as the last value typed.
- Student and personal loans have nothing behind them. No card is needed.
- A home or car kept **on budget** inflates To Budget. Move Off Budget (ST-11.5).

## LN-8 Buying with a loan, or already owning

**Buying.** Example: price 36000000, down payment 4000000, loan 32000000, closing costs 600000 in cash.

1. Make the House and Mortgage accounts, both off budget, at 0.
2. Move 4000000 from checking to House, in a savings envelope. It is not spending.
3. Move 32000000 from Mortgage to House. The lender paid the seller. No budget money is involved.
4. Record the 600000 as spending from checking. An initial escrow deposit and interest paid at closing are spending too.
5. Enter the home's value, say 36500000.

Result: savings 4000000, expenses 600000, debt paydown 0, the change in value +500000, net worth down 100000, net cash flow -4600000. A car is the same. Costs added into the loan instead of paid are LN-11's split.

**Already owned.** Create the House account with its value and the Mortgage with what is owed as its starting balance. Both are opening equity (E3), never income or borrowing.

## LN-9 Escrow and mortgage insurance

Escrow is an expense when paid to the servicer (DEBT-2.5). Property tax and insurance are costs of the home, and would be owed with no mortgage at all, so they are never interest or principal. The servicer paying the tax bill from escrow records nothing.

- **Shortage paid:** spending in the escrow envelope, say 40000. **Surplus refunded:** a deposit in the same envelope, say 25000, which reduces spending and is not income. Net 15000.
- **A new monthly amount:** change the bill's amount. The next date waits (LN-3), and Mark Paid takes the new escrow.
- **Mortgage insurance** is part of escrow or its own split line. It is an expense. We say nothing about tax.

## LN-10 The loan moves to another servicer

The same debt with a new collector. Keep the account. Change the lender's name under Loan details, and add the new bank text to the payee or rule that recognizes it. The bill still points at the account. Nothing in the books moves. Interest history, rate and filtered cards stay.

## LN-11 Refinancing and consolidating

A new loan pays off the old one. Borrowed money is never income. Every number below is read off the closing statement.

**Steps.**

1. Add the new loan account, at 0, with its rate.
2. Move the old loan's balance **from the new loan to the old loan**, dated the payoff date. The old loan reads 0.
3. In checking, record **one transaction for exactly what the bank shows**, as a split: Date it the day the money reaches the bank, not the closing day: the import matches within 4 days (IMP-6.3), and refinancing a home loan with a new lender pays nothing out until the right to cancel has run ([12 CFR 1026.23(c)](https://www.law.cornell.edu/cfr/text/12/1026.23); a same-lender refinance is partly exempt, (f)(2)).
   - money from the new loan in: the new loan's amount less the old balance, filed as loan or debt (LN-17). If the new loan is **smaller** than the old balance (cash in), this line goes the other way: money from checking to the new loan, filed the same way;
   - the interest and fees on the statement out, as ordinary spending.
   The total is the bank's line, so the import matches it (IMP-6.3 matches a split's total). If the statement was imported first, split that row the same way. When nothing reaches the bank, the split totals 0.
4. Edit the bill to pay the new loan, close the old account, add the new loan to any filtered card.
5. The money from the new loan is now in the debt paydown envelope. Move budget from there to the envelope that took the fees, and the rest to where it will be used, or back to To Budget. On a cash in, the debt paydown envelope pays that line instead, so budget it there first.

| Old balance 28000000, interest 69041, fees 630959 | From new loan | Spending line | Bank shows | Debt paydown | Expenses | Net worth |
|---|---|---|---|---|---|---|
| Costs rolled in, new loan 28700000 | 700000 | -700000 | nothing (total 0) | -700000 | 700000 | -700000 |
| Cash out, new loan 30700000 | 2700000 | -700000 | +2000000 | -2700000 | 700000 | -700000 |
| Costs paid in cash, new loan 28000000 | none | -700000 | -700000 | 0 | 700000 | -700000 |
| Cash in, new loan 27000000 | -1000000 | -700000 | -1700000 | +1000000 | 700000 | -700000 |

- A payoff includes interest to the payoff date ([CFPB](https://www.consumerfinance.gov/ask-cfpb/what-is-a-payoff-amount-and-is-it-the-same-as-my-current-balance-en-205/)), which is why step 2 moves the balance and step 3 records the interest.
- Debt paydown is negative because the debt grew, and shows its sign (RC-1.7). The 28000000 appears in no figure (CLS-4 row 5).
- **Consolidating** is step 2 once per old loan.
- **New borrowing** paid into checking is the line from the loan alone. **A fee added to a loan** (3500) is a split totalling 0: 3500 from the loan and the fee as spending. Expense 3500, debt paydown -3500. A fee typed straight into the loan account is left out of Net profit.
- Added interest on the old loan was already an expense and is principal now. A loan at 0 shows no unpaid interest.
- Points are spread over the loan's life for tax on a refinance ([IRS Pub. 936](https://www.irs.gov/publications/p936), 2025 returns). We record what was paid and say nothing about deducting it.

## LN-12 Selling, trading in, total loss

The buyer's money pays the lender first. Move it the way it went, then set the asset's value to 0 (VAL-8.4 already asks).

**Sale.** Home last valued 36500000, sold for 40000000. Mortgage 28000000, interest 69041, selling costs 2400000.

1. Move 28000000 from House to Mortgage.
2. In checking, record **one transaction for the bank's deposit, 9530959**, as a split: 12000000 from House (the price less the payoff), filed as savings (LN-17: money drawn back out), and the interest and selling costs, -2469041, as spending. The import matches it, or split the imported row. Date it the day the deposit reaches the bank.
3. Set the House value to 0, dated on or after the House's last entry, which is usually the deposit. Close both.
4. Move budget from the savings envelope to the envelopes that took the costs, and the rest to where it will be used.

Expenses 2469041, savings -12000000, change in value +3500000, net worth +1030959.

| Case | Entries | Result |
|---|---|---|
| Car sold for less than owed: value 1500000, owed 1800000, sold 1400000, interest 4000 | Car to loan 1400000. Checking to loan 400000 (debt paydown) and 4000 interest. Value 0 | Paydown 400000, expense 4000, value -100000, net worth -104000 |
| Trade-in with equity: value 1500000, owed 1000000, allowed 1600000, new car 3000000, new loan 2400000 | Car to old loan 1000000. Car to new car 600000. New loan to new car 2400000. Old value 0 | No income, spending or paydown. Value +100000 |
| Trade-in, negative equity: owed 1800000, allowed 1400000 | Car to old loan 1400000. New loan to old loan 400000. New loan to new car 3000000. Value 0 | No flows. Value -100000. The 400000 is now owed on the new loan |
| Total loss: owed 1800000, insurer pays the lender 1350000 | Car to loan 1350000. Value 0 | Value -150000. 450000 is still owed, unless gap coverage pays it ([CFPB](https://www.consumerfinance.gov/ask-cfpb/am-i-required-to-purchase-an-extended-warranty-or-guaranteed-asset-protection-gap-insurance-from-a-lender-or-dealer-to-get-an-auto-loan-en-807/)) |

## LN-13 The end of a loan, and card balances

- **Final payment.** The pre-fill caps principal at what is owed (DEBT-3). Type the lender's interest. Close the account.
- **Overpayment refunded** (loan at +12000): move 12000 from the loan to checking as a loan or debt (LN-17). Paydown -12000, net worth unchanged.
- **Forgiven or settled.** One entry in the loan account for the amount dropped, say +500000. Net worth rises 500000. It is not income or debt paydown in our books. A settlement is the amount paid (a payment) plus this entry. Canceled debt can be taxable ([IRS Topic 431](https://www.irs.gov/taxtopics/tc431)); a guide on this says so and no more.
- **Repossession.** Move the sale proceeds from the car to the loan, add fees as in LN-11, set the car to 0. What is left on the loan is the deficiency you may still owe ([CFPB](https://www.consumerfinance.gov/ask-cfpb/what-happens-if-my-car-is-repossessed-en-865/)). A home is the same.
- **Label fix (LN-13.1).** Owner's equity shows such entries in loan accounts on their own line, apart from changes in asset value. It is E5 split by the account's side (INT-10.5). No new data.
- **Card balance transfer.** Move the balance between the two card accounts (CLS-4 row 4, no spending), and record the fee as spending on the new card. 500000 moved with a 15000 fee: expenses 15000, net worth -15000. No interest is tracked for cards.

Outside the US the recording is the same. Only the lenders' rules and tax notes differ.

## LN-14 Tests

1. LN-2: a lender-payee bill repointed changes no past row; the envelope question; several bills; unlink; a balance of 0 posts nothing.
2. LN-3: Mark Paid and auto-post give 115625, 45000, 43375; the cases that wait (209000 after 204000; 204000 after 250000; a first payment with no interest or escrow envelope to take) and the one that posts (204000 with 45000 after a 408000 catch-up); two missed dates opening on 408000 with 90000 escrow; a smaller last payment; Paid in {month} 204000 once; one undo; the same 408000 on a bill dated the 25th.
3. LN-6's six oracle cases.
4. LN-4: 250000 gives principal 89375; Skip leaves the split alone, leaves Left to pay and silences the 90-day question; both rows of the prepaid table.
5. LN-G1 and LN-G2: a borrowing row never pre-fills a payment or feeds FC-2.
6. LN-5: every row of its table; each figure in LN-5.6; auto-post after a part; an auto-posted row lowered; the schedule id rule; the three import cases; a one-off amount and a dropped record; every row of LN-5.4's Cleaner table; BL-6 examples 4 and 16; a multi-date row lowered; a repeated Mark Paid on a part refused; `paid_from` for each amount kind; a row lowered and deleted on a date with no record; a linked row with no payment record beside a rest; an `undivided` row on a mortgage with no history (the next date waits, and Mark Paid does not treat it as a known split), one with two possible principals, a Mark Paid confirmed as principal only (known), and parts recorded on an `undivided` row afterwards.
7. LN-16: each example; a line paid to two loans; a line at 0 because its loan is paid off or not being paid; a short payment and a date's own lower amount; editing and saving keeps percent and formula lines.
8. LN-17 and LN-G4: an envelope on each direction; income envelopes not offered for money from a loan; savings preselected from a house or car; Make transfer asking; LN-11's three splits and LN-12's one, saved twice unchanged and matched by an import; LN-12's deposit reaching the bank after the sale date, with the closing value dated that day.
9. LN-7's card: 4500000.
10. Every example in LN-8 and LN-11 to LN-13 with all four ST-3 checks.

## LN-15 Decided

Decided by Ryan:

1. A filtered Net worth card for a home and its mortgage, with no link field and no home page.
2. Part payments and bills with several loans are in this release, as general bill tools.
3. A transfer coming into the budget asks what it was for, as money leaving it does (LN-17).
4. In Actual a partly paid date reads as paid (LN-5.3), and the export says so. Leaving it unpaid there would let Actual post the full amount on top of what was already paid.

## LN-16 A bill with several lines

A bill's payment can be several lines, each to an envelope or an account: phone and internet, or a servicer that takes one amount for two loans.

**Storage and Actual.** Lines are the schedule rule's split actions, which Actual already stores and posts (`reference/actual/packages/loot-core/src/server/rules/rule.ts:25-101`): `set-split-amount` with `fixed-amount` or `remainder`, and a category or payee per `splitIndex`. Veritas already posts such rules (`posting.rs` test at line 1692). **Exactly one line is the remainder.** Percent and formula lines from Actual are kept and posted as today, and edited in Actual.

**What is left to build** is the bill editor's lines (the split editor's), the forecast and loan readers looking at lines, and the loan expansion below. It is not larger than the loan-only form.

- **The bill's amount** is the total. Bills figures, reminders and the calendar use it, as now.
- **Lines that go both ways** (a paycheck with deductions) are not filled in order. The first payment of a date takes every fixed line in full, and later parts of that date go wholly to the remainder line. A row paying two dates takes the fixed lines twice. Paycheck remainder 300000 with tax -60000, received as 150000 then 90000: 210000 and -60000, then 90000. "First" means no live row has paid the date yet (LN-3).
- **A short payment** (a part, or "that's all") fills the lines in their listed order, on any other bill with lines. Both answers divide it the same way and nothing is rounded. Money above the total goes to the remainder line. A servicer may divide a short payment differently; Mark Paid's lines can be changed.
- **A different total** that is not a short payment (a date's own amount). The remainder line takes the difference. On a bill with any line that is not a loan, if that would take it below 0, the bill does not post on its own, and Mark Paid asks the person to set the lines. On a bill whose lines are all loans, a lower total fills them in listed order. We write the amounts, so Actual's sign flip on a short remainder never reaches our rows. Phone 6000, internet (remainder) 8000, a date set to 12000: 6000, **6000**. Set to 5000: it waits.
- **Loans and other lines together** (a mortgage and HOA dues). Money above the total goes to the remainder line, which setup suggests as a loan line, so extra is principal (LN-4) and not more dues. Example, at 4.625% with January paid: mortgage 204000 (remainder) and dues 30000. Paid 250000: dues 30000, loan 220000 (115625, 45000, **59375**). With the mortgage listed first, paid 200000, that's all: loan 200000 (115625, 45000, **39375**), dues **0**.
- **A loan group** (every line a loan). Money above the total goes to the remainder line, which setup suggests as the highest rate, matching a federal servicer's default ([Edfinancial](https://edfinancial.studentaid.gov/how-payments-are-applied)).
- **A loan that needs less, or nothing.** A loan line is never more than that loan owes with its interest due, and is 0 while the loan is marked as not being paid or is closed (a payment whose only lines are loans that are not being paid keeps the money on them, as principal, interest.md INT-4.1a). What it does not take goes to the remainder line if that is a loan, then to the other loan lines in listed order, and never to an envelope or other account line. Money a payment has left after clearing a loan first fills the bill's other lines that are short, no further than what each is short, and only then goes to the loan. If no loan line can take it, the bill posts the smaller total. The bill stops, and offers End Bill, only when nothing is left to post: every line a loan at 0. Known limit: with one loan of a two-loan bill not being paid, the full amount goes to the other until the person lowers the bill's amount.
- **Each loan's share** becomes its own interest line and principal line (LN-3), interest first. Actual's own posting writes one transfer per loan (XL16).
- **Part payment** (LN-5) of a bill with lines (lines that go both ways aside, above) fills the lines in their listed order: each part pays what the first unfilled line is still short, then the next. No rounding is needed and the parts add up to the lines to the cent.

| Case | Lines |
|---|---|
| Phone 6000 and internet (remainder) 8000, bill 14000 | 6000, 8000 |
| Same, 14550 paid | 6000, 8550 |
| Loans A 30000 (remainder) and B 20000, 60000 paid | 40000, 20000 |
| Same, 40000 paid | 30000, 10000 |
| Same, 50001 paid | 30001, 20000 |
| Same, a part of 35000, then 15000 | 30000 and 5000, then 0 and 15000 |
| Loans A 30000 (remainder) and B 20000, bill 50000, B owes 5000 with no interest due | 45000, 5000 |
| Same, B marked as not being paid | 50000, 0 |


## LN-17 Money coming into the budget

Today the transaction sheet and Move money ask what a transfer was for only when money leaves the budget (`crates/veritas-session/src/transfers.rs:40-100`), and the sheet sends no envelope with a transfer (`TransactionEditorModel.swift:235`).

- **Ask in both directions** whenever one side is outside the budget, on a split line that is a transfer too, and let an existing transfer's answer be changed. The envelope lands on the budget side (CLS-1).
- **An ordinary add or edit** of money from a loan refuses a newly chosen income envelope, with Make transfer's words ("Borrowed money isn't income, so choose another envelope."). An income envelope only a rule gave is dropped. So is one a bank or CSV file gives: the row comes in without an envelope, so one row never stops the file. A row already saved that way saves again unchanged. An off-budget account labelled credit card is borrowed money here too.
- The answers are CLS-4.1's. From a loan, loan or debt is preselected and **income envelopes are not offered**, so borrowed money cannot be filed as income. From a House or Vehicle account (ST-11.10), savings is preselected, so a sale cannot slip in as income. That includes a row already filed as income: the envelope is not carried over, on the transaction sheet, Move money or Make transfer. Only from a loan are income envelopes left out, so the person can still pick one again under something else.
- **Make transfer**, which links two rows already there, asks the same question when money comes into the budget. Today it keeps the budget row's envelope (`crates/veritas-session/src/make_transfer.rs:72-83`), so an imported deposit filed as income would stay income. It keeps the envelope only if it is one of the offered answers, and otherwise preselects as above.
- The kind is CLS-4 rows 7 to 9 as they stand: a positive row in a debt paydown envelope is negative paydown, in a savings envelope negative savings.
- No new stored field.
