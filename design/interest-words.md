# Interest, loan and bill words

Every word on the interest, loan and bill screens: buttons, labels, captions, notices, toasts, states and what VoiceOver says. They are final, so copy them as written. The screens are in `layouts.md` §13, §23 and §24 and `mockups/interest.html`, and what each figure means is in `docs/finance/interest.md` and `loans.md`. Braces hold what the core fills in, formatted by the core.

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
| Overpaid loan, lead, the amount above zero under it | Overpaid |
| Loan, second figure | Including interest |
| Before an estimated figure | about |
| Loan, rate at 0% with a dated rate to come, under it | {rate}% from {date} |
| Loan being paid, rate | {rate}% |
| ⋯ menu on a savings account or loan without a rate | Add a Rate… |
| ⋯ menu on a savings account with a rate, on its page and on Accounts | Interest Settings… |
| Loan on budget, in place of Add a Rate | Move Off Budget |

## Details

| Where | Words |
|---|---|
| Savings | Interest arrives |
| Its value | On the last day of each month, or On the {day} of each month, or Every 3 months on the {day} |
| Savings | On interest day |
| Its value | Ask me, or Add it |
| Savings, after the bank's figure arrives | {Month}'s estimate |
| Its value | {amount} lower than your bank's, or {amount} higher than your bank's. No row when the difference is 0 |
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
| Date's second choice, with a date picker beside it | A date |
| Loan, caption | Not the APR, which includes fees |
| Loan whose interest builds every day, disclosure | More Options |
| Its checkbox | Interest a payment doesn't cover is forgiven |
| Footer link | All Rates… |
| Buttons | Cancel, Save |

## Rate fields

Every field that takes a rate.

