# Veritas report cards (D93)

Status: decided 2026-12-26, except RC-10, which lists the calls for Ryan to confirm. Owner: Fred. Builds on classification.md (CLS-n), statements.md (ST-n), bills.md (BL-n) and debt.md (DEBT-n, GOAL-n). Amounts are integer cents. All figures come from the core, and nothing here divides, so nothing rounds. Examples are made up. Names in bold are the figures' labels. The content writer words everything else.

The five cards, in this order: **Where your money went**, **Net profit**, **Debt paydown**, **Bills this month**, **Goal progress**. They come before imported Actual cards, which keep ST-10.10.

**The problem they fix.** A loan payment left a checking account and no report showed it. RC-3 lists every way that can happen and which card shows it. The rule behind all five cards is: money that leaves a budget account is either in a figure or named as not being in one.

## RC-1 Rules every card follows

- **RC-1.1 One classification.** Income, spending, debt paydown and savings are CLS-6's `income_total`, `expense_total`, `debt_paydown` and `savings_total`. A card never decides how a transaction counts.
- **RC-1.2 Period.** A card covers one period:

  | Period | First day | Last day |
  |---|---|---|
  | This month (default) | the 1st | today |
  | A past month | the 1st | its last day |
  | The last N complete months | the 1st of the first | the last day of the last |
  | This year so far | January 1 | today |
  | A past year | January 1 | December 31 |

  A transaction dated after today waits for its day. The Net profit report shows whole months, so it can differ from a card until that day comes. The card names its dates, for example December 1 to 26. Years here are calendar years. A fiscal year setting (ST-13) replaces January 1 and December 31 with its own first and last day (fiscal-year.md FY-3.1).
- **RC-1.3 Comparison.** The change is the figure minus the same figure for the comparison period:

  | Period | Compared with |
  |---|---|
  | This month | the previous month, from the 1st through `min(today's day, that month's length)`. When today is the last day of its month, the whole previous month |
  | A past month | the whole month before it |
  | The last N complete months | the N complete months before those |
  | This year so far | last year, through the same month and day. February 29 compares through February 28. When today is the last day of the fiscal year, the whole year before (fiscal-year.md FY-8.2, not built yet) |
  | A past year | the year before it |

  With `today` 2027-03-30, March 1 to 30 compares with all 28 days of February. With `today` 2027-02-28, February compares with all of January.
- **RC-1.4 No comparison without history.** Leave it out when the earliest live transaction in any budget account is dated after the comparison period's first day. Half a month of history is not a month, and a missing one is not zero.
- **RC-1.5 How a change is shown.** As an amount, never a percentage: the base can be zero or negative. More income or a higher net profit is good and less is bad. More spending isn't marked bad and less isn't marked good, because a card can't know why. Debt paydown, savings and unreviewed transfers are neutral both ways. Zero is neutral. A change is never carried by colour alone.
- **RC-1.6 Drill-down.** Every figure and every part opens the transactions behind it for the card's exact dates. Their total, under CLS-6's signs, equals the figure. The comparison figure opens its own dates. A figure with no transactions opens nothing.
- **RC-1.7 Negative parts.** Refunds can make spending negative (ST-1.2), and withdrawals can make savings or debt paydown negative. A negative part is listed with its minus sign, takes no width in a bar or ring, and stays in the total.
- **RC-1.8 Same dates, same figure.** For the same dates, a card and the Net profit report show the same figure for the same CLS-6 total. `expense_total` is called Spending where it sits beside debt paydown and savings, and Expenses where it is taken from income. It is one number, with one exception: where Spending sits beside debt paydown and savings it leaves out interest added to loans, which no cash paid (`expense_total - noncash_interest`, CLS-6). Expenses taken from income keeps it.

## RC-2 Where your money went

- **RC-2.1 The parts.**

  | Part | Figure |
  |---|---|
  | **Spending** | `expense_total - noncash_interest` |
  | **Debt paydown** | `debt_paydown` |
  | **Savings** | `savings_total` |
  | **Unreviewed transfers** | `unreviewed_out`: the magnitudes of the negative amounts among the rows `unreviewed_total` sums (CLS-6) |

  **Total** = the four parts added together. Interest, fees and escrow are in Spending (ST-1).
