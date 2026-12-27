# Interest words

Every word on the interest screens: buttons, labels, captions, notices, toasts, states and what VoiceOver says. They are final, so copy them as written. The screens are in `layouts.md` §23 and `mockups/interest.html`, and what each figure means is in `docs/finance/interest.md`. Braces hold what the core fills in, formatted by the core. The rough views, loan bills, part payments and forgiven interest aren't here yet.

## An account's summary

| Where | Words |
|---|---|
| Savings, third figure | Interest rate |
| Savings, the rate | {rate}% APY, or {rate}% for an interest rate |
| No rate, in the figure's place | Add a Rate… |
| Finding the rate, in the figure's place | Find It Now… |
| Finding the rate, under it | We'll ask again on {date} |
| Interest off, under the rate | Interest is off |
| Loan, lead | Balance owed |
| Loan, second figure | Including interest |
| Before an estimated figure | about |
| Loan, rate at 0% with a dated rate to come, under it | {rate}% from {date} |
| Loan being paid, rate | {rate}% |
| ⋯ menu on a savings account or loan without a rate | Add a Rate… |
| Loan on budget, in place of Add a Rate | Move Off Budget |

## Details

| Where | Words |
|---|---|
| Savings | Interest arrives |
| Its value | On the last day of each month, or On the {day} of each month, or Every 3 months on the {day} |
| Savings | On interest day |
| Its value | Ask me, or Add it |
| Savings, after the bank's figure arrives | {Month}'s estimate |
| Its value | {amount} lower than your bank's, or {amount} higher than your bank's, or Matched your bank's |
| Loan not being paid | Interest added since {date} |
| Loan not being paid | Interest on added interest |
| Its value | Not yet, or From {date}, or As it's added |
| Loan | Cleared |
| Loan | Uncleared |

## The rate popover

| Where | Words |
|---|---|
| Title | Interest rate |
| Field label | Rate |
| Date label | From |
| Date's first choice | Today, {Mon d} |
| Loan, caption | Not the APR, which includes fees |
| Footer link | All Rates… |
| Buttons | Cancel, Save |

## All rates

| Where | Words |
|---|---|
| Title | Interest rates |
| A future rate | From {date} |
| A rate between two others | {start} to {end} |
| The first rate | Before {date} |
| A loan rate confirmed on Update values, caption | Last checked {date} |
| Row ⋯ menu | Edit Rate…, Delete Rate… |
| Footer | Add a Rate…, Done |
| Loan, second section | Not being paid |
| A stretch still going | Since {date} |
| A stretch that ended | {start} to {end} |
| Caption on a stretch still going | Interest added so far |
| Caption on a stretch that ended | Interest added |
| Deleting the only rate, title | Delete the last rate? |
| Its body | This turns off interest for {account}. |
| Its button | Delete Rate |
| Shortening or deleting a stretch, title | Change this stretch?, or Delete this stretch? |
| Its body | This also removes the interest we added on {dates}, {amount} in all. |
| Its button | Remove Interest |
| Refused because a row is cleared | The interest added on {date} is cleared, so this stretch can't leave it out. |

## Interest on a savings account

| Where | Words |
|---|---|
| Title | Interest on {account} |
| Rate label | Rate |
| Unit pop-up | APY, Interest rate |
| Under Rate, APY chosen | Don't Know the Rate? |
| Under Rate, Interest rate chosen | About {rate}% APY |
| Interest rate chosen | Interest compounds |
| Its choices | Every day, When it's paid |
| On interest day | On interest day |
| Its choices | Ask me, Add it |
| Disclosure | More Options |
| More Options | Interest arrives |
| Its choices | Every month, Every 3 months |
| More Options | Last arrived on |
| More Options, on budget only | Goes to |
| Buttons | Cancel, Turn On Interest |
| Opened again, switch | Keep track of interest |
| Opened again, buttons | Cancel, Save |

## Loan details

| Where | Words |
|---|---|
| Title | Loan details |
| Rate label | Interest rate |
| Its caption | Not the APR, which includes fees |
| Under the rate field | Don't Know the Rate? |
| Question | Paying it now? |
| Its choices | Yes, Not right now |
| Paying | Payment |
| Starting to pay again | First payment |
| Not paying | Is interest still building? |
| Its caption | Yes if your statement shows accrued or unpaid interest, even with nothing due. |
| Its choices | Yes, No |
| Rate reminder | Check the rate |
| Its choices | Every month, Every 3 months, Every 6 months, Once a year, Never, it's fixed |
| Under the card, starting to pay again | We'll add interest one last time, through {date}. |
| Under the card, not paying and interest is charged | We'll add its interest to the balance on the last day of each month. |
| Under the card, starting to pay removes interest already added | This removes the interest we added on {dates}, {amount} in all. |
| Disclosure | More Options |
| More Options | Interest builds |
| Its choices | Every day, By the month |
| More Options, paying | Last payment |
| More Options, paying | Unpaid interest so far |
| More Options | Payment day |
| More Options, not paying | Not paying since |
| More Options, not paying | Interest on added interest |
| Its choices | Not yet, From a date…, As it's added |
| More Options | Lender |
| Buttons | Cancel, Save |
| An on-budget loan with added interest, moving on budget | This loan has interest we added to it, so it stays off budget. |