| Where | Words |
|---|---|
| Not a number | We can't read {what was typed} as a rate. Enter a percent, such as 6.25. |
| Nothing typed | Enter a percent, such as 6.25. |
| Savings, below 0 or above 100 | Enter a rate from 0% to 100%. |
| Loan, below 0 or above 1,000 | Enter a rate from 0% to 1,000%. |
| Loan, above 100, the first time it's saved, before the next Save goes ahead | {rate}% is more than 100% a year. If that's the loan's rate, go ahead. |
| VoiceOver, the same on Update values | {loan}: and then the same line |
| More than 5 decimal places | Round the rate to 5 decimal places. |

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
| Loan, second section | When we add interest |
| A stretch still going | Since {date} |
| A stretch that ended | {start} to {end} |
| Caption on a stretch still going | Not being paid, interest added so far |
| Caption on a stretch that ended | Not being paid, interest added |
| Caption on a stretch of payments kept whole, still going | Payments kept whole, interest added so far |
| Caption on a stretch of payments kept whole, ended | Payments kept whole, interest added |
| Stretch row ⋯ menu | Edit Stretch…, Delete Stretch… |
| Editing a stretch, popover title | Not being paid, or Payments kept whole |
| Its labels | From, To |
| To, its choices | Still going, or a date |
| To, its second choice, with a date picker beside it | A date |
| Its buttons | Cancel, Save |
| Editing a stretch, what new dates add when they change nothing already there, one entry | Saving adds an interest entry of {amount} on {date}. |
| The same, several entries | Saving adds interest entries from {first} to {last}, {amount} in all. |
| Saving a past stretch when a later payment's interest covers some of its days, warning | The payment on {date} has {interest} of interest, but only {built} built up after this stretch, so {overlap} of it would be counted twice. |
| Its buttons | Cancel, Keep {interest}, Use {built} |
| Deleting the only rate, title | Delete the last rate? |
| Its body | This turns off interest for {account}. |
| Its button | Delete Rate |
| Refused because a row is cleared | The interest added on {date} is cleared, so this change can't leave it out. |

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
| Refused, on budget with no type while it owes money | This account has no type and owes money, so it's listed under Credit, which doesn't keep track of interest. Set its type with Account Type…, or turn on interest once its balance is above 0. |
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
| Not paying, interest not building | Interest starts again |
| Its choices | Not sure yet, or a date |
| Its second choice, with a date picker beside it | A date |
| Not paying, a loan with a bill, switch | Pause its bill |
| Paying again, a loan whose bill is paused, switch | Resume its bill |
| Under either switch | {amount} on the {day} |
| Switch, always there, off to start | Balance includes unpaid interest |
| Rate reminder | Check the rate |
| Its choices | Every month, Every 3 months, Every 6 months, Once a year, Never, it's fixed |
| Under the card, starting to pay again | We'll add interest one last time, through {date}. |
| Under the card, not paying and interest is charged, interest builds every day | We'll add this loan's interest to the balance on the last day of each month. |
| The same, interest builds by the month | We'll add this loan's interest to the balance each month. |
| Under the card, when payments in days that stop being covered have no interest recorded and nothing else changes | The payments on {dates} have no interest recorded, so once you save, the balance will be too low by the interest in them. |
| The same, one payment | The payment on {date} has no interest recorded, so once you save, the balance will be too low by the interest in it. |
| Under the card, what saving adds when it changes nothing already there, one entry, before the sentence about each month | Saving adds an interest entry of {amount} on {date}. |
| The same, several entries | Saving adds interest entries from {first} to {last}, {amount} in all. |
| Disclosure | More Options |
| More Options | Interest builds |
| Its choices | Every day, By the month |
| More Options, paying | Last payment |
| Last payment, a new monthly loan with no payment yet | None yet |
| Last payment, its other choice, with a date picker beside it | A date |
| Under it, a date before a payment the register has | The register has a payment on {date}, so choose that date or a later one, or change or delete that payment first. |
| Under it, the same loan | First payment due |
| More Options, paying | Unpaid interest |
| Its caption, {date} being the latest payment's | From your statement, after the payment on {date}. {amount} is already in the balance. |
| Its caption, a loan never paid | From your statement, on {date}. {amount} is already in the balance. |
| Either caption, no unpaid interest in the balance | The first sentence only |
| Under More Options, a figure lower than what the balance has | The balance has {amount} more unpaid interest than this, and saving won't lower it. If your statement is right, correct an interest entry. |
| Under More Options, a figure higher than what the loan holds, because its entry has an amount we don't change | Your figure is {amount} more than this loan holds. To add the difference, change the unpaid interest entry on {date} in the register. |
| Its button, instead of Save, when saving changes interest already there | Review Changes… |
| More Options | Payment day |
| More Options, not paying | Not paying since |
| More Options, not paying | Interest on added interest |
| Its choices | Not yet, From a date, As it's added |
| More Options | Lender |
| Refused because a row is cleared | The interest added on {date} is cleared, so this change can't leave it out. |
| Buttons | Cancel, Save |
| An on-budget loan with added interest, moving on budget | This loan has interest we added to it, so it stays off budget. |

## Interest changes

| Where | Words |
|---|---|
| Title | Interest changes for {loan} |
| Net change, with its amount | Interest goes up, or Interest goes down |
| Net change of 0 | Interest stays the same |
| Under it, when more than one section shows, naming only those | {n} changed, {n} added, {n} removed and {n} kept as they are |
| Payments with no interest recorded, warning | The payments on {dates} have no interest recorded, so after this the balance will be too low by the interest in them. |
| The same, one payment | The payment on {date} has no interest recorded, so after this the balance will be too low by the interest in it. |
| Sections, in this order | Changed, Added, Removed, Kept as they are |
| Why one is kept | Cleared, Reconciled, or Amount you entered |
| The same, for unpaid interest typed in Loan details | Unpaid interest, cleared, or Unpaid interest, reconciled, or Unpaid interest, amount you entered |
| In the same place on a row that changes, is added or is removed, for unpaid interest typed in Loan details | Unpaid interest |
| Buttons, from Loan details or an edited stretch | Back, Save |
| Buttons, deleting a stretch | Cancel, Delete Stretch |
| Buttons, keeping payments whole | Cancel, Keep Payments Whole |
| Buttons, a found rate | Back, Use {rate}% |
| Not saved, because the loan changed meanwhile | This loan changed while the list was open, so we saved nothing. The list now shows what happens if you go ahead. |
| The same, and nothing already on it would change now | This loan changed while the list was open, so we saved nothing. Saving now won't change any interest already on it. |
| Not saved, because what the press adds is different now | This loan changed while this was open, so we saved nothing. Check the new figures before you go ahead. |
| VoiceOver, another amount | {date}, {amount}, changes to {amount} |
| VoiceOver, another date | {date}, {amount}, moves to {date} |
| VoiceOver, both | {date}, {amount}, changes to {amount} on {date} |
| VoiceOver, added or removed | {date}, {amount} |
| VoiceOver, any of them for unpaid interest typed in Loan details | {date}, unpaid interest, {amount}, then the rest |
| VoiceOver, kept | {date}, {amount}, cleared, or reconciled, or amount you entered |
| VoiceOver, hint on the main button | Interest goes down, {amount} |