- **RC-2.2 Money coming in isn't netted.** `unreviewed_in` is the sum of the positive amounts among the same rows, so `unreviewed_total = unreviewed_out - unreviewed_in`. It is never subtracted from the part or the total. When it isn't zero, a line under the card gives it. Netting would let 35000 arriving from a brokerage hide a 35000 loan payment. `unreviewed_total` keeps its meaning everywhere else.
- **RC-2.3 Always listed.** Spending, Debt paydown and Savings are listed even at zero. Unreviewed transfers is listed whenever it has a transaction, with a way to give each one an envelope (RC-4.2). It is never folded into another part.
- **RC-2.4 The identity a test asserts.** `income_total + unreviewed_in - Total` equals ST-6's change in budget cash from operations for the same dates. That is `net_cash_flow - unreviewed_total`. Example (interest.md INT-10.6, January): income 403664, Spending 79241 - 6926 = 72315, Debt paydown 32685, so 403664 - 105000 = **298664**.
- **RC-2.5 Spending breaks down by envelope**, largest first, as ST-10.8 does, without ST-10.8's added-interest line. Debt paydown breaks down by account (RC-6.2). Savings breaks down by envelope.
- **RC-2.6 What isn't in it.** Moves between two budget accounts, including card payments: the purchase counted already. Starting balances and reconciliation adjustments. Budget moves between envelopes.
- **RC-2.7 Names to avoid.** Don't label the total "Money out": the Calendar and Cash flow cards use that for a different number (ST-10.10). Don't call it "spending" either, since it holds debt paydown and savings.
- **RC-2.8 Empty.** No transactions behind any part and none in `unreviewed_in`: say that nothing has left the budget accounts in these dates. No zero chart. If the budget has no transactions at all, offer to add or import some.

## RC-3 Where a loan payment shows up

A payment of 35000 from Checking, a budget account. `today` is 2026-12-26 and the payment is dated 2026-12-08.

| How it was entered | CLS-4 | Where your money went | Debt paydown card |
|---|---|---|---|
| Transfer to an off-budget loan, envelope of kind `debt_principal` | row 6 | Debt paydown 35000 | 35000 |
| Transfer to an off-budget loan, envelope with no stored kind (any imported Actual or YNAB file) | row 8 | Spending 35000, with RC-5's line | 0, with RC-6.4's line |
| Transfer to an off-budget loan, envelope with a stored `expense` kind, or an open goal's envelope | row 8 | Spending 35000, no line | 0, with RC-6.4's line |
| Transfer to an off-budget loan, envelope of kind `savings` | row 7 | Savings 35000 | 0. The kind says savings, so RC-6.4 doesn't apply |
| Transfer to an off-budget loan, no envelope | row 10 | Unreviewed transfers 35000 | 0, with RC-6.4's line |
| Payment that isn't a transfer, envelope of kind `debt_principal` | row 14 | Spending 35000, flagged `misfiled` | 0, with RC-6.5's line |
| Payment that isn't a transfer, any other envelope or none | rows 13, 15 | Spending 35000 | 0. Nothing ties it to a loan |
| Transfer to a loan that is **on** budget | row 4 | In no part. RC-3.1's line, or RC-3.3's list | 0, with RC-3.1's line if it has loan fields |
| Split: 27000 transfer in a debt envelope, 8000 interest | rows 6, 13 | Debt paydown 27000, Spending 8000 | 27000, spending in the same payment 8000 |

- **RC-3.1 A loan inside the budget.** A transfer between two budget accounts counts nowhere, so a payment to an on-budget loan would vanish from every report. When the period has one, both cards carry a line outside every figure: the amount paid, the account, and that it isn't counted because the account is on budget. Its fix is Move Off Budget, with ST-11.6's confirm. It applies only to an on-budget account that has any of the loan fields in ST-9.1 rule 2. A credit card without them never gets it.
- **RC-3.2 The line sums payments in only:** the positive amounts of transfers on the loan account's side. It and RC-3.3's list count paired transfers only. A transfer between budget accounts with a missing side is unreviewed (CLS-6), so money that left is still in Unreviewed transfers.
- **RC-3.3 The loans we can't recognise.** An imported on-budget loan has no loan fields, and nothing tells it apart from a credit card. So when Where your money went is opened, it lists **Moves between budget accounts**, outside the total: the positive side of every row 4 pair in the dates, by receiving account, with its drill-down. That way no payment is missing without a trace. The card itself doesn't show it, because for most people it is only card payments.

## RC-4 Fixing a wrong kind from the card