## Interest day

| Where | Words |
|---|---|
| Section | Needs you |
| Row title | {Month}'s interest |
| Row line | {rate}% APY, {start} to {end} |
| Row line, a rate change inside the period | {rate}% APY to {date}, then {rate}% APY |
| Row amount | about {amount} |
| Row buttons | Skip, Edit…, Add |
| Row ⋯ menu | Always Add It |
| Row ⋯ menu, on Accounts | Always Add It, Show Account |
| Several months, section header | Add All {n} |
| Part of a period, title | {Month}'s interest, from {date} |
| Part of a period, line | There's no rate for {start} to {end}. |
| Reconciled past the date, line | You've reconciled past {date}, so this may already be in your balance. |
| A row that may be the interest, title | Is this {month}'s interest? |
| Its line | {payee}, {amount} on {date} |
| Its buttons | No, Add {amount}, Yes, That's It |
| A booked figure that would now be different, title | {Month}'s interest now comes to {amount} |
| Its buttons | Keep {amount}, Use {amount} |
| Context menu on a typed row in a savings account | Mark as Interest |

## Editing a figure

| Where | Words |
|---|---|
| Title | {Month}'s interest |
| Savings, date label | Received on |
| Loan, date label | Charged on |
| Amount label | Amount |
| Caption, at 0 | If there was no interest, skip it instead. |
| Buttons | Cancel, Add |

## Toasts and announcements

| Where | Words |
|---|---|
| After Add or Edit | Added {month}'s interest |
| After several months at once | Added interest for {n} months |
| Toast button | Undo |
| VoiceOver, after adding | Added {month}'s interest, balance {balance} |

## Accounts

| Where | Words |
|---|---|
| Section header button | Add All Interest |
| Savings row line, one month | {Month}'s interest |
| Savings row line, several | {Month}'s interest, the first of {n} |
| Loan row, no payment for 90 days | Last paid on {date}. Are you still paying it? |
| Loan row, a payment while marked not paying | Paid {amount} on {date}. Are you paying it again? |
| Loan row button | Answer… |
| A loan whose rate is due for a check, beside its name | Rate last checked {date} |

## A loan's page

| Where | Words |
|---|---|
| Not paying, interest charged | You're not paying this loan right now, so we add its interest each month. |
| Not paying, at 0% | You're not paying this loan right now. |
| Link after either | Change… |
| No payment for 90 days, title | Are you still paying this loan? |
| Its line | Last paid on {date} |
| Its buttons | Yes, Still Paying, Not Right Now… |
| A payment while marked not paying, title | Are you paying this loan again? |
| Its line | Paid {amount} on {date} |
| Its buttons | Just This Once, Yes… |

## Paying a loan

| Where | Words |
|---|---|
| Section | How much is principal, and how much is interest? |
| Lines | Interest, Principal |
| Before a pre-filled interest figure | about |
| Interest already added, warning | We already added this loan's interest through {date}, so {amount} of this {amount} would be counted twice. |
| Its buttons | Cancel, Keep {amount}, Use {amount} |
| An interest part on a payment while we add the interest | We're already adding this loan's interest each month, so this would count it twice. |
| An interest row typed into a loan that's being paid | This loan's interest comes from its payments, so this would count it twice. |

## Finding the rate

| Where | Words |
|---|---|
| Title | Find the rate |
| Savings, first step | We'll work out the rate from how much the balance grows between now and the next time we ask. |
| Loan, first step | A loan statement may show the rate. If yours doesn't, we'll work it out from this balance and the next one. |
| Labels | Balance, On, Ask again on |
| Button | Ask Again on {Mon d} |
| On the day, Needs you title | What's the balance now? |
| Its line | It was {amount} on {date}. |
| Its button | Enter Balance… |
| Second step, labels | Balance now, On, Interest your bank paid |
| Under Interest your bank paid | This includes anything the register is missing, like a deposit. |
| Second step, button | Work It Out |
| Answer, savings title | {account} earns about |
| Answer, loan title | {account} charges about |
| Loan, daily choice caption | If interest builds every day, like most car loans |
| Loan, monthly choice caption | If it's charged by the month, like most mortgages |
| Loan, two rates fit | One more statement will tell them apart. |
| Answer buttons | Change the Numbers, Use {rate}% |
| Loan, two rates fit, first button | Wait for the Next One |
| Unusually high, warning | That's unusually high. A deposit missing from the register would look like this. |
| Unusually high, buttons | Use {rate}%, Change the Numbers |
| No rate, title | We couldn't find a rate |
| Less than recorded | The balance grew less than the money you recorded. |
| Its rows | Balance on {date}, Recorded since then, Balance on {date}, Missing |
| No interest in the dates | No interest showed up between these dates. |
| No interest paid yet | No interest has arrived since {date}. Try again after {date}. |
| Over 100% | That would be more than 100% a year. Check both balances. |
| Two payments, no one rate | These two payments don't fit one rate, so it may have changed. This is the rate from the newer one. |
| No rate, buttons | Show the Register, Change the Numbers |