## Interest day

| Where | Words |
|---|---|
| Section | Needs you |
| Row title | {Month}'s interest |
| Row line | {rate}% APY, {start} to {end} |
| Row line, a rate change inside the period | {rate}% APY to {date}, then {rate}% APY |
| Row amount | about {amount} |
| Row buttons | Skip, Edit…, Add |
| Row ⋯ menu | Always Add It, Change Rate… |
| Row ⋯ menu, on Accounts | Always Add It, Change Rate…, Show Account |
| Several months, section header | Add All {n} |
| More than 4 months, the row for the months not shown, title | {n} more months of interest, or 1 more month of interest |
| Its amount, in the row's figure column, their total | about {amount} |
| Its line, only when a rate among them isn't on a row shown; {rate} is 4.40% APY, or 7.25% on a loan | At {rate}, or At {rate} and {rate}, or for three or more, At rates between {lowest} and {highest} |
| Its button | Show Them, or Show It |
| Part of a period, title | {Month}'s interest, from {date} |
| Part of a period, line | There's no rate for {start} to {end}. |
| Reconciled past the date, line | You've reconciled past {date}, so this may already be in your balance. |
| Later payments may have paid part of it, line | Later payments may already include {amount} of this as interest, leaving {amount} to record. |
| Later payments may have paid all of it, line | Later payments may already include all of this as interest, leaving nothing to record. |
| A row that may be the interest, title | Is this {month}'s interest? |
| Unpaid interest typed in Loan details, its row's title and the heading of its Edit… | Unpaid interest on {date} |
| Its line, when none of the lines above applies | Brings the loan's unpaid interest up to what you entered |
| Its row when another may be it, title | Is this the unpaid interest on {date}? |
| Its booked figure that would now be different, title | The unpaid interest entry on {date} is now {amount} |
| Its line | {payee}, {amount} on {date} |
| Its buttons | No, Add {amount}, Yes, That's It |
| A booked figure that would now be different, title | {Month}'s interest now comes to {amount} |
| Its buttons | Keep {amount}, Use {amount} |
| Many of those, the row for the ones not shown, title | {n} more months of interest now come to different amounts, or 1 more month of interest now comes to a different amount |
| Its line, one or several, {recorded} what the books hold for them now and {now} what they'd come to | {recorded} in your books, now about {now} |
| Its button | Show Them, or Show It |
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
| After Add or Edit on unpaid interest typed in Loan details, by where it was put | Added the unpaid interest on {date} |
| After several months at once | Added interest for {n} months |
| After a change to a loan's setup that adds none, one month | Changed {month}'s interest |
| The same, several months | Changed interest for {n} months |
| Either, for only unpaid interest typed in Loan details | Added the unpaid interest on {date}, or Changed the unpaid interest on {date} |
| Either, for several entries with any of those among them | Added {n} interest entries, or Changed {n} interest entries |
| After the payment that unpaid interest typed in Loan details is about moves, and the entry with it | Moved the unpaid interest to {date} |
| Toast button | Undo |
| VoiceOver, after adding | Added {month}'s interest, balance {balance} |

## Accounts