- **RC-4.1 The payment has an envelope.** The kind belongs to the envelope, not to one payment. The card offers debt paydown, savings or spending for that envelope, and runs the existing `SetCategoryKind` command with CLS-3.3's confirm, which says how many past transactions change. It is one undo step. Keeping it as spending stores `expense` explicitly, and that is an answer: the envelope is sorted. An open goal's envelope is never offered a kind, because it can only be spending (CLS-3.3) and the command refuses anything else. To count that payment as debt paydown or savings, the person files it under another envelope or closes the goal first.
- **RC-4.2 The payment has no envelope.** The card asks CLS-4.1's question (a loan or debt payment, saving or investing, or something else) and gives that transaction the envelope. Nothing else changes. A transfer between two budget accounts whose other side is missing or doesn't match is not given an envelope, because no envelope can settle it; the card says so and opens the transaction instead.
- **RC-4.3 One envelope used for two things.** If an envelope has both a loan payment and ordinary purchases, making it debt paydown doesn't move the purchases: they stay spending and become `misfiled` (row 14). The confirm says how many there are. The better fix is a separate envelope for the payment.
- **RC-4.4 A suggestion is allowed, an automatic answer isn't.** When every transfer in an envelope goes to accounts that were loans when they were paid (RC-6.10), the card may offer debt paydown first. It never sets a kind without the person choosing it (CLS-3.4, CLS-3.5).
- **RC-4.5** After a fix, every card and report re-reads. Past months change too, which is what the confirm says.

## RC-5 Right on the first day

An imported Actual file stores no kinds. CLS-4.2 stands: a transfer out of the budget that has an envelope counts as spending until someone says otherwise, as it does in Actual.

- **RC-5.1 Unsorted.** A primary row is unsorted when it is on CLS-4 row 8 and its envelope has no stored kind and isn't an open goal's (`active` or `reached`), as in MIG-5.1. A stored `expense` is sorted. A closed goal's envelope with no stored kind can be unsorted, because its kind can be changed again.
- **RC-5.2 The line.** When the period has unsorted rows, Where your money went and Net profit both carry a line. Its facts: `unsorted_out` (the magnitudes of the negative amounts), that it is included in Spending or Expenses, that it went to accounts outside the budget, and that it may be debt paydown or savings. It opens the fix (RC-4.1), one envelope at a time.
- **RC-5.3** The line isn't a warning and has no warning colour. The numbers are right by the rule in force.
- **RC-5.4** `unsorted_out` is part of Spending. It is never a fifth part and never added to the total.
- **RC-5.5** The line goes when no unsorted rows are left in the period. Dismissing it without answering isn't offered.
- **RC-5.6 Where kinds come from.** A YNAB import stores no kind for its spending envelopes (YNAB-5.6, `ynab_import/write.rs:243`), so its transfers are unsorted and get this section's line and fix, exactly like an Actual file's. Veritas's own starter envelopes are stored with a kind (`create.rs:115`), so they are sorted. If someone files a loan payment under a starter spending envelope, RC-6.4 is what catches it.

**Day one, in cents.** December 1 to 26: a paycheck of +300000, groceries of -42000, a transfer of -35000 to Car Loan in the envelope Car Loan, a transfer of -15000 to Boat Loan with no envelope, and a transfer of -20000 to Brokerage in the envelope Investing. No kinds are stored.

| Figure | First day | Car Loan and Investing sorted | Boat Loan given a debt envelope too |
|---|---|---|---|
| Spending | 97000 | 42000 | 42000 |
| Debt paydown | 0 | 35000 | 50000 |
| Savings | 0 | 20000 | 20000 |
| Unreviewed transfers | 15000 | 15000 | 0 (not listed) |
| **Total** | **112000** | **112000** | **112000** |
| `unsorted_out` | 55000 | 0 | 0 |
| Net profit | 203000 | 258000 | 258000 |
| `net_cash_flow` | 203000 | 203000 | 188000 |

The total is 112000 throughout. Sorting moves money between parts and never changes how much left. Identity (RC-2.4): 300000 + 0 - 112000 = 188000, and on the first day `net_cash_flow - unreviewed_total` = 203000 - 15000 = 188000.

## RC-6 Debt paydown

