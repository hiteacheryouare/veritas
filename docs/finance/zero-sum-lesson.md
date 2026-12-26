# Explaining the budget: what has to be right (D93)

Status: decided 2026-12-26. Owner: Fred. For whoever writes the onboarding lesson, the Learn article at `/learn/zero-sum-budgeting/` and any page that explains envelopes. It lists facts, not copy. The website sells the app and what it does for people, never the method, and names no competitor (D93). Amounts are integer cents and made up.

## ZS-1 Facts an explanation must get right

- **ZS-1.1 Assign money that has arrived.** To Budget counts income already in the budget accounts. Expected pay isn't in it. A plan made from expected pay is a forecast. [A]
- **ZS-1.2 Zero means nothing is unassigned.** It doesn't mean everything is spent, and it isn't the bank balance.
- **ZS-1.3 Savings and debt payments are assignments.** They count toward zero like rent.
- **ZS-1.4 Assigning moves no money.** The bank balance is the same before and after. So is moving budget between envelopes, which isn't a transaction.
- **ZS-1.5 Spending comes out of the envelope it is filed under,** when the purchase happens. On a card in the budget, that is the day of the purchase. Paying the card later is a move between accounts and isn't spending again.
- **ZS-1.6 What's left in an envelope stays there** next month. [A]
- **ZS-1.7 Overspending has to come from somewhere.** Either budget is moved from another envelope, or next month's To Budget starts lower by that amount. An envelope set to carry overspending keeps the negative itself instead. [A]
- **ZS-1.8 Assigning too much shows as a negative To Budget.** The plan then promises money that isn't there.
- **ZS-1.9 Bills that aren't monthly.** Divide the yearly cost by 12 and round up to the next cent. If the bill comes sooner than a year from now, the first months need more: what is still missing, divided by the months left, rounded up. [S] for the division
- **ZS-1.10 Uneven income.** Assign what is in the account, most important envelopes first. To plan ahead, start from a low month, not an average one. Sources differ here: one says the minimum you can count on, another says the lowest of the last six months or the average. The low figure is the safer one. [S], [P]
- **ZS-1.11 What it doesn't do.** It doesn't raise income, and it doesn't make costs fit when they are higher than income. It shows the gap. It takes regular time. Say so. [C]

## ZS-2 Common errors

| Error | Why it's wrong | Say instead |
|---|---|---|
| "Take the money you will receive" | Assigns money that may not come (ZS-1.1) | the money you have now |
| "Add this month's paychecks together" and assign the total | The same. The second paycheck isn't here yet | assign each paycheck when it arrives, and choose which envelopes it fills |
| "Spend every dollar" or "get to zero" with nothing after it | Reads as an empty account (ZS-1.2) | every dollar has a purpose, savings included |
| "Pay yourself", "put money in" or "transfer" for assigning | No money moves (ZS-1.4) | assign, or move budget |
| "Your card payment is an expense" | Counts the purchase twice (ZS-1.5) | the purchase was the spending |
| "The difference always comes out of next month" | Not when it is covered, and not when the envelope carries it (ZS-1.7) | "if you don't cover it" |
| 50/30/20 given as a rule to meet | It is one book's suggestion | leave it out, or call it a rule of thumb and name the book |
| "Zero-based budgeting" explained by how companies do it | A company justifies each cost again every period. A household doesn't | don't mix them |
| "You'll save more", "get out of debt faster", "stop overspending" | An outcome nobody can promise | what the person will be able to see and decide |

**Where these are now.**

- The article's first section says "Take the money you will receive". Its Maya section and its last list tell someone paid more often to add the month's paychecks together. All three break ZS-1.1.
- The article names and cites a competitor. D93 removes that.
- The lesson's overspending line leaves out "if you don't cover it" (ZS-1.7).

The rest of the article's arithmetic agrees with this file. The slug stays.

## ZS-3 A worked example

A paycheck of 320000 has arrived in Checking, which held 0. Nothing else is in the budget.

| Envelope | Assigned |
|---|---|
| Rent | 140000 |
| Groceries | 50000 |
| Emergency fund | 45000 |
| Car loan | 35000 |
| Fun | 20000 |
| Utilities | 18000 |
| Car insurance (144000 a year / 12) | 12000 |
| **Total** | **320000** |

- To Budget 320000 - 320000 = **0**. Checking still holds **320000**.
- Groceries cost 53000. The envelope is at 50000 - 53000 = **-3000**.
- **Covered:** move 3000 of budget from Fun. Fun 20000 to 17000, Groceries 0. No bank balance changes, and next month's To Budget starts at 0.
- **Not covered:** next month's To Budget starts at **-3000** and Groceries starts at 0. A paycheck of 320000 then leaves 317000 to assign.
- **Not covered, with the envelope set to carry it:** Groceries starts next month at **-3000** and To Budget at 0.
- Car insurance of 72000 due in 4 months with nothing set aside: 72000 / 4 = **18000** a month until then, not 12000.
- A yearly bill of 10000: 10000 / 12 = 833.33, so **834** a month, which sets aside 10008.

## ZS-4 Sources

All were read in December 2026.

- **[A] Actual's documentation:** `reference/actual/packages/docs/docs/getting-started/envelope-budgeting.md` and `packages/docs/docs/budgeting/index.md` (lines 7, 69-73, 98-104). It is the source for how the budget math behaves. It isn't for citing on the website.
- **[S] Colorado State University Extension, "Living on an Irregular Income":** https://extension.colostate.edu/resource/living-on-an-irregular-income. Plan from the minimum monthly income you can count on. Divide a yearly cost by twelve.
- **[P] Penn State Extension, "Budgeting with Irregular Income", updated April 22, 2025:** https://extension.psu.edu/budgeting-with-irregular-income. The lowest of the last six months, or the average.
- **[C] Chase, "Zero-based budgeting":** https://www.chase.com/personal/banking/education/budgeting-saving/zero-based-budgeting. Income minus everything assigned is zero. It takes time and is harder with uneven income. A bank's marketing page: prefer the two university extensions when citing.
- **The survey figures already in the article** (Federal Reserve, *Economic Well-Being of U.S. Households in 2025*, May 2026) were checked against the Fed's pages and are right: 63, 12, 59, 30, 22, 21 and 55 percent. The $1,000 to $1,999 median range was not rechecked.
- **Not read:** the Consumer Financial Protection Bureau's worksheets. Don't cite them for a claim on the strength of this file.