| Where | Words |
|---|---|
| Section header button | Add All Interest |
| Savings row line, one month | {Month}'s interest |
| Savings row line, several | {Month}'s interest, the first of {n} |
| Loan row line, when its first is unpaid interest typed in Loan details | Unpaid interest on {date}, or Unpaid interest on {date}, the first of {n} |
| Loan row, no payment for 90 days | Last paid on {date}. Are you still paying it? |
| Loan row, the same with no payment ever | No payments recorded yet. Are you still paying it? |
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
| Its line, no payment ever | No payments recorded yet |
| Its buttons | Yes, Still Paying, Not Right Now… |
| A payment while marked not paying, title | Are you paying this loan again? |
| Its line | Paid {amount} on {date} |
| Its buttons | Just This Once, Yes… |
| A payment recorded as one transfer, title | Part of the payment on {date} was interest |
| Its line | All {amount} came off the balance, though about {interest} of it was interest and shouldn't have. |
| The same, when the interest is the whole payment, title | The payment on {date} looks like all interest |
| Its line | All {amount} came off the balance, but none of it should have, since it all looks to have been interest. |
| Its button | Split Payment… |
| Its ⋯ menu | Add Interest to the Balance from {date}… |
| What that asks, title | Add interest to the balance from {date}? |
| Its first sentence, one entry due already | This adds an interest entry of {amount} on {date}. |
| The same, several entries | This adds interest entries from {first} to {last}, {amount} in all. |
| After it, always, interest builds by the month | We'll add this loan's interest to the balance each month. |
| The same, interest builds every day | We'll add this loan's interest to the balance on the last day of each month. |
| After that, always | This doesn't put back any escrow or fees, which only splitting a payment into principal, escrow and fees does. |
| Its buttons | Cancel, Add Interest |
| Above all of it, when the figures changed before the press | This loan changed before you pressed Add Interest, so we added nothing. These are the new figures. |
| Its sheet, title | Split the payment on {date} |
| Its sheet, buttons | Cancel, Split Payment |
| Graph card title | Balance owed over time |
| Graph hover, after the date, a day it is owed | {amount} owed |
| Graph hover, after the date, an overpaid day | {amount} overpaid |

## Paying a loan

| Where | Words |
|---|---|
| Section | How much is principal, and how much is interest? |
| Lines | Interest, Principal |
| Before a pre-filled interest figure | about |
| Under Interest, left blank because a later payment has interest | The payment on {date} may already include this interest. |
| Interest already added, warning | We already added this loan's interest through {date}, so {amount} of this {amount} would be counted twice. |
| After it, one later payment with interest | The payment on {date} already has {interest} of interest. |
| After it, several later payments | Later payments already have interest: {interest} on {date}, {interest} on {date} and {interest} on {date}. |
| Its buttons, with Use naming only the new interest, 0.00 when none is new | Cancel, Keep {amount}, Use {amount} |
| Under Interest, left blank while we add the interest | If your lender put part of this toward interest, type that here, and it comes off interest we haven't added yet. |
| An interest part above what has built, while we add the interest | The same warning as interest already added |
| An interest row typed into a loan that's being paid | This loan's interest comes from its payments, so this would count it twice. |

## Bills

The cards, lanes, summary and calendar keep the words they have in the app. These are the new ones.

| Where | Words |
|---|---|
| Card word, a date paid in part | still due |
| Card word, a paycheck received in part | still coming |
| Card caption, a date paid in part | {paid} of {amount} paid |
| The same, on a card with more than one unpaid date | Paid {paid} toward {date} |
| Card caption, a paycheck received in part | {received} of {amount} received, or {received} of about {amount} received |
| The same, on a card with more than one expected date | Received {received} toward {date} |
| Paid card foot, a date paid in part | {amount} still due |
| Paid card foot, a paycheck received in part | {amount} still coming |
| Card caption, a date with its own amount | Usually {amount} |
| Card ⋯ menu, a date paid in part, in place of Skip Once | Skip the Rest |
| Card ⋯ menu, a coming date, under Skip Once | Change Amount for {date}… |
| Its popover, title | {name} on {date} |
| Its popover, label | Amount |
| Its popover, buttons | Cancel, Save |

## Mark Paid and Mark Received