- **RC-6.1 Figures.** **Debt paydown** = `debt_paydown` for the period. **Owed on loans** = minus the sum of the balances, at the end of the period, of every account that is a loan on that day (RC-6.10). An overpaid loan lowers it when its kind or loan details make it a loan. A deleted account that still has live rows counts, as in net worth (ST-2), and a line that names one labels it deleted. The two have different scopes, and neither is computed from the other.
- **RC-6.2 By loan.** Debt paydown is listed per account on the other side of the transfer. The list adds up to the figure. An account that isn't placed as a loan is still listed if a debt envelope paid into it.
- **RC-6.3 Spending in the same payment** is listed only where the payment was split: the spending lines of the same split parent that aren't transfers, net of refunds, said to be in Spending. It may hold interest, fees or escrow, and nothing says which, so it is never labelled Interest. With no split there is no figure and no zero. A split that pays two different loans through debt paydown gives neither loan a figure, because nothing says whose it is. Example: a split of 27000 to Car Loan in a debt envelope, 8000 in an interest envelope and 35000 to Boat Loan in an envelope with no kind shows 8000 for Car Loan, not 43000.
- **RC-6.4 Paid but not counted.** When a primary row of kind `expense` or on row 10 goes to an account that was a loan when the payment was made (RC-6.10), the card names the amount, the loan and that it isn't counted as debt paydown, with RC-4's fix. A card with this line is never shown as empty. A stored `expense` changes nothing here: the line stays and still offers the fix, because the starter set stores that kind too and it may not be the person's own answer. For an open goal's envelope the line stays and offers only another envelope (RC-4.1).
- **RC-6.5 Misfiled.** Row 14's transactions in a debt envelope get a line: the amount, net of refunds, and that it counts as spending because it isn't a transfer to a loan. Its fix is to make the payment a transfer. The line shows only when the net amount is above zero: -35000 and a refund of +5000 show 30000, and a refund alone shows no line (it lowers Spending, RC-1.7).
- **RC-6.6 Never derive paydown from the balance.** If the whole 35000 is a transfer in a debt envelope and the lender's interest of -8000 is entered in the loan account, Debt paydown is 35000 while the debt fell by 27000. The interest is an off-budget entry (row 11) and is in no spending figure. Both numbers are shown as they are. When such an entry exists in the period, the card may say that interest or other charges were entered in the loan's account. It may not say how much of the 35000 covered them, since the entry can be a fee or a correction. It may not say the debt fell by 35000.
- **RC-6.7 Card payments aren't here.** Paying a credit card in the budget is a move between budget accounts.
- **RC-6.8 Comparison** on Debt paydown only. Owed on loans is compared with the same figure for the day before the period starts, with RC-6.10's test run on that day, as a change in the balance, and a lower balance isn't credited to payments. Interest added to a loan raises Owed on loans and is never part of Debt paydown. The change is left out when no account that was a loan had any rows by that day, because there is nothing to compare with. A change of 0 is shown as no change.
- **RC-6.11 Interest (interest.md INT-10.8).** The card, and each loan on it, gives the interest added to these loans in these dates when it is not zero. It sits beside Debt paydown and is never part of it. Under Owed on loans the card gives the unpaid interest of the loans that meet ST-3's test on the period's last day, as an estimate. It is in no total. Example (INT-10.6, January): Debt paydown 32685, interest added 6926, spending in the same payment 12315, Owed on loans 3174241, down 25759 from 3200000 (32685 paid less 6926 added).
- **RC-6.9 Empty.** No loan on the period's last day or on the day before it starts, no debt paydown, and no RC-6.4 or RC-6.5 line: say so, and offer to add a loan. Loans but no payments in these dates: Debt paydown 0 and Owed on loans still show.
- **RC-6.10 Which accounts are loans, and when.** A loan is an off-budget account that ST-9.1 places as a liability. ST-9.1's rule 3 reads today's balance, so a loan with no kind and no loan details would stop being one on the day it is paid off, and its earlier payments would drop out of past periods. These cards run the same four rules, with rule 3 reading the balance on the day in question:
  - **For Owed on loans:** the balance at the end of the day the figure is for.
  - **For a payment:** the account's balance at the end of the payment's day, leaving out that day's transfers in from budget accounts. A payment that clears the loan still went to a loan, and so does each of two payments on one day. The payment's day here is the date on the loan account's side of the pair. Which period the payment falls in still follows the budget account's side (CLS-4).

  Rules 1 and 2 have no dates, so a kind or loan details added later apply to past periods too. For given transactions, kinds and details, a completed period reads the same whatever `today` is.

