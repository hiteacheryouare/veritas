# Loans, their bills and their whole life (issue #293)

Status: draft for issue #293, 2026-12-27. Owner: Fred. Interest itself is in interest.md (INT-n). This file builds on it and on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-n), bills.md (BL-n), forecasting.md (FC-n) and valuations.md (VAL-n). Amounts are integer cents. Examples are made up. Sentences in quotes that a person would read are drafts for the content writer.

## LN-0 What we build and what already works

Each need is decided by the first of these that gives right numbers without the person doing arithmetic or knowing accounting: **Works today** (an existing tool), **Better tool** (a small general improvement), **Feature** (no general tool can, or people would get wrong numbers without noticing), **Later** (with an honest workaround).

| Need | Result | Where |
|---|---|---|
| Say that a bill pays a loan | Works today: the bill's payee is the loan account | LN-2 |
| A linked bill writes interest, escrow and principal | **Feature.** The split changes every time, and one transfer is wrong without any sign of it | LN-3 |
| Pay extra to principal | Works today, once LN-3 exists: the split | LN-4 |
| Pay ahead | Works today: Mark Paid and Skip | LN-4 |
| Aim money at interest | Nothing new | LN-4 |
| Not paying, and interest doesn't grow | Works today: a 0% rate from a date, offered in the "not paying" sheet | interest.md INT-4.10 |
| Subsidized and unsubsidized together | Works today: two accounts | interest.md INT-4.11 |
| Interest a repayment plan forgives | **Feature**, one choice on a rate entry. Nothing else stops it piling up unnoticed | interest.md INT-4.11 |
| Pay part of one occurrence, or change just one | Later | LN-5 |
| One bill for several loans | Later | LN-2 |

Two existing behaviors give wrong numbers and must be fixed with this work:

- **LN-G1.** A bill whose payee is a loan posts one transfer (`crates/veritas-rules/src/posting.rs:648`, `:787`). With an expense envelope, the whole payment is Spending and the loan falls by all of it. LN-3 fixes it.
- **LN-G2.** The payment pre-fill takes the newest principal line in the loan, whatever its sign (`crates/veritas-session/src/loans.rs:283-313`). Money borrowed from the loan would be read as the last payment. It, and FC-2's reader, must require money out of the budget.

## LN-1 What the money does