| Where | Words |
|---|---|
| Under Amount, when it's short | The other {amount} |
| Its choices, money out | Still due, That's all |
| Its choices, money in | Still coming, That's all |
| Caption, an amount that pays more than one date, money out | Pays {date} and {date}, or Pays {date}, {date} and {date} |
| Caption, the same, money in | Covers {date} and {date}, or Covers {date}, {date} and {date} |
| Caption, an amount that pays only the oldest of several dates | Pays {date}, or Covers {date} |
| Takeover title, a bill with lines or a loan | Mark {name} paid |
| Takeover labels | Paid on, Amount |
| Takeover buttons | Cancel, Mark Paid |
| Under a loan's lines, interest already added | The same warning as Paying a loan |
| Its buttons, one loan | Cancel, Keep {amount}, Use {amount} |
| Its buttons, two loans | Cancel, Keep Both as Typed, Use New Interest for Both |
| Its buttons, three loans or more | Cancel, Keep All as Typed, Use New Interest for All |

## A bill with lines

| Where | Words |
|---|---|
| Editor, last item in the Envelope pop-up | Split… |
| Editor and Mark Paid, section | Split |
| The line that takes the remainder, before its figure | the rest |
| A line's ⋯ menu | Make This the Rest, Remove Line |
| Editor footer, first button | Add Split Line |

## A bill that pays a loan

| Where | Words |
|---|---|
| Editor, in place of Envelope, once Payee is a loan | Principal |
| Editor caption, only when the bill already has at least one payment that wasn't a transfer into that loan | Earlier payments stay as spending, so they don't lower {loan}'s balance. |
| Editor caption, Payee changed from a loan to anything else, before saving | From now on, its payments count as spending and won't lower {loan}'s balance. |
| Card caption, a bill that waits because its amount isn't what it was last paid with | Last paid {amount} |
| Before its date, in place of Auto-posts | Mark Paid… |
| Mark Paid, section | How much is principal, and how much is interest? |
| Its lines | Interest, Escrow, Principal |
| Before interest we worked out | about |
| Under Escrow, a bill that waits because the amount differs | Last time's, when you paid {amount} |
| Under Escrow, a first payment | Enter what your statement shows, or 0 if there isn't any. |
| A bill for several loans, each section | {loan} |
| Its first line | Its share |
| Checkbox under the lines, a new payment, starts unticked | Budget {amount} in {envelope} |
| The same, for a loan whose interest is counted twice, where the two answers differ | Budget the principal in {envelope} |
| The same, for several envelopes where none has an amount | Budget each loan's principal in {envelope} and {envelope}, or {envelope}, {envelope} and {envelope} |
| Toast, To Budget had less than that | Marked {name} paid and budgeted {funded} of {amount}, all To Budget had |
| Toast, To Budget had nothing | Marked {name} paid. To Budget had nothing left for {envelope}. |
| A paid-off loan's card, word | owed |
| Its date line | Paid off {date} |
| Its button | End Bill |

## Money coming into the budget

| Where | Words |
|---|---|
| Move money, the transaction sheet and a split line, section | Where is this money from? |
| Its choices | Loan or debt, Savings or investments, Something else |
| Envelope, nothing chosen | Choose an envelope |
| Under Envelope, from a loan with Something else chosen | Borrowed money isn't income, so income envelopes aren't listed. |
| Mark as Move Money, title | Mark as move money |
| Its labels | From, To, Amount |
| Warning, a deposit from a loan filed in an income envelope | Borrowed money isn't income, so this deposit moves out of {envelope}. |
| Warning, a deposit from a house or vehicle filed in an income envelope, shown once when that envelope is dropped and not again if an income envelope is picked under Something else | Money from {account} isn't income, so this deposit moves out of {envelope}. |
| Its buttons | Cancel, Mark as Move Money |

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
| Under the answer, what using it adds when it changes nothing already there, one entry | Using this rate adds an interest entry of {amount} on {date}. |
| The same, several entries | Using this rate adds interest entries from {first} to {last}, {amount} in all. |
| Answer buttons | Change the Numbers, Use {rate}% |
| Loan, two rates fit, first button | Wait for the Next One |
| Unusually high, warning | That's unusually high. A deposit missing from the register would look like this. |
| Unusually high, buttons | Use {rate}%, Change the Numbers |
| No rate, title | We couldn't find a rate |
| Less than recorded | The balance grew less than the money you recorded. |
| Its rows | Balance on {date}, Recorded since then, Balance on {date}, Missing |
| No interest in the dates | No interest showed up between these dates. |
| No interest paid yet | No interest has arrived since {date}. Try again after {date}. |
| Savings, over 100% | That would be more than 100% a year. Check both balances. |
| Loan, above 100%, the first time it's used, before the next press goes ahead | {rate}% is more than 100% a year. Check both balances, and if they're right, go ahead. |
| Loan, over 1,000% | That would be more than 1,000% a year. Check both balances. |
| Two payments, no one rate | These two payments don't fit one rate, so it may have changed. This is the rate from the newer one. |
| No rate, buttons | Show the Register, Change the Numbers |