**Example.** Car Loan -980000 on December 31. January's payment is the master scenario's split (CLS-8, T5). Debt paydown 32000, all Car Loan. Spending in the same payment 8000. Owed on loans 948000, down 32000 from 980000.

## RC-7 Net profit

- **RC-7.1 Figures.** **Income**, **Expenses** and **Net profit**, ST-1's first three lines. Expenses includes interest added to loans. The comparison is on Net profit. The title is in sentence case. The figure and its definition are the report's.
- **RC-7.2 It leaves out debt paydown and savings**, and says so in its info text, because a person who paid 35000 to a loan will look for it here. It links to Where your money went.
- **RC-7.3** RC-5.2's line appears here too, since unsorted payments lower Net profit.
- **RC-7.4 Net profit isn't money left over.** Don't say "kept", "saved" or "left". With the master scenario's January, Net profit is 234500 and net cash flow is 182500.
- **RC-7.5 Empty.** No income and no spending in these dates. When only one of the two is missing, show 0 for it.

## RC-8 Bills this month

- **RC-8.1 Figures.** BL-6's **Paid in {month}** and **Left to pay by {date}**, and the next unpaid outgoing occurrence, read from `bills_overview(today)` and, for scheduled transactions, `automations_overview(today)`. Nothing is recomputed. The figures, the missed count and the next occurrence include the scheduled transactions of BL-7 rule 9, so the card, the Bills page and Automations agree. The figures keep BL-6's ranges and "about". The next occurrence shows what that one date comes to, not the page's sum of every missed and due date.
- **RC-8.2 This month only.** Left to pay is about today, so the card has no period choice and no comparison.
- **RC-8.3 Late in the month the date is next month's** (BL-6 rule 1). On 2026-12-28 the card says by January 4, and Paid stays December. The two figures are then about different dates and are never added into "December's bills".
- **RC-8.4 Missed bills** are in Left to pay. Their count is shown when it isn't zero.
- **RC-8.5 These aren't spending.** A card payment or a loan payment can be a bill. Don't put a Bills figure in the total of another card.
- **RC-8.6 Drill-down** opens the Bills page. **Empty:** no active outgoing schedule and nothing paid this month: offer to add a bill. Everything paid: Left to pay 0 is a result and shows as one.

**Example.** BL-8's December: Paid 165000, Left to pay 88000.

## RC-9 Goal progress

- **RC-9.1 Which goals.** `active` and `reached`. Closed goals aren't shown.
- **RC-9.2 Figures.** Per goal: `progress_amount`, `target`, `progress_percent`, and its FC-6 pace when it has one, from the goals read. Across goals: **Added this month** = the sum of `budgeted` for the current month over these goals, and how many of the goals with a date are on track. Added this month can be negative.
  "On track" counts only FC-6's On track state. A goal with no complete month of history is neither on track nor behind, so copy never calls it "not on track", and the count leaves it out: "2 of 3 on track" is out of the goals with a date and at least one complete month.
- **RC-9.3 No grand percentage and no summed target.** 90% of a small goal and 10% of a large one don't average into anything useful.
- **RC-9.4 This month only, no comparison.** A goal's amount is what its envelope holds now.
- **RC-9.5 A goal is an envelope, not Savings.** Budgeting 25000 to a goal is a budget move. It isn't in Where your money went. When money is spent or transferred out of the goal's envelope, what the envelope holds goes down and the payment counts by its kind, which is spending. It is never unsorted while the goal is open (RC-5.1).
- **RC-9.6 Drill-down** opens the goal. **Empty:** no active or reached goals: offer to add one.

**Example.** Japan trip: target 150000, holds 90000, budgeted 25000 this month. Laptop: target 80000, holds 20000, budgeted 5000. Percentages 60 and 25. Added this month 30000. Moving 10000 from the Japan trip envelope to an off-budget travel account leaves it holding 80000, and Where your money went shows Spending 10000.

## RC-10 For Ryan to confirm

Each is built as written until he says otherwise.

1. **Unsorted transfers stay in Spending with a line (RC-5).** A separate "Not sorted" part would be easier to see, but Spending would then disagree with Expenses on the Net profit report. Recommended as written.
2. **The current month stops at today (RC-1.2).** The whole month would match the Net profit report, but would compare 26 days with 30. Recommended as written.
3. **A new budget shows the five cards before ST-10.11's three.** Recommended as written. An imported budget gets the five in front of its own cards, and its own aren't touched.
4. **More spending isn't coloured bad (RC-1.5).** Recommended as written.