## Update values

| Where | Words |
|---|---|
| Section | Loan rates |
| Row caption | Last checked {date} |
| Checkbox | Still {rate}% |
| Field placeholder | New rate |
| Row ⋯ menu | Don't Ask Again |

## Reconciling, closing and moving on budget

| Where | Words |
|---|---|
| Reconcile strip, title | First, {month}'s interest |
| Reconcile strip, line | {rate}% APY, {start} to {end} |
| Reconcile strip, buttons | Skip, Edit…, Add, Cancel |
| Closing, row | {Month}'s interest |
| Closing, row line | {rate}% APY, {start} to {end} |
| Closing, field | Final interest from the bank |
| Moving savings on budget, label | Interest goes to |
| Its caption | The {n} interest entries already here, {amount} in all, go there too, so they count as income in their own months and raise To Budget by {amount}. |
| Its caption, one entry | The interest entry already here, {amount}, goes there too, so it counts as income in its own month and raises To Budget by {amount}. |

## Import review

| Where | Words |
|---|---|
| Group | Is this the interest? |
| Choices | Use {bank's amount}, Keep {our amount}, Add both |
| Choices, when they entered the figure | Keep {their amount}, Use {bank's amount} |
| A loan that's being paid, under its interest line | This loan's interest comes from its payments. |

## Register

| Where | Words |
|---|---|
| Notes, an amount we worked out that the bank hasn't confirmed | Estimate |
| Default payee | Interest |
| Default envelope | Interest |

## Statements and reports

| Where | Words |
|---|---|
| Balance sheet and its PDF, a loan behind on payments | Plus about {amount} of unpaid interest |
| Income statement, expense line | Interest added to loans |
| Owner's equity, line | Interest earned off budget |
| Cash flow, line under Net Profit | Add back interest added to loans |
| Net profit page, line | Add back interest added to loans |
| Expenses by envelope, extra line | Interest added to loans |
| Sankey, source | Added to loans (no cash) |
| Debt paydown card and each loan, beside Debt paydown | {amount} of interest added to loans in these dates |
| Debt paydown card, under Owed on loans, a loan behind on payments | Plus about {amount} of unpaid interest |
| Forecast, a loan we add interest to | Includes estimated interest added to {loan}. |

## Tax

| Where | Words |
|---|---|
| Interest income, while some is estimated | Includes {amount} of estimated interest. Your bank's year-end statement has the exact figure. |
| Under the table, while interest waits | {Month}'s interest on {account} is waiting, so it isn't counted yet. |
| Its link | Show It |
| Details | Interest in accounts off budget, not counted above |
| Details, a year with a payment that covered added interest | Interest you paid on loans |
| Its value | Use your lender's year-end statement |
| Tax summary PDF, waiting | {n} interest entries are waiting and aren't counted. |
| Tax summary PDF, one waiting | 1 interest entry is waiting and isn't counted. |
| Tax summary PDF, off budget | Interest in accounts off budget, not counted above: {amount}. |
| Tax summary PDF, a year with a payment that covered added interest | For interest paid on loans, use your lender's year-end statement. |

## Export and import

| Where | Words |
|---|---|
| CSV, OFX and YNAB export, loss line | Interest rates and settings aren't in this file, but the interest already recorded is. |
| Export, entries waiting | {n} interest entries are waiting and aren't in this file. |
| Export, one entry waiting | 1 interest entry is waiting and isn't in this file. |
| Actual export, loss line | Actual doesn't show rate history or interest settings and won't add interest, but they come back when you import the file here. |
| Actual export, estimates in the file | {n} interest entries are estimates. Check them in Actual before syncing your bank. |
| Import of an Actual file that lost its interest records | {n} rows look like interest we added to a loan, but Net Profit isn't counting them. |
| Its button | Count in Net Profit |

## States

| Where | Words |
|---|---|
| Couldn't work it out | We couldn't work out this account's interest. {problem} |
| Its button | Try Again |
| A rate of 0 | 0% |

## VoiceOver

| Where | Words |
|---|---|
| The rate button | Interest rate, {rate} percent APY |
| A waiting row | {Month}'s interest, about {amount}, {rate} percent APY, {start} to {end} |
| A later waiting month, added | after {month}'s |
| A waiting row's actions | Add, Skip, Edit, Always Add It |
| Loan lead | Balance owed, {amount} |
| Loan second figure | Including interest, about {amount}, estimate |
| A register row tagged Estimate | estimate |
| Accounts row with a due rate check | Rate last checked {date} |