## Update values

| Where | Words |
|---|---|
| First section, when Loan rates is also there | Today's values |
| Section | Loan rates |
| Row caption | Last checked {date} |
| Checkbox | Still {rate}% |
| Field placeholder | New rate |
| Row ⋯ menu | Don't Ask Again |
| Row caption after Don't Ask Again, before Save | We won't ask again |
| Its ⋯ menu | Keep Asking |

## Reconciling, closing and moving on budget

| Where | Words |
|---|---|
| Reconcile strip, title | First, {month}'s interest, or First, the unpaid interest on {date} |
| Reconcile strip, line | {rate}% APY, {start} to {end} |
| Reconcile strip, buttons | Skip, Edit…, Add, Cancel |
| Closing, row | {Month}'s interest |
| Closing, row line | {rate}% APY, {start} to {end} |
| Closing, field | Final interest from the bank |
| Closing, with that field filled in | Before it closes, its balance of {balance} and the final interest from your bank move to the account you choose. |
| The same, with a balance of 0 | Before it closes, the final interest from your bank moves to the account you choose. |
| Moving savings on budget, label | Interest goes to |
| Its caption | Its {n} interest entries, {amount} in all, become income in the months they arrived. |
| Its caption, one entry | Its interest entry, {amount}, becomes income in the month it arrived. |

## Import review