## RC-11 What the core owes

- `net_profit_period` stays when the assistant that used it goes. It is the only read for part of a month.
- New figures from the same classification: `unreviewed_out`, `unreviewed_in`, `unsorted_out` by envelope, debt paydown by account, payments to loans not counted (RC-6.4, RC-6.5), payments to on-budget loans (RC-3.1), and moves between budget accounts by receiving account (RC-3.3). Swift derives none of them.
- Drill-downs for each of those, and for the partial month.
- What is stored for a card, and what Actual shows for it, is the Reports builder's to design. Finance asks two things: a card stores its settings and never a figure, and an export never swaps a Veritas card for an Actual card that shows a different number.
- One comparison period per period, chosen by the core from `today` (RC-1.3), with the RC-1.4 test.

## RC-12 Tests

| Id | Case | Expected |
|---|---|---|
| R-1 | Master scenario, January 2027 | Spending 65500, Debt paydown 32000, Savings 20000, Total **117500**. Income 300000. 300000 - 117500 = 182500 = `net_cash_flow` |
| R-2 | R-1 as Actual imports it, with no stored kinds | Spending 117500 (65500 + 32000 + 20000), Debt paydown 0, Savings 0, Total 117500, `unsorted_out` 102000 (32000 + 20000 + 50000). Net profit 182500 |
| R-3 | RC-5's day-one table | all three columns |
| R-4 | RC-3's table, one test per line | as listed |
| R-5 | 35000 to a loan and 35000 from Brokerage, both with no envelope | Unreviewed transfers 35000, `unreviewed_in` 35000, Total 35000, `unreviewed_total` 0. The card isn't empty |
| R-6 | C-1's April: a refund of 10000 and nothing else | Spending -10000, no width, Total -10000 |
| R-7 | `today` 2027-03-30 | compared with 2027-02-01 to 2027-02-28 |
| R-8 | `today` 2027-02-28 | compared with 2027-01-01 to 2027-01-31 |
| R-9 | First transaction 2026-11-10, `today` 2026-12-26 | no comparison: November 1 comes before the history starts |
| R-10 | A purchase dated 2026-12-30, `today` 2026-12-26 | not on the card. In December on the Net profit report |
| R-11 | Keep Car Loan as spending on day one | `unsorted_out` 55000 to 20000. Every other figure unchanged |
| R-12 | February of the master scenario, with a card payment of 10000 | Total 2500 |
| R-13 | On-budget loan with loan fields, 35000 paid from Checking | in no part, Total 0, RC-3.1's line 35000. After Move Off Budget with no envelope: Unreviewed transfers 35000 |
| R-14 | R-13 without loan fields | Total 0, no line on the card. Opened: Moves between budget accounts 35000 to that account |
| R-15 | The Japan trip goal is `active` with no stored kind, and 10000 goes from its envelope to an off-budget travel account | Spending 10000, `unsorted_out` 0, no RC-5 line, no kind offered. The same after the goal is closed: `unsorted_out` 10000 |
| R-16 | A YNAB import with a transfer of -35000 to Car Loan in the envelope Car payment | Spending 35000, `unsorted_out` 35000, Debt paydown 0, RC-6.4's line with the fix. After choosing debt paydown: Debt paydown 35000, Spending 0 |
| R-17 | A starter envelope with a stored `expense`, and a transfer of -35000 to Car Loan in it | Spending 35000, `unsorted_out` 0, RC-6.4's line with the fix |
| R-18 | Car Loan has no kind and no loan details. It stands at -70000 on 2026-12-31. Transfers of 35000 to it on 2027-01-10 and 2027-02-10 have an envelope with no kind. `today` 2027-03-05 | January: Owed on loans 35000, down from 70000, and RC-6.4's line 35000. February: Owed on loans 0, down from 35000, and RC-6.4's line 35000. March: empty. January's card reads the same with `today` 2027-01-31 |
| R-19 | The same kind of loan, with a starting balance of -50000 and a payment of 20000 both dated 2027-01-10 | January: RC-6.4's line 20000, Owed on loans 30000 |
| R-20 | R-18 with the envelope set to `debt_principal` in March | January and February: Debt paydown 35000 each, no RC-6.4 line, Owed on loans unchanged |