- Payments go to fees or accrued interest first and then principal (34 CFR [685.211](https://www.law.cornell.edu/cfr/text/34/685.211) for federal student loans; [CFPB](https://www.consumerfinance.gov/ask-cfpb/how-is-my-student-loan-payment-applied-to-my-account-en-605/)).
- Extra money on a student loan moves the next due date forward unless the borrower asks otherwise, and the servicer shows $0.00 due ([685.211](https://www.law.cornell.edu/cfr/text/34/685.211)(a)(3), [Edfinancial](https://edfinancial.studentaid.gov/how-payments-are-applied)). The money is still applied to interest, then principal, when it arrives.
- A mortgage servicer must apply money the borrower marks as extra principal at once on a current loan, and toward what is overdue first on a late one ([Fannie Mae C-1.2-01](https://guide-servicing.fanniemae.com/svc/c-1.2-01/processing-additional-principal-payments)). On FHA loans the borrower chooses between advance monthly installments and principal ([HUD Mortgagee Letter 2025-06](https://www.hud.gov/sites/dfiles/OCHCO/documents/2025-06hsgml.pdf), seen in a search excerpt). A prepaid installment is its scheduled principal and interest, held for that month (Freddie Mac [8103.3](https://guide.freddiemac.com/app/guide/section/8103.3), search excerpt).
- Auto lenders differ. Some credit extra to the next bill ([CFPB examination procedures](https://files.consumerfinance.gov/f/documents/201908_cfpb_automobile-finance-examination-procedures.pdf)).

## LN-2 A bill that pays a loan

**The link is the payee.** A bill or schedule whose payee is the transfer payee of a loan account pays that loan (FC-2). Bills, the loan, the forecast and interest all use this one test. There is no second field.

- **Already a transfer to the loan.** It is linked. Nothing to do.
- **Paid to a lender's name with an ordinary envelope.** Edit the bill and pick the loan account as payee (the list holds account payees, `crates/veritas-session/src/payees.rs:120`). From then on its posts are loan payments (LN-3). **No past row changes.** Say so: "Payments before today stay as spending, so the loan's balance doesn't include them. Check it against your lender's statement." A wrong balance is corrected with one entry in the loan account.
- **The envelope.** The principal line must be in a debt paydown envelope. If the bill's envelope is not one, ask once with CLS-4.1's answer "Loan/debt payment". The old envelope can take interest and escrow. Example: a 204000 bill in an expense envelope reads Spending 204000 and, as a transfer, lowers the loan by 204000. Split it is expense 160625 (interest 115625, escrow 45000) and debt paydown 43375.
- **Several bills, one loan** (monthly plus an extra). Each is linked. Each post is split in date order, and interest.md INT-4.2 keeps a month or a day from being charged twice.
- **One bill, several loans.** A bill has one payee, so one loan. Where the loans can share one account, use one. Where they can't (INT-4.11), make one bill per loan with its share. The bank shows one amount, so leave that line out in the import review. Later.
- **The loan's stored payment disagrees.** The bill wins for dates and amount (FC-2). The stored payment is used only when no bill exists. A bill never changes a rate.
- **Unlinking** (payee changed back). Past splits stay. Later posts are ordinary spending and the balance stops falling: "This bill will no longer lower {loan}'s balance."
- **Paid off or closed.** A linked bill posts nothing while the balance owed is 0, and the payment that clears it offers End Bill. A closed account is already refused (BL-6 rule 11).

## LN-3 What paying a linked bill writes

Linking is the consent. **Mark Paid** and posting on its own both write the DEBT-6 split, never one whole transfer.

- **The parts** are the payment flow's own pre-fill for the amount and date: interest by INT-4.2 for a tracked loan, and otherwise FC-2's loan rule (the rate, else the last payment's interest), so the register and the forecast agree. Escrow is the last payment's (DEBT-3). Interest is covered first (DEBT-2.1a) and principal is the rest, never below 0 and never above the balance owed.
- **Mark Paid** opens the split with the typed amount, and every part can be changed.
- **On its own**, interest we worked out is tagged estimate (INT-3.3).
- **It waits instead** when we would have to guess badly: a loan with no rate and no earlier interest, or a mortgage with no earlier split payment (escrow would land in principal). It shows as due, like a manual bill, and Mark Paid asks.
- **A loan marked as not being paid.** Offer to pause the bill. If it posts, INT-4.1f asks.
- **The envelope.** Mark Paid offers to fund the principal envelope (DEBT-6 A.6). A post on its own funds nothing.
- **The schedule id goes on the split parent and on the principal line.** Actual looks for a schedule's payment without split parents (`reference/actual/packages/loot-core/src/server/aql/schema/executors.ts:51-55`, `shared/schedules.ts:165`), so a parent-only link would make Actual post the bill again. In BL-6 rule 6 the parent carries the whole: the principal line and its mirror add nothing. Paid in {month} shows 204000 for the example, once.
- One undo step: rows, part records, month records and the bill's next date.

## LN-4 Extra money and paying ahead

**Due** is the bill's amount for each unpaid date. Money above it is **extra**. We store no "target". Two different things happen to extra money, and each already has a tool.

**The split.** Extra goes to principal, after the interest and escrow that are due. This is what a daily-interest loan does with it whatever the due dates say (LN-1), and it is what a mortgage does with marked extra principal. A payment of 250000 on the 204000 example is interest 115625, escrow 45000, principal **89375**.

**The due dates.** The bill's next date stays due in full. That is the default, stated on the split when the total is above the bill: "Anything above what's due goes to principal. If your statement shows nothing due next time, skip the bill's next date." It is honest because we never claim the lender moved a date we haven't seen, and showing too much due is the safe mistake (BL-6).

**Paying ahead.**

1. **Daily-interest loan.** Mark Paid with the whole amount, then **Skip** the covered dates. Skip already exists, leaves Left to pay, the reminders and the forecast (BL-6), writes no row and can be undone. Interest keeps building, and the next payment pre-fills all of it. One bank line matches one row.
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

## LN-5 Less than due, and several overdue

- **Less than due.** Interest is covered first, and the rest of the interest is carried (INT-4.2). **Mark Paid clears the whole date whatever the amount** (BL-6 rule 10), so for part of a payment use Record payment, and Mark Paid the rest when you send it. Until then Left to pay shows the full amount, which overstates.
- **Several months at once.** Mark Paid once with the total. A payment dated today clears every missed date (BL-6 rule 8) and each month's interest is taken (INT-4.2). If the money covers only some of them, use Record payment.
- **Later:** part payment of one occurrence, and changing one occurrence's amount. Both would help rent and insurance as much as loans, and Actual has nowhere to keep either.

## LN-6 Stored data, undo and exports

**No new stored field for bills.** Undo is as LN-3.

- **Actual.** A linked bill is an ordinary schedule with a transfer payee, and our split rows are ordinary rows. Actual's own posting writes **one whole transfer**. XL16: "If Actual posts a loan bill, it records one transfer without splitting interest." Such a row coming back gets INT-4.1d's offer to split. Add this to the export review (export-audit.md).
- **Oracle case.** Export a budget with a linked bill paid in Veritas. Actual's schedule run for that day must post nothing. For a date not yet paid it posts exactly one transfer. A control with the schedule id on the parent only must show Actual posting again.
- **YNAB, CSV, OFX.** Rows only, as today.

## LN-14 Tests

1. LN-2: a lender-payee bill repointed changes no past row; the envelope question; several bills; unlink; a balance of 0 posts nothing.
2. LN-3: Mark Paid and auto-post give 115625, 45000, 43375; the two cases that wait; Paid in {month} 204000 once; one undo.
3. LN-6's oracle case, control included.
4. LN-4: 250000 gives principal 89375; Skip leaves the split alone, leaves Left to pay and silences the 90-day question; both rows of the prepaid table.
5. LN-G1 and LN-G2: a borrowing row never pre-fills a payment or feeds FC-2.

## LN-15 Questions for Ryan

1. **One bill for several loans, and part payments: leave for later?** Recommendation: yes, and design part payments for all bills together.