| Where | Words |
|---|---|
| Group | Is this the interest? |
| Choices | Use {bank's amount}, Keep {our amount}, Add both |
| Choices, when they entered the figure | Keep {their amount}, Use {bank's amount} |
| A possible match for a month that's still waiting, caption | {Month}'s interest, about {amount}, is waiting. |
| Its choices | Add as {month}'s interest, Add as new |
| A possible match for a month with no entry and none waiting, caption | {Month}'s interest comes to about {amount}. |
| Its choices | Add as {month}'s interest, Add as new |
| A possible match for unpaid interest typed in Loan details, waiting, caption | The unpaid interest entry on {date}, {amount}, is waiting. |
| The same, with no entry and none waiting, caption | The unpaid interest entry on {date} is {amount}. |
| Its choices, either way | Add as the Unpaid Interest on {date}, Add as new |
| The same, with an entry already in the register, caption | Unpaid interest on {date} |
| Another line for a month the bank already sent, caption | {Month} already has interest from your bank. |
| The same for unpaid interest typed in Loan details, caption | The unpaid interest entry on {date} already has your bank's figure. |
| Summary, taking the bank's figure, one | replaces 1 interest entry with your bank's figure |
| Summary, taking the bank's figure, several | replaces {n} interest entries with your bank's figures |
| A loan that's being paid, under its interest line | This loan's interest comes from its payments. |
| A row equal to what's left on a bill's date, choice | Mark {name} paid for {date}, or Mark {name} received for {date} |
| A smaller row with the bill's payee and account, choice | Put toward {name} for {date} |
| Under that choice | The other {amount} |
| Its choices, money out, starting on Still due | Still due, That's all |
| Its choices, money in, starting on That's all | Still coming, That's all |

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
| Cash flow, line under Net profit | Add back interest added to loans |
| Net profit page, line | Add back interest added to loans |
| Expenses by envelope, extra line | Interest added to loans |
| Money flow, source | Added to loans (no cash) |
| Debt paydown card and each loan, beside Debt paydown | {amount} of interest added to loans for these dates |
| Debt paydown card, under Owed on loans, a loan behind on payments | Plus about {amount} of unpaid interest |

## Tax

| Where | Words |
|---|---|
| Interest income, while some is estimated | Includes {amount} of estimated interest. Your bank's year-end statement has the exact figure. |
| Interest paid, while some is estimated | Includes {amount} of estimated interest. Your lender's year-end statement has the exact figure. |
| Under the table, while interest waits | {Month}'s interest on {account} is waiting, so it isn't counted yet. |
| The same, several on one account | {n} interest entries on {account} are waiting, so they aren't counted yet. |
| The same, several accounts | {n} interest entries across {count} accounts are waiting, so they aren't counted yet. |
| Its link, one or several | Show It, Show Them |
| Details | Interest in accounts off budget, not counted above |
| Details, a year with a payment that covered added interest | Interest you paid on loans |
| Its value | Use your lender's year-end statement |
| Tax summary PDF, waiting | {n} interest entries are waiting and aren't counted. |
| Tax summary PDF, one waiting | 1 interest entry is waiting and isn't counted. |
| Tax summary PDF, off budget | Interest in accounts off budget, not counted above: {amount}. |
| Details and the PDF, while some of it is estimated | {amount} of the interest off budget is estimated. |
| Tax summary PDF, a year with a payment that covered added interest | For interest paid on loans, use your lender's year-end statement. |

## Export and import

| Where | Words |
|---|---|
| CSV, OFX and YNAB export, loss line | Interest rates and settings aren't in this file, but the interest already recorded is. |
| Export, entries waiting | {n} interest entries are waiting and aren't in this file. |
| Export, one entry waiting | 1 interest entry is waiting and isn't in this file. |
| Actual export, loss line | Actual doesn't show rate history or interest settings and won't add interest, but they come back when you import the file here. |
| Actual export, estimates in the file | {n} interest entries are estimates. Check them in Actual before syncing your bank. |
| Import of an Actual file that lost its interest records | {n} entries look like interest we added to a loan, but Net profit isn't counting them. |
| The same, one entry | 1 entry looks like interest we added to a loan, but Net profit isn't counting it. |
| Its button | Count in Net profit |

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
| A waiting row's actions | Add, Skip, Edit, Always Add It, Change Rate |
| The row for waiting months not shown | {n} more months of interest, about {amount}, or 1 more month of interest, about {amount} |
| The same, when its line shows rates, added | at {rate} percent APY, or at {rate} percent APY and {rate} percent APY, or at rates between {lowest} percent APY and {highest} percent APY; a loan's say percent alone |
| Its button | Show Them, or Show It, as on screen |
| The row for changed months not shown | {n} more months of interest now come to different amounts, or 1 more month of interest now comes to a different amount |
| The same, its line, added | {recorded} in your books, now about {now} |
| Loan lead | Balance owed, {amount} |
| Overpaid loan lead | Overpaid, {amount} |
| Loan second figure | Including interest, about {amount}, estimate |
| A loan's graph | Balance owed from {date}, {amount}, to {date}, {amount}, {change} |
| The same, last day overpaid | Balance owed from {date}, {amount}, to {date}, overpaid by {amount} |
| The same, first day overpaid | Balance owed from {date}, overpaid by {amount}, to {date}, {amount} |
| The same, both overpaid | Overpaid from {date}, {amount}, to {date}, {amount} |
| A loan's audio graph, axis | Balance owed |
| A register row tagged Estimate | estimate |
| Accounts row with a due rate check | Rate last checked {date} |
| A card paid in part | {name}, {amount} still due, {date}, {paid} of {amount} paid |
| The paid card for that part | {name}, {amount} paid, {date}, {amount} still due |
| A split line that takes the remainder | {line}, {envelope}, the rest, {amount} |
| A split line's actions | Make This the Rest, Remove Line |
