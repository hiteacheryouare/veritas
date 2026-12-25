# AI answers (R-AI-1)

Status: draft, revised for the PR #93 review round, with budget habits (AI-10) and wording (AI-11), then revised again for advice questions: budget room (AI-13) and advice answers (AI-14), which change AI-1.2, AI-1.6, AI-10.9, AI-11 and AI-12.7, and then for caveat lines (AI-11.7), which change AI-10.8, AI-10.9, AI-13.8 and AI-14.4 to AI-14.11, and then for the envelope wording (AI-11.8, 2026-12-21), which changes the quoted strings of AI-2 to AI-4, AI-7.5, AI-8 to AI-14 and no figure, and then for direct answers (AI-15, 2026-12-24), which adds routes that skip the model and three read tools, and changes AI-10, AI-11.3, AI-11.4 and AI-11.5. Owner: Fred. Builds on classification.md (CLS-n) and statements.md (ST-n). Applies to the on-device assistant's read-only Q&A. Amounts are integer minor units. The core computes every figure, including the habits averages (AI-10.5), the room figures (AI-13.5) and the `Everything else` sum (AI-12.5), and the app only formats them. Examples use made-up names and amounts, a 2-place currency written as `$` unless an example says otherwise, and cents in the data lines.

## AI-1 Who computes what

- **AI-1.1** The app resolves the period from the user's words against today's date, the core computes every figure, and the app formats the answer. The model never computes a date, a sum, a difference, a percentage or a conversion, and never states a figure that no tool returned.
- **AI-1.1a** The model's instructions carry this sentence exactly: "Call a tool for every question about money, every time, even one asked before. Every figure you give must come from a tool you called for this question." A figure from an earlier answer in the conversation is not a figure from a tool called for this question. The block headed `Figures from the budget` that the app attaches to an advice question (AI-14.4) is a tool result for that question, so its figures count as figures from a tool.
- **AI-1.2** **Lookups.** When a tool answers the question, the tool's first line is the answer. The model may add words around it but never changes a figure, a label or a date range. The model's instructions carry this sentence exactly: "When a tool answers the question, start your answer with the first line the tool returns, copied exactly. It names the figure and the dates it covers, and it is the answer: the lines after it are detail, even one with the same word, and never replace it. Then copy the tool's other lines as they are. Keep anything you add to one short sentence." A later line that shares a word with the question, such as an envelope line under a total, is detail and never the answer. This rule covers lookups only. An advice answer (AI-14) is built from the `Figures from the budget` block, is not a copy of it, and has no first line to copy.
- **AI-1.3** The model offers no figure for a range no tool returned. A question about a range the tools cannot resolve gets the tool's own refusal, not an estimate. The model's instructions carry this sentence exactly: "Never give a figure for a time range a tool did not return. If a tool refuses the range, say so."
- **AI-1.4** No tool writes anything. Hypothetical questions never touch real data.
- **AI-1.5** Every amount is formatted by the app with the currency symbol and places (CLS-12.3). The templates below write `<amount>` for that text, and write a negative with `-`, where the app prints its minus sign (U+2212). The model never reformats an amount. Every amount is on the one scale (CLS-12.15). AI-7 prints the Budget screen's figures as that screen formats them.
- **AI-1.6** **Grounding.** Every figure, and every envelope or group name, in an answer appears in the output of a tool called for that question, or in the `Figures from the budget` block built for that question (AI-14.4). A figure or name the tools or the block did not return, such as an invented category presented as if a tool had returned it, violates AI-1.1. This is a testable rule. The real-model evaluation reads the tool's own output, or the block, for the same question and fails the answer when:
  - for a lookup: its headline figure and dates are not the tool's first line (AI-1.2), or
  - its set of figures is not a subset of the tool's figures (for an advice answer, of the block's figures, each printed as the block prints it), or
  - it names an envelope or group the tool did not name (for an advice answer, one the block did not name), or
  - for an advice answer: it breaks a sentence rule of AI-14.5 or AI-14.6.

  The by-category questions (AI-12) and the advice questions (AI-14) are checked this way.
- **AI-1.7** **A read that cannot finish.** When a core read overflows a checked sum, such as the habits sums of AI-10.5, the room sums of AI-13.5 or the `Everything else` sum of AI-12.5, it returns an error and never a figure. The tool turns that error into one answer line, copied exactly: `These figures are too large to add up exactly, so there is no figure to give.` That line is the whole answer, and it is the "first line" of AI-1.2 with nothing after it. No estimate, partial list or rounded figure follows, and the model repeats the line and adds nothing, not even the one short sentence AI-1.2 otherwise allows. For an advice question the app shows the same line as the answer and does not call the model, because there is no block to build (AI-14.4). AI-1.3's refusal is about a time range the tools cannot resolve and does not cover this case. Any other read error (a budget that cannot be read, a cancelled read) is the app's own failure message, shown by the panel, and never an answer written by the model. **Code follow-up:** today the overflow surfaces as the core's error text, and the tool should return the line above.

## AI-2 Spending (CLS-6, ST-1)

- **AI-2.1** "Spending" is the Expenses line of Net Profit: `expense_total` (CLS-6), the same figure as ST-1 for the same period. Refunds reduce it and it can be negative (ST-1.2). Hidden and archived categories are included and labeled (ST-1.3).
- **AI-2.2** `spending(period)` answers with three parts, in this order:
  1. `Spending, <range>: <expense_total>`
  2. `This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`
  3. The heading `Spending by group, <range>:`, then one line per category group, for example `Everyday: $512.00`, then the lines of AI-2.5.
- **AI-2.3** The assistant never calls transfers, card payments, net cash flow, debt paydown or savings "spending", and never calls a refund income (CLS-2, ST-1.1). When a question calls any of them spending, the answer contains this sentence exactly: "Transfers, card payments, net cash flow, debt paydown and savings are never spending."
- **AI-2.4** The ST-10.10 cards (including "Monthly spending") use raw cash movement and are not this figure. The assistant never quotes a dashboard card number as spending.
- **AI-2.5** The group lines reconcile to `expense_total` to the cent, like the ST-10.8 Total. A group line uses the ST-10.3 label of the group, for example `Everyday (hidden)`, and a group with no name reads `Unnamed group`. After the group lines come one line for each expense amount that belongs to no group:
  - rows with no category: `Uncategorized: <amount>` (CLS-4 row 15). It can be negative, because a positive uncategorized row reduces expenses.
  - a category whose group record no longer exists is in no group, and shows by its own ST-10.3 label, for example `(deleted) Old Gym: $12.00`.

## AI-3 Categories and groups

- **AI-3.1** **One figure per kind.** For a category or group and a period, each figure is the CLS-6 sum over rows of one row kind (`expense`, `income`, `debt_principal`, `savings_contribution`) whose resolved category (CLS-1) is that category, or any category currently in that group. A group's Spending counts only `expense` rows, never every row of the group's categories. The category's own kind is never a second classifier (CLS-3, CLS-4): a purchase booked to a debt or savings category with no transfer is an `expense` row (CLS-4 row 14, `misfiled`) and counts as Spending. The category's kind is read in two places only, AI-3.4 and AI-10.2.
- **AI-3.2** Totals are summed in integer cents in the core over the same classified rows as the Net Profit screen (CLS-1, CLS-6), so a figure equals its line in the drill-down (ST-1.6). Signs follow CLS-6: Expenses, Debt paydown and Savings are positive for money out, Income is positive for money in.
- **AI-3.3** **Lines.** The answer lists every kind that has at least one row, in the order Expenses, Income, Debt paydown, Savings, each with its own label:
  - `Spending on <label>, <range>: <amount>`
  - `Income from <label>, <range>: <amount>`
  - `Debt paydown for <label>, <range>: <amount>. It is not spending.`
  - `Savings for <label>, <range>: <amount>. It is not spending.`

  The first line is followed by `From <n> transactions, on the Expenses line of the Net Profit report.` (`on the Income line` for an Income first line). It reads `From 1 transaction` for one. n counts the classified rows of that line's kind: split children count, split parents and mirror legs do not (CLS-1). The Debt paydown and Savings lines carry their own sentence and no count. Naming a category or group counts as asking for it by name under AI-5.1, for that category or group only. `spending(period)` never does.
- **AI-3.4** **Nothing to report.** A category or group with no rows of any kind answers one line with `0.00` in the currency's places. It reads `Income from <label>` for an Actual income category or group, and `Spending on <label>` for anything else, with the matching second line. This is one of the two places the category's own kind is read (the other is AI-10.2).
- **AI-3.5** `<label>` is the ST-10.3 label, the same function the reports use: `Groceries (hidden)`, `Old Gym (hidden, archived)`, `Old Gym (closed goal)`, `(deleted) Old Gym`. Groups carry the same labels.
- **AI-3.6** **Matching names.** `categorySpending(name, period)` matches a category or a category group by a key. Both the asked name and each candidate name become a key the same way: fold case and accents, read `&` as `and`, treat any run of characters that is not a letter or digit as a word break, drop a leading `the`, `my` or `our`, then make each word singular (`ies` to `y` for words over 4 letters, otherwise drop a trailing `s`, but not `ss`, for words over 3 letters). On the asked name only, a trailing `category`, `categories`, `envelope` or `envelopes` narrows the match to categories (envelopes), `group` narrows it to groups, and `<name> in <group>` narrows it to that group's category.
  - **Exactly one exact key match:** it answers.
  - **More than one exact match, of any mix:** no figure, and `More than one envelope or group is called "Food": the envelope Food in Everyday, the group Food. Ask which one.`
  - **No exact match:** no figure, and the closest names (AI-3.7).
  - **Examples (tests).** "the Groceries envelope" and "food envelope" narrow to the categories Groceries and Food, as "food category" does.
- **AI-3.7** **Closest names.** At most 3, from the candidates ranked in tiers: (1) the candidate key starts with the asked key, (2) it contains it, (3) the asked key contains the candidate key, (4) any other candidate, kept only if its edit distance (Levenshtein, on keys) from the asked key is at most 2. Within a tier, sort by edit distance, then by name ignoring case. A name appears once. The answer reads `No envelope or group is called "groc". The closest name is Groceries.` for one, `The closest names are Groceries, Gifts.` for several, and just `No envelope or group is called "zzz".` for none. The core never guesses which one was meant.

## AI-4 Income (CLS-6)

- **AI-4.1** `income(period)` first line: `Income, <range>: <income_total>`. Second line: `This is the Income line of the Net Profit report.` When there are income categories, the heading `Income by source, <range>:` follows, then one line per income category, `From <source>: <amount>`, for example `From Salary: $5,000.00`. `<source>` is the income category's AI-3.5 label. The heading says `source` and not `envelope`, because an income category is not a budgeted envelope: it receives money and is never assigned any (AI-10.2 item 1). A question that says `income category` is understood (AI-11.8). With no income categories the answer is the two lines alone.
- **AI-4.3** **Routing (Ryan, 2026-12-21).** A question about earnings, in total or by envelope, category or source, or one that asks where income came from, goes to `income`, whose breakdown is the answer. The model's instructions carry this sentence exactly, in place of "For how much was earned, use income.": "For how much was earned, or where it came from, including by envelope, category or source, use income." The sentence after it about `netProfit` is unchanged. A question that names one income source, such as "How much did I earn from Salary?", still goes to `categorySpending`, which handles income (AI-3), because the name rule ("only when the question names an envelope or group") is about a name in the question, and "by category" names none. Without this, `categorySpending(name: "Income")` matches both the Income envelope and the Income group and asks which one. Examples: "How much did I earn last month by category?" and "Where did my income come from?" call `income`, and the answer starts with its first line, `Income, <range>: <amount>` (AI-1.2). The instruction test pins this sentence, and the eval keeps the "by category" case.
- **AI-4.2** "Income" answers questions about earnings only. It is `income_total`, net of reversals (CLS-6). Refunds are never income. Transfers in, loan proceeds and savings withdrawals are never income.

## AI-5 Debt paydown and savings

- **AI-5.1** Debt paydown and savings are never quoted unless the user asks for them by name. Naming a category or group (AI-3.3) or asking for the Net Profit report or net cash flow (AI-9) is asking by name. `spending(period)` and `income(period)` never quote them.
- **AI-5.2** When quoted, the figure carries its own label (`Debt paydown, <range>`, `Savings, <range>`, and for one category or group `Debt paydown for <label>, <range>` or `Savings for <label>, <range>`), never "spending", and the line says `It is not spending.` Interest, fees and escrow are expenses and are not debt paydown (ST-1).
- **AI-5.3** A negative figure adds a sentence. Savings: `Negative means more was withdrawn than saved.` Debt paydown: `Negative means more was borrowed than paid down.`

## AI-6 Periods

- **AI-6.1** The label always states the exact range used. A whole calendar month or year reads `November 2026` or `2026`. A partial range reads `November 1 to 22, 2026` or `January 1 to November 22, 2026`, with the year stated once at the end when both ends share it. A partial range across years reads `December 15, 2025 to January 3, 2026`. A whole-period label is never used for a partial range. An explicit range that equals a whole month or year gets the whole label. A span of whole months reads `<first month name> to <last month name> <year>` when both ends share a year (the year once, at the end), and `<first month name> <year> to <last month name> <year>` when they do not, as AI-10.1 words its window labels. A span of whole years across different years is that same form: 2024-01-01 to 2025-12-31 reads `January 2024 to December 2025`. One whole year reads `2026`.
- **AI-6.2** Resolution, with today = 2026-11-22 unless the row says otherwise:

| User's words | Range | Label |
|---|---|---|
| nothing named, "this month" | 2026-11-01 to 2026-11-30 | November 2026 |
| "so far this month", "this month so far", "month to date" | 2026-11-01 to 2026-11-22 | November 1 to 22, 2026 |
| "last month" | 2026-10-01 to 2026-10-31 | October 2026 |
| "last month", today = 2026-01-15 | 2025-12-01 to 2025-12-31 | December 2025 |
| "this year" | 2026-01-01 to 2026-12-31 | 2026 |
| "so far this year", "year to date" | 2026-01-01 to 2026-11-22 | January 1 to November 22, 2026 |
| "last year" | 2025-01-01 to 2025-12-31 | 2025 |
| "this month last year", "same month last year" | 2025-11-01 to 2025-11-30 | November 2025 |
| "October" alone | the latest October not after today's month: 2026-10 | October 2026 |
| "October 2026", "2026-10" | as written, whole month | October 2026 |
| "February 2024" | 2024-02-01 to 2024-02-29 | February 2024 |
| "2026" | as written, whole year | 2026 |
| `2026-10-01 to 2026-10-31` | as written, equals a whole month | October 2026 |
| `2025-12-15 to 2026-01-03` | as written | December 15, 2025 to January 3, 2026 |
| `2026-11-10 to 2026-11-05` | start after end | refused with the period hint, no figure |

- **AI-6.3** "This month" and "this year" are the whole calendar period, matching the Net Profit screen, including days after today. "So far" and "to date" end today. Example: on 2026-11-22, "October" alone is October 2026. On 2026-09-05 it is October 2025. On 2026-10-05 it is October 2026, whole month.
- **AI-6.4** A row belongs to the period containing its own date (conventions, top of classification.md). A refund dated in a later period than its purchase reduces the later period only, as in CLS-8 C-1.
- **AI-6.5** **Words are read by the core.** The core's `resolvePeriod(text, today)` resolves the user's words against today and returns the range and its AI-6.1 label, or a refusal. The app and the model do no date arithmetic. The words are folded for case and accents, curly apostrophes are made straight, and runs of whitespace count as one space. **English month names only**: the full names and their 3-letter abbreviations, and `sept`. The Mac's own language does not add month names. **Decision (Architect):** month names are English only, because the app has no localizations. If the app is localized later, month names are added by a new spec section and not by reading the system's language. A month name in another language is an unread word and the whole question is refused (AI-6.11).
- **AI-6.6** **Ranges written in words.** A range names two months. The year of each end is the year written beside it, and a year written before the first month name belongs to the first month name, as in "2025 November". Written years always win. A year beside a month name that already has one is a refusal (AI-6.8).
  - **Both ends have a year:** as written. "November 2025 to January 2026" is 2025-11-01 to 2026-01-31, and "November 2024 to January 2026" is the 15 months between.
  - **Only the end has a year:** the start is the latest month of its name that is not after the end. "November to January 2026" is 2025-11-01 to 2026-01-31, and "January to January 2026" is January 2026.
  - **Only the start has a year:** the end is the first month of its name on or after the start. "November 2025 to January" is 2025-11-01 to 2026-01-31, and "October 2025 to October" is October 2025 alone, because the start already matches. A range may run into the future: "November 2026 to January", on 2026-11-22, is 2026-11-01 to 2027-01-31, whole months, and is neither refused nor clamped to today. Clamping would change the range the label states, and a whole current month already includes days after today (AI-6.3). "So far" or "to date" does cut a range that holds today at today (AI-6.3). A period wholly after today is read the same way, and the tools report the rows dated in it, which is usually none, as the Net Profit screen does for the same range.
  - **No year at all:** the end is the latest month of its name that is not after today's month, and the start is the latest month of its name that is not after that end. The current month counts whole. "December to February" on 2026-11-22 is 2025-12-01 to 2026-02-28, on 2026-02-10 it is the same range with February still counting whole, and on 2026-01-10 it is 2024-12-01 to 2025-02-28, because this February has not come yet. "this year" or "last year" beside month names gives the end its year: "March to May this year" is 2026-03-01 to 2026-05-31.
  - **One month name** follows the same rules as a range of one month (AI-6.2, "October" alone).
  - **A connector is required.** Two months, two years, two dates or two `YYYY-MM` are a range only with a connector between them: `to`, `through`, `thru`, `until`, `till`, or a hyphen or en dash between the two. "from X to Y" is X to Y. Without one, "October and November", "October versus November", "October November" and "2024 2025" are refused. `2025-11 to 2026-01` is a range of whole months, November 2025 to January 2026, and each end may be a `YYYY-MM` or a month name with the year rules above.
  - **"Beside" means adjacent.** A year or a day number is beside a month name only when it comes directly before or after it, with no word or connector between. A year that is not beside a month name has none to belong to, so it is refused when month names are present: "November to 2026" and "2025 to November" are refused, while "2025 November to January" and "November 2025 to January" are read.
  - **Phrases are not combined unless listed.** These pairs are read: a month name, a quarter or a half with `this year` or `last year`, and `this month` or `same month` with `this year` or `last year`. Any other pair of period phrases is refused: "October this month", "last month in October", "this month last month", "this year last year", "Q4 last month", or a year written beside `this year` or `last year`.
- **AI-6.7** **Years written alone.** Two years, "2024 to 2025", mean whole years, 2024-01-01 to 2025-12-31, in order, and the label is the whole-month form `January 2024 to December 2025`. Years in the wrong order are a refusal. A single year is the whole year (AI-6.2). "So far" or "to date" stops a span that holds today at today. A year is in 1900 to 2200, and so is a year reached by "last year", "last month" or any phrase: a period outside it is refused.
- **AI-6.8** **Refusals.** The core refuses, with the hint and no figure, when:
  - a month has two years ("November 2025 2026"), or a year has no month name to belong to while month names are present;
  - a year is outside 1900 to 2200, or the range's start is after its end;
  - more than two dates are written, or a date is written beside any month name, year or `YYYY-MM`. Dates stand alone: one date, or two in order (`2026-10-01 to 2026-10-15`);
  - more than two month names are written ("January, March and June"), because that is a list of months and not a range, and reading its first and last as a range would answer a different question;
  - two items have no connector between them, or a year is not beside a month name (AI-6.6), or two period phrases are combined that AI-6.6 does not list;
  - "so far" or "to date" is written on a period that lies wholly after today ("March 2027 so far"), because nothing has happened in it yet;
  - a day number is written beside a month name ("October 15", "October 1 to 15"). A period inside a month is written as dates, `2026-10-01 to 2026-10-15`, and the hint says so. The core never widens a day to its month;
  - a word is not understood (AI-6.11);
  - the words name no period it reads.

  The hint is exactly: `Ask again with a period such as this month, so far this month, last month, this year, October 2026, 2026, or 2026-10-01 to 2026-10-15.`
- **AI-6.9** **An invalid today is an error, not a refusal.** A `today` that is not a real date, or is outside 1900 to 2200, is the app's bug, not the user's wording, so `resolvePeriod` returns an error and no hint.
- **AI-6.10** **Examples (tests).** Today is 2026-11-22 unless a row says otherwise.

| User's words | Range | Label |
|---|---|---|
| "November 2025 to January 2026" | 2025-11-01 to 2026-01-31 | November 2025 to January 2026 |
| "November 2025 to January", "November to January 2026", "November to January" | 2025-11-01 to 2026-01-31 | November 2025 to January 2026 |
| "November 2024 to January 2026" | 2024-11-01 to 2026-01-31 | November 2024 to January 2026 |
| "November 2026 to January" | 2026-11-01 to 2027-01-31 | November 2026 to January 2027 |
| "November 2026 to January so far" | 2026-11-01 to 2026-11-22 | November 1 to 22, 2026 |
| "October 2025 to October" | 2025-10-01 to 2025-10-31 | October 2025 |
| "September to November" | 2026-09-01 to 2026-11-30 | September to November 2026 |
| "December to February" | 2025-12-01 to 2026-02-28 | December 2025 to February 2026 |
| "December to February", today 2026-01-10 | 2024-12-01 to 2025-02-28 | December 2024 to February 2025 |
| "March to May this year" | 2026-03-01 to 2026-05-31 | March to May 2026 |
| "2024 to 2025" | 2024-01-01 to 2025-12-31 | January 2024 to December 2025 |
| "2025 November" | 2025-11-01 to 2025-11-30 | November 2025 |
| "2025 November to January" | 2025-11-01 to 2026-01-31 | November 2025 to January 2026 |
| "2025 to 2024", "November 2025 2026" | refused | the hint |
| "October 1899", "2201-01" | refused | the hint |
| "2026-10-01 to 2026-10-15 to 2026-10-20" | refused (three dates) | the hint |
| "2026-10 to 2026-10-15", "October 2026-10-15" | refused (a date beside a month) | the hint |
| "January, March and June" | refused (three month names) | the hint |
| "October 15", "October 1 to 15" | refused (a day beside a month name) | the hint |
| "mars" (French), "Mai" (German) alone | refused (English names only) | the hint |
| today "2026-02-30" | an error, no hint | |


- **AI-6.11** **Every word must be understood.** The core reads only these words, each with the meaning given. A word outside this list refuses the whole question with the hint, and nothing is guessed from the words that were understood. So "Novembre 2025" is refused, not read as 2025, "may I see this year" is refused, not read as May, and "January and March" is refused. A lone "may" is the month May, because it is on its own. This stops the period words from being a place the model's other words can hide a different question.
  - **Names and numbers:** month names and abbreviations (AI-6.5), numbers, years and dates, `q1` to `q4` and `h1`, `h2` (AI-6.13).
  - **Period phrases:** `this`, `last`, `month`, `year`, `same`, `today`, `so`, `far`, `date`, `ytd`, `mtd`, as in AI-6.2. `previous` means `last` in "previous month" and "previous year". `past` is not read: "the past year" usually means the trailing 12 months and not the last calendar year, so "past month", "past year" and "past 12 months" are refused with the hint and not guessed. `current` means `this` in "current month" and "current year". A hyphen inside a known phrase reads as a space: "year-to-date", "month-to-date" and "so-far" are `year to date`, `month to date` and `so far`, and the hyphen is a range connector only between two periods (AI-6.6).
  - **Connectors:** `to`, `through`, `thru`, `until`, `till`, and `up to` (which is `to`, so "up to now" is the open end of AI-6.12). `from` is part of "from X to Y" and means nothing alone, so "from October" is refused. `since` (AI-6.12). `now` and `present` are the open end of AI-6.12, and `the` may precede `present`.
  - **Introducers:** `in`, `for` and `during` may precede a period and add nothing ("in October" is October, "for 2025" is 2025, "during Q4 2025" is Q4 2025). `of` may stand only between a month name, a quarter or a half and a year or a year phrase ("October of last year", "first half of 2026"). `the` may stand only before `present` or before a quarter or half ("the first half of 2026").
  - **Quarter words:** `quarter`, `half`, `first`, `second`, `third` and `fourth` only as a quarter or half (AI-6.13).
- **AI-6.12** **Open ends: "since" and "to now".** `since <start>` and `<start> to now` (also `until now`, `through today`, `to the present`, with `now`, `today` or `present` after the connecting word) read from the start to today. The start is a month (the latest such month not after today's month if no year is written), a year, a quarter or a half (the first day of the latest such quarter or half that has started, if no year is written), or a date: its first day. "since Q3" and "since 2025 November" are read. The label is the partial form, `October 1 to November 22, 2026`. A start after today is refused. These words do not stop at the named period: "October to now" on 2026-11-22 is 2026-10-01 to 2026-11-22, whereas "October so far" and "October to date" only cut a period that holds today at today (AI-6.3), so on 2026-11-22 they are all of October. "since November" on 2026-11-22 is 2026-11-01 to 2026-11-22. With no start, `until now` is "so far this month" (AI-6.2).
- **AI-6.13** **Quarters and halves.** `Q1` to `Q4`, "first" to "fourth quarter", `H1` and `H2`, "first half" and "second half", each with an optional year and the words `of` and `the`. A quarter is three whole calendar months (Q1 January to March, Q4 October to December), a half is six (the first half January to June). With a year it is that year's. Without one it is the latest such quarter or half that has started, so the current one counts whole, including days after today: on 2026-11-22 "Q4" is 2026-10-01 to 2026-12-31 and "second half" is 2026-07-01 to 2026-12-31, and on 2026-03-10 "Q4" is Q4 2025. "this year" and "last year" give the year. The label is the whole-month form (`October to December 2025`, `January to June 2026`). One quarter or half only: two, or one beside a month name, is refused. "So far" cuts it at today (AI-6.3).
- **AI-6.14** **A single date and the balance sheet.** One written date, or "today", is a one-day period: `first == last`, and the label is `November 22, 2026`. The balance sheet tool (ST-2, as of a date) reads its words through the core and takes the period's last day as its date:
  - a single date or "today" is that date. A date after today is **refused**, with the hint `Ask again with today or an earlier date, such as today or 2026-10-31.`, because a balance on a day that has not come is not a recorded fact, and answering for another date would change the question. The old clamp of a later date to today is withdrawn;
  - a period (a month, a year, "this month", "last month") that has started (`first <= today`) is the balance at its last day, and a started period whose last day is after today is the balance as of today. "this month" on 2026-11-22 is as of 2026-11-22, and "last month" is as of 2026-10-31;
  - a period that has not started (`first > today`: "December 2026", "2027") is **refused** with the same hint, for the same reason as a later date: answering as of today would be the balance on a day other than the one asked about, and it would read as a finding about the future. The answer is the hint alone, with no first line and no figure;
  - the first line states the date used: `Balance sheet as of November 22, 2026`.
- **AI-6.15** **The tax year.** The tax summary tool (TAX-5) reads one whole calendar year through the core: the words must resolve to one whole year, 1 January to 31 December of the same year ("2025", "last year", "this year"). Anything else is refused with the existing hint `Ask again with a calendar year such as 2026.`: two years ("2024 to 2025"), a month or quarter, a partial year ("so far this year", "year to date"), or a single date, and a year that has not started ("2027" on 2026-11-22), for which no tagged rows exist yet. A summary has no partial form, and reading "year to date" as the whole year would change what was asked.

Added examples, today 2026-11-22 unless a row says otherwise:

| User's words | Range | Label |
|---|---|---|
| "since October" | 2026-10-01 to 2026-11-22 | October 1 to November 22, 2026 |
| "October to now", "October through today" | 2026-10-01 to 2026-11-22 | October 1 to November 22, 2026 |
| "since October 2025" | 2025-10-01 to 2026-11-22 | October 1, 2025 to November 22, 2026 |
| "since 2026-10-15" | 2026-10-15 to 2026-11-22 | October 15 to November 22, 2026 |
| "since December" | 2025-12-01 to 2026-11-22 (the latest December not after today's month, then to today) | December 1, 2025 to November 22, 2026 |
| "since 2027" | refused (a start after today) | the hint |
| "October so far", "October to date" | 2026-10-01 to 2026-10-31 | October 2026 |
| "Q4 2025" | 2025-10-01 to 2025-12-31 | October to December 2025 |
| "Q4" | 2026-10-01 to 2026-12-31 | October to December 2026 |
| "Q4", today 2026-03-10 | 2025-10-01 to 2025-12-31 | October to December 2025 |
| "first half of 2026" | 2026-01-01 to 2026-06-30 | January to June 2026 |
| "second half" | 2026-07-01 to 2026-12-31 | July to December 2026 |
| "Q1 to Q3 2026", "Q4 and March" | refused (more than one quarter, or a quarter beside a month) | the hint |
| "Novembre 2025", "may I see this year", "January and March" | refused (an unread word) | the hint |
| "may" | 2026-05-01 to 2026-05-31 | May 2026 |
| "2026-10-01 to October 15" | refused (a date beside a month name) | the hint |
| balance sheet, "today" | as of 2026-11-22 | Balance sheet as of November 22, 2026 |
| balance sheet, "2026-12-31" | refused (a later date) | the balance-sheet hint |
| balance sheet, "this month" | as of 2026-11-22 | Balance sheet as of November 22, 2026 |
| balance sheet, "last month" | as of 2026-10-31 | Balance sheet as of October 31, 2026 |
| balance sheet, "December 2026" | refused (a period that has not started) | the balance-sheet hint |
| balance sheet, "2027" | refused (a period that has not started) | the balance-sheet hint |
| tax summary, "last year" | 2025 | the tax year 2025 |
| tax summary, "2024 to 2025", "so far this year", "October 2026", "2027" | refused | `Ask again with a calendar year such as 2026.` |
| the question "How much did I spend over the holidays last year?", whatever period the model passed | the tool does not run (AI-6.17) | the hint |
| "October and November", "October versus November", "October November", "2024 2025" | refused (no connector) | the hint |
| "October - December", "October through December" | 2025-10-01 to 2025-12-31 (the end is the latest December not after today's month, AI-6.6) | October to December 2025 |
| "October to December this year", "Q4" | 2026-10-01 to 2026-12-31 (this year, or the current quarter, is asked for in words) | October to December 2026 |
| "year-to-date", "month-to-date" | as "year to date" and "month to date" (AI-6.2) | January 1 to November 22, 2026, and November 1 to 22, 2026 |
| "since Q3" | 2026-07-01 to 2026-11-22 (a quarter is a start, AI-6.12) | July 1 to November 22, 2026 |
| "since 2025 November" | 2025-11-01 to 2026-11-22 | November 1, 2025 to November 22, 2026 |
| "in October", "during October" | 2026-10-01 to 2026-10-31 | October 2026 |
| "for 2025" | 2025-01-01 to 2025-12-31 | 2025 |
| "previous month" | as "last month" | October 2026 |
| "past month", "past year", "the past year" | refused (`past` is not read) | the hint |
| "current year", "current month" | as "this year", "this month" | 2026 and November 2026 |
| "October of last year", "the first half of 2026" | as AI-6.2 and AI-6.13 | October 2025 and January to June 2026 |
| "from October" | refused (`from` with no `to`) | the hint |
| "up to now" with no start | as "so far this month" | November 1 to 22, 2026 |
| "2025-11 to 2026-01" | 2025-11-01 to 2026-01-31 | November 2025 to January 2026 |
| "November to 2026", "2025 to November", "November 2025 to 2026" | refused (a year not beside a month name) | the hint |
| "March 2027 so far", "Q1 2027 so far" | refused (a period that has not started, so far) | the hint |
| "October this month", "last month in October", "this month last month", "this year last year" | refused (phrases not combined) | the hint |
| "March 2027" | 2027-03-01 to 2027-03-31 | March 2027, and the tools add `This period has not started.` after their first line |
| "this month", "this year" | as AI-6.2 | no `This period has not started.` line |

- **AI-6.16** **A period that has not started.** When a resolved period starts after today (`first > today`), a tool that reads recorded rows (`spending`, `spendingByCategory`, `categorySpending`, `income`, `netProfit` and `cashFlow`) adds the fixed line `This period has not started.` directly after its first line, so that a `$0.00` is not read as a finding. It does not change the first line. The line is not added to a period that has started and runs past today ("this month", "this year"), nor to the Budget screen's `budget` and `budgetMonth` tools, whose figures for a later month are plans and not rows, nor to the balance sheet, which refuses a later date and a period that has not started (AI-6.14). Every pinned line after the first (AI-2.2, AI-3.3, AI-4.1, AI-9 for `netProfit`, AI-12.6 for `spendingByCategory`, and the cash flow statement's lines) moves down one line, and only when this line is present.
- **AI-6.17** **Time words the model dropped.** AI-6.11 refuses unread words in the period the tool receives, but the model chooses what to pass: "over the holidays last year" can arrive as "last year", and the answer would then be a different period than the one asked. The app therefore checks the user's own question before a tool with a `period` argument runs.
  - **Where it lives (PLAN section 6.1).** The list, the scan and the name spans are in the core, behind an FFI read such as `periodGuard(question:)`, which returns either "clear" or the AI-6.8 hint. The shell only passes the question and shows the hint. Nothing in Swift reads the list.
  - **The rule.** When the question holds a word from the **unread time words** below, outside every name span, the tool does not run and the answer is the period hint of AI-6.8, with no figure. This holds whatever period the model passed, including an empty one.
  - **Tokenization.** The question is folded for case and accents, and curly apostrophes are made straight, as AI-6.5 does. A word that is followed directly by an apostrophe, with or without a following `s` (`day's`, `weeks'`), is marked as a possessive before the apostrophe is split away. The mark exempts only a **bare possessive of a context-only word** (`day`, `days`, `week`, `weeks`, `past`), meaning one that has none of the counting contexts below: "the day's spending", "the week's spending" and "weeks' worth" pass. A possessive of an always-count word counts like the word ("yesterday's spending", "summer's spending"), and a context-only possessive that already has a counting context counts ("last week's spending", "every day's spending"). The question is then split on every character that is neither a letter nor a digit, and a run of digits is a token, so `past-due` gives `past` and `due`, `3 days` gives `3` and `days` (the number the context rules look for), and `day's` gives the possessive word `day` and `s`. Words are compared whole.
  - **Name spans.** Before the scan, each span of words that equals a whole name by its AI-3.6 key, with the key's own rules (`&` is read as `and`, a plural is made singular, a leading `the`, `my` or `our` is dropped), is removed: a category or group name, and a payee, account, goal or bill name. "on Holiday Gifts last year" has the span "Holiday Gifts" removed, leaves "on last year", and passes. "on Holiday Gifts over the holidays last year" leaves "holidays" after the span is removed, so it is refused. "Spring Street Cafe" and "Easter Seals", as payees, are spans and do not refuse. A name that is only part of a span, such as "Holiday" when the category is "Holiday Gifts", does not remove the word, because the span rule needs the whole name. So the category "Food & Drink" is a span for "food and drink" and for "Food & Drink", and "on food and drink last year" passes.
  - **The unread time words** are two closed lists, and a word is added only by adding it here with a test row.
    - **Single words that always count:** `holiday`, `holidays`, `christmas`, `thanksgiving`, `easter`, `summer`, `winter`, `spring`, `autumn`, `season`, `seasons`, `weekend`, `weekends`, `weekly`, `daily`, `yesterday`, `tomorrow`, `tonight`, `lately`, `recently`, `recent`, `ago`, `trailing`, `rolling`, `quarterly`, `fiscal`. Greetings are not on it: "morning", "afternoon" and "evening" are left off, because "Good morning, what did I spend last month?" is an ordinary question.
    - **Words that count only in a period use.** `past` counts only when the next word is a number, `few`, `couple`, `several` or a period noun (`day`, `days`, `week`, `weeks`, `month`, `months`, `quarter`, `quarters`, `year`, `years`), so "the past 3 months", "the past few weeks" and "the past year" count, "past due" does not, and "in the past" alone passes. `day`, `days`, `week` and `weeks` count only when the word before is a number, `this`, `last`, `next`, `past`, `each`, `every` or `per`, or the word after is `ago`, `before` or `after`, so "last week", "every day", "3 days" and "the day before" count, and "a good day", "the week's spending" and "day-to-day" do not.
  - **Which tools are guarded.** The guard runs before every tool with a `period` argument: `spending`, `spendingByCategory`, `categorySpending`, `income`, `budget`, `budgetMonth`, `netProfit` and `cashFlow`. It also runs before `balanceSheet` (its date argument) and `taxSummary` (its year argument), because "the balance over the holidays" and "taxes for last summer" lose the same words. The other tools take no period.
  - **Limits that stay.** The guarantee of AI-6.11 is for the words the tools receive, and AI-6.17 closes it only for the listed words in the uses above. A time word on neither list, a listed word in a use the rules above do not count (a lone `day` or `week`), and any other language can still be dropped by the model, because the app cannot tell a time word from any other without a list. The real safeguard is the answer's first line, which states the exact range used (AI-6.1), so a wrong period is visible to the user. The list grows from the evaluation's failures.
  - **Tests.** Each always-counting word refuses a period question ("How much did I spend over the holidays last year?", "What did I spend this summer?", "Spending yesterday"). Context rows: refused are "the past 3 months", "the past few weeks", "the past year", "last week", "every day", "3 days ago" and "the day before". Also refused are "yesterday's spending", "summer's spending" and "last week's spending". Passing are "my past-due bills last month", "in the past I spent a lot, what did I spend last month?", "the day's spending last month", "the week's spending last month" and "a good day, what did I spend last month?". "Good morning, what did I spend last month?" is not refused. The name spans: "on Holiday Gifts last year" passes, "on Holiday Gifts over the holidays last year" is refused, and "at Spring Street Cafe last month" passes when that payee exists. A question with none of the words is unchanged. The evaluation's "over the holidays last year" case expects the hint, and its test row is in AI-6.10.
## AI-7 Budget figures

- **AI-7.1** `budget(name, month)` first line: `Budgeted for <name>, <month>: <amount>`. Second line: `Budget screen figures for <month>: activity <a>, available <v>.`
- **AI-7.2** Activity is the Spent figure of Veritas's own Budget screen, as printed there. That screen prints money out as positive (`-spent`), unlike Actual's budget cell, which binds the raw `catSumAmount` and prints spending as negative (`reference/actual/packages/desktop-client/src/components/budget/envelope/EnvelopeBudgetComponents.tsx:473-477`). The core keeps Actual's sign. Only the Mac display flips it (D78, Gate 1 mockup D43). Sources: `apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Budget/EnvelopeRowView.swift:47` (`screen.format.amount(-envelope.spent, on: .budget)`), `apps/macos/Packages/VeritasMacUI/Sources/VeritasMacUI/Budget/EnvelopeGroupView.swift:23` (`figure(-group.spent)`), `design/mockups/budget.html` (Dining out shows spent 214.75) and `design/interaction.md:93` (VoiceOver reads "spent 214 dollars 75"). The assistant prints exactly what the Veritas screen prints and flips nothing itself. An envelope where refunds exceed purchases prints a negative activity, as the screen does. Available is the screen's own figure, not derived by the assistant or the model. These are budget figures, not Net Profit figures, and may differ from AI-2 (CLS-9). The word stays "activity" (see AI-7.3).
- **AI-7.3** The words "spent" and "spending" are never used for budget figures. Reassigning budgeted money is a budget change, not a transaction.
- **AI-7.4** **Retired (D83, 2026-12-01).** The CLS-12.10 fixed line ("Spending is recorded at 2 places and budgets at {places}...") no longer exists, because budgeted and activity are on one scale in every currency. A yen budget's answer is the two lines of AI-7.1 and nothing else. The word "over" still never appears.
- **AI-7.5** **Routing.** A question about how much was budgeted goes to `budget`, even when it names a category. The model's instructions carry this sentence exactly: "For how much was budgeted, use budget, even when the question names an envelope." `categorySpending` is for what was spent, never for what was budgeted.

## AI-8 Worked examples (tests)

Today is 2026-11-22. Scenario A (examples 1, 5, 8, 10, 12): one on-budget account. November rows: category Groceries -20000 and -21200, category Gas -10000 (both in group Everyday), category Dining out -8000 and a refund +3000 (group Fun), Car Loan Principal -30000 (a debt principal transfer, row 6), a savings transfer -20000 (row 7), Salary +500000, a card payment -50000 between own accounts. Other examples state their own rows.

1. **Spending, November so far.** Expenses = 41200 + (8000 - 3000) + 10000 = 56200. Debt paydown 30000, savings 20000 and the card payment contribute nothing. Answer:
   - `Spending, November 1 to 22, 2026: $562.00`
   - `This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`
   - `Spending by group, November 1 to 22, 2026:`
   - `Everyday: $512.00` and `Fun: $50.00`

   Net Profit for the same range: 500000 - 56200 = 443800.
2. **Refund crosses the boundary.** A -8000 Dining out purchase on October 30 and its +8000 refund on November 2. October Dining out $80.00, November `Spending on Dining out, November 2026: -$80.00`. Never shown as income.
3. **Category with no rows.** `Spending on Gifts, November 2026: $0.00`, then `From 0 transactions, on the Expenses line of the Net Profit report.` An income category with no rows: `Income from Side work, November 2026: $0.00`, then `From 0 transactions, on the Income line of the Net Profit report.`
4. **Labels.** Groceries hidden: `Spending on Groceries (hidden), November 2026: $412.00`. A hidden, archived category Old Gym with one -1200 row: `Spending on Old Gym (hidden, archived), November 2026: $12.00`, then `From 1 transaction, on the Expenses line of the Net Profit report.`
5. **Group.** Everyday = Groceries 41200 + Gas 10000 = 51200: `Spending on Everyday, November 2026: $512.00`.
6. **Income.** Salary +500000 and a -5000 reversal in Salary: income_total = 495000. A user who said "so far this year" gets `Income, January 1 to November 22, 2026: $4,950.00`, never the whole-year label.
7. **No match.** "groc" has no exact key. Keys: `groc` against `grocery` (starts with it, tier 1), `gas` (edit distance 3) and `gift` (edit distance 3). Answer: `No envelope or group is called "groc". The closest name is Groceries.` and no figure.
8. **Budget.** Budgeted 45000, Actual's `spent` -41200: `Budgeted for Groceries, November 2026: $450.00` then `Budget screen figures for November 2026: activity $412.00, available $38.00.` (no carryover). The word "spent" does not appear. Refunds win: budgeted 10000, `spent` +3000: activity `-$30.00`, available `$130.00`.
9. **Ambiguous name.** A group Food and a category Food in group Everyday: "food" answers `More than one envelope or group is called "Food": the envelope Food in Everyday, the group Food. Ask which one.` and no figure. "food group" narrows to the group and answers. "Gift" and "Gifts" both exist as categories: the key is `gift` for both, so asking for either is ambiguous.
10. **Card payment.** "How much did I spend on my card bill?" No tool knows a card bill. The model calls `spending` for the range and answers with its first line, `Spending, November 1 to 22, 2026: $562.00`, the AI-2.2 second line, and the sentence "Transfers, card payments, net cash flow, debt paydown and savings are never spending." The -50000 payment is not in any figure (CLS-2).
11. **Group with mixed kinds.** Separate scenario: group Savings and Debt holds a -30000 principal transfer (row 6) in Car Loan Principal and a -1000 bank fee (row 13) in Fees. Answer:
    - `Spending on Savings and Debt, November 2026: $10.00`
    - `From 1 transaction, on the Expenses line of the Net Profit report.`
    - `Debt paydown for Savings and Debt, November 2026: $300.00. It is not spending.`

    Never $310.00 as spending. A -2000 purchase booked to the debt-kind category Car Loan Principal with no transfer is an `expense` row (CLS-4 row 14): `Spending on Car Loan Principal, November 2026: $20.00` and no Debt paydown line.
12. **Reconciliation.** Scenario A plus an uncategorized +4000 deposit (CLS-4 row 15, contributes -4000) and a -1200 row in a deleted category Old Gym whose group is gone. Expenses = 56200 - 4000 + 1200 = 53400. Lines: `Everyday: $512.00`, `Fun: $50.00`, `Uncategorized: -$40.00`, `(deleted) Old Gym: $12.00`. 51200 + 5000 - 4000 + 1200 = 53400.
13. **Debt paydown, asked by name.** `Debt paydown, November 1 to 22, 2026: $300.00. It is not spending.` A withdrawal-driven negative Savings line of -$50.00 adds `Negative means more was withdrawn than saved.`
14. **0-place currency (D83).** Yen, made-up. A 500 yen purchase is stored -50000, `expense_total` 50000: `Spending, November 2026: ¥500`. An envelope budgeted 60000 (¥600): `Budgeted for Rice cooker, November 2026: ¥600`, then `Budget screen figures for November 2026: activity ¥500, available ¥100.` Available is 60000 + (-50000) = 10000, which is ¥100, a true figure. Activity is printed as the Budget screen prints it (AI-7.2, money out positive). There is no fixed line. The tests assert both lines and that "over" is absent.
15. **Periods.** The AI-6.2 table and the AI-6.10 table are the test tables, one row per case. Expected labels are as written there.

## AI-9 Net Profit summary

`netProfit(period)` answers when the user asks for Net Profit, net cash flow, or the whole report. Asking for it is asking for debt paydown and savings by name (AI-5.1). Each line carries the range, in this order:

- `Net Profit, <range>: <amount>`
- `Income, <range>: <amount>`
- `Expenses, <range>: <amount>`
- `Debt paydown, <range>: <amount>. It is not spending.`
- `Savings, <range>: <amount>. It is not spending.`
- `Net cash flow, <range>: <amount>`
- `Unreviewed transfers, <range>: <amount>. Not in Net cash flow.` Shown only when not zero (CLS-6 `unreviewed_total`).

The negative sentences of AI-5.3 follow a negative Debt paydown or Savings line. The figures are the ST-1 lines for the range. Example, Scenario A: Net Profit `$4,438.00`, Income `$5,000.00`, Expenses `$562.00`, Debt paydown `$300.00`, Savings `$200.00`, Net cash flow `$3,938.00` (443800 - 30000 - 20000 = 393800). No Unreviewed transfers line.

## AI-10 Budget habits (`budgetHabits`)

`budgetHabits()` answers "where am I overspending", "which envelopes ran over budget lately", "am I overspending" and questions like them: lookups about the over-budget side. Questions that ask how to save, cut back or improve are advice questions and are answered by AI-14 from the same core read, not by copying this tool's lines. It looks at the user's own Budget screen figures, names the envelopes that ran over their monthly budget in most recent months, and gives one concrete figure for the largest. It takes no argument, because the window is fixed by AI-10.1. It writes nothing (AI-1.4). Every figure is an integer in minor units, computed by the core read `budgetHabits`: the month figures, the averages, the overage, the listing and the ranking (AI-10.3 to AI-10.6). The tool only formats them. The model never averages, subtracts, ranks or rounds (AI-1.1).

Questions about envelopes that are overspent now are not habits questions: AI-15.4 answers them from one month's sheet, and this tool never looks at today's month.

- **AI-10.1** **Window.** The window is the last 3 complete calendar months before today's month, never today's month and never part of one. With today = 2026-11-22 the window is August, September and October 2026, and its label is `August to October 2026`. Today = 2026-11-01 gives the same window. Today = 2026-01-15 gives October, November and December 2025, labelled `October to December 2025`. A window month counts only if it is not before the budget's first month: `BudgetMonth.firstMonth`, the first month Actual created, as returned by `budgetMonth(month:today:)` (contracts/ffi.md). That read is clamped to the months Actual has created, so asking it for an earlier month returns the first month's sheet. The tool compares each window month with `firstMonth` itself and never uses a clamped sheet for an earlier month. Let N be the number of window months that count, 0 to 3.
  - **Label.** The label is written directly: when the window's months share a year, `<first month name> to <last month name> <year>`, for example `August to October 2026` or `September to October 2026`. When they do not, `<first month name> <first year> to <last month name> <last year>`, for example `November 2025 to January 2026` (N = 3, today in February 2026) or `December 2025 to January 2026` (N = 2, today in February 2026). One month reads `<month name> <year>`.
  - **N = 0:** the answer is the one line `Budget habits: no complete month of history yet.` and nothing else.
  - **N = 1:** the one line `Budget habits: only 1 complete month of history (October 2026), so there is no pattern to report yet.`
  - **N = 2:** the window is those 2 months, labelled for example `September to October 2026`, and the rules below run with B at most 2.
  - **N = 3:** the full window.
- **AI-10.2** **Which categories.** A category is considered when all of these hold:
  1. It is an expense envelope on the Budget screen: not in an income group (CLS-3.1).
  2. It is not hidden, and neither is its group, as of today. Hiding keeps a category's history in every report and in `categorySpending` (CLS-3.2). It only takes the category out of this list, because a hidden category is one the user has put away. A hidden category is never counted or named here. Habits is a forward-looking list of the envelopes the user still manages, and its disclosure line (AI-10.9, shown on request and with an absence claim, AI-11.7) says hidden categories are left out. AI-12 includes hidden categories because spending is history and must tie to the total.
  3. Its effective kind (CLS-3) is `expense`. A category of kind `debt_principal` or `savings` is never listed, because paying down debt and saving are not spending (AI-5). This is the second and last place a category's own kind is read (AI-3.4). The tool takes the kind from the core and never guesses it from a name or a group.
  4. It has no goal, open or closed (CLS-3.3, DEBT-8). A goal's budgeted amount is saved up for a later purchase, so a month with a purchase would look like a month over budget when it is the goal doing its job. Goal categories keep their lines in every other tool.
  5. **Retired (D83).** Budgeted and activity share one scale in every currency, so a budget whose currency does not have 2 places is compared like any other. There is no refusal and no note.
  - If the existing core reads do not expose a category's effective kind or goal link, that is a contract addition for the implementer to raise. The rule above does not change.
- **AI-10.3** **The two figures per month.** For each considered category and each window month that counts:
  - `budgeted` is the Budget screen's `budgeted` for that month: the amount assigned in that month alone. Carryover, rollover and the envelope's `available` are never added to it. A category with savings carried in from earlier months is still measured against the month's own assignment (open question 1 in AI-10.9).
  - `activity` is the Budget screen's Spent figure as it prints (D78, AI-7.2): `-spent`, money out positive, a month where refunds win negative. The core keeps Actual's sign, and the tool flips it once, the same way the Mac screen does. Activity is a Budget screen figure, not a Net Profit figure, and may differ from `categorySpending` (CLS-9).
  - A month is a budgeted month for the category when `budgeted > 0`. A category with `budgeted = 0` that month has activity the user never budgeted for. That month is not counted for the category, and its activity is ignored by this tool. A category created partway through the window is counted only from the month it was first budgeted. Let B be the category's number of budgeted months.
- **AI-10.4** **Over budget most months.** A budgeted month is over when `activity > budgeted` (equal is not over). A category is listed when all of these hold:
  - B is at least 2.
  - The over months, O, satisfy `2 * O > B` (strictly more than half: 2 of 3, 3 of 3, 2 of 2).
  - Its `overage` on the rounded averages (AI-10.5) is greater than 0. A category that was over in 2 months by a little and far under in the third, or whose rounded averages are equal, is never called over budget, and a `$0.00` overage never prints.
- **AI-10.5** **Averages and rounding.** For a listed category:
  - `averageActivity = sum of activity over its B budgeted months / B`, and `averageBudgeted = sum of budgeted over the same B months / B`.
  - Each average is rounded once, to the currency's minor unit, half away from zero, in integers: `(2 * |sum| + B) / (2 * B)` with integer division, then the sign of the sum is put back.
  - `overage = averageActivity - averageBudgeted`, using the two rounded averages, so the three printed figures always agree to the cent. No total of categories is ever printed, so no rounding remainder has to be placed anywhere.
- **AI-10.6** **Ranking and limits.** Listed categories are ordered by `overage`, largest first. Ties go to the larger `averageActivity`, then to the name with case and accents folded (AI-3.6 key), then by category id. At most 3 are shown. When more than 3 qualify, the line `Showing the 3 largest of <k>.` follows the list, and the first line's count is `<k>`. Two shown categories with the same name in different groups read `<name> in <group>` (AI-3.6).
- **AI-10.7** **The suggestion.** The one computed suggestion is for the first (largest) listed category: `Bringing <name> back to its monthly budget would free about <overage> a month (average of <B> budgeted months in <range>).` `<B>` is that category's own count of budgeted months (AI-10.3) and `<range>` is the AI-10.1 label, so the basis is always stated. `<overage>` is the AI-10.5 figure, printed to the minor unit with no further rounding, never a whole-dollar figure. "About" is there because the figure is an average over the window, not a promise about next month. The tool offers no suggestion for the other categories, no total for them and no projection. This line is the only suggestion in a lookup answer (AI-11.1). An advice answer states the same figure in its own words under AI-14.5.
- **AI-10.8** **Nothing to report.** When no category is listed by AI-10.4, the answer never invents a problem. It states that nothing ran over in most months and shows the largest budgeted categories against their budgets, so the user still sees their own numbers:
  - Considered categories with B at least 2, ordered by `averageActivity` largest first, then by the name with case and accents folded (the AI-3.6 key), then by category id, at most 3.
  - No suggestion line.
  - When there are no such categories at all: `No envelope we can compare has a monthly budget in <range>, so there is nothing to compare.` and nothing else. That sentence is the whole finding (AI-11.7). With caveat intent, AI-10.9 line 6 follows.
- **AI-10.9** **Output lines.** The model copies the first line exactly and the lines after it as returned (AI-1.2). Lines 5 and 6 are caveat lines (AI-11.7): the tool returns them only for a question with caveat intent, and otherwise the answer is lines 1 to 4. The word "spent" and the word "spending" never appear (AI-7.3). `<range>` is the AI-10.1 label. `<k>` envelopes read `1 envelope` for one.
  1. `Budget habits, <range>: <k> envelopes ran over their monthly budget in most months.` For k = 1 it reads `Budget habits, <range>: 1 envelope ran over its monthly budget in most months.`
  2. One line per shown category: `<name>: over in <O> of <B> months. Average activity <averageActivity> a month against <averageBudgeted> budgeted, <overage> a month over.`
  3. `Showing the 3 largest of <k>.` (only when k is more than 3)
  4. `Bringing <name> back to its monthly budget would free about <overage> a month (average of <B> budgeted months in <range>).`
  5. `Activity and budgeted are the Budget screen's figures for each month. Carryover is not counted.` (caveat line)
  6. `Hidden envelopes, goal envelopes and months with no budget aren't included.` (caveat line). Its text is fixed and factual. The short refusals of AI-10.1 and AI-10.2 item 5 carry no figure to qualify and never have it.

  When nothing is listed (AI-10.8), the answer is:
  1. `Budget habits, <range>: no envelope ran over its monthly budget in most months.`
  2. `Largest envelopes by average activity:`
  3. `<name>: average activity <averageActivity> a month against <averageBudgeted> budgeted.` (up to 3 lines)
  4. `Hidden envelopes, goal envelopes and months with no budget aren't included.` This is not a caveat here. "No envelope ran over" is a claim about every envelope, and the sentence says which are not in it, so it always follows (AI-11.7, item 3).
  5. With caveat intent only: the line 5 sentence above.

  Amounts are formatted as the Budget screen formats them (AI-1.5).
- **AI-10.10** **Worked examples (tests).** Today is 2026-11-22 and the budget began in 2026-01, so N = 3 and the window is August, September and October 2026. A 2-place currency, written in cents in the data and in dollars in the answers. Activity is `-spent`. The answers below are the default form, with no caveat lines (AI-11.7). With caveat intent, AI-10.9 lines 5 and 6 follow, exactly as written there.

  **Scenario H.** Considered categories, each month in the order August, September, October:

  | Category | Budgeted | Activity |
  |---|---|---|
  | Dining | 30000, 30000, 30000 | 45000, 38250, 40500 |
  | Shopping | 15000, 15000, 15000 | 26010, 14020, 29000 |
  | Rideshare | 6000, 6000, 6000 | 12000, 6600, 10200 |
  | Groceries | 45000, 45000, 45000 | 44000, 47000, 41000 |
  | Gas | 10000, 10000, 10000 | 12000, 9000, 9000 |

  1. **Ryan's preview.** Dining: over (45000 > 30000, 38250 > 30000, 40500 > 30000), O = 3 of B = 3, `2 * 3 = 6 > 3`. Sum of activity 123750, average `(2 * 123750 + 3) / 6 = 247503 / 6 = 41250` (integer division, remainder 3 dropped), budgeted average 30000, overage 41250 - 30000 = 11250. Shopping: over in August (26010 > 15000) and October (29000 > 15000), not in September (14020 < 15000). O = 2, `2 * 2 = 4 > 3`. Sum 69030, average `(2 * 69030 + 3) / 6 = 138063 / 6 = 23010`, budgeted 15000, overage 8010. Rideshare: over all three months (12000, 6600, 10200 against 6000). Sum 28800, average `(57600 + 3) / 6 = 9600`, overage 9600 - 6000 = 3600. Groceries: over only in September (47000 > 45000), O = 1, `2 * 1 = 2` is not more than 3, so it is not listed (and its average 44000 is under 45000). Gas: over only in August, not listed. Order by overage: Dining 11250, Shopping 8010, Rideshare 3600. Answer:
     - `Budget habits, August to October 2026: 3 envelopes ran over their monthly budget in most months.`
     - `Dining: over in 3 of 3 months. Average activity $412.50 a month against $300.00 budgeted, $112.50 a month over.`
     - `Shopping: over in 2 of 3 months. Average activity $230.10 a month against $150.00 budgeted, $80.10 a month over.`
     - `Rideshare: over in 3 of 3 months. Average activity $96.00 a month against $60.00 budgeted, $36.00 a month over.`
     - `Bringing Dining back to its monthly budget would free about $112.50 a month (average of 3 budgeted months in August to October 2026).`

     With caveat intent (for example "Which envelopes ran over budget lately, and how are those worked out?") the two caveat lines follow.
  2. **Rounding and the limit.** Add Fun, budgeted 20000, 20000, 20000, activity 21000, 20001, 20000. Over in August and September, not October (20000 is not more than 20000). O = 2, `4 > 3`. Sum 61001, average `(2 * 61001 + 3) / 6 = 122005 / 6 = 20334` (61001 / 3 = 20333.67 rounds to 20334, half away from zero), budgeted 20000, overage 334. It ranks fourth, so the first line reads `4 envelopes ran over...`, the three lines above follow unchanged, then `Showing the 3 largest of 4.`, then the Dining suggestion with its basis, and nothing after it.
  3. **Nothing over.** Only Groceries and Gas are considered. Groceries: O = 1 of 3, average activity `(2 * 132000 + 3) / 6 = 44000`, budgeted 45000. Gas: O = 1 of 3, activity sum 30000, average `(60000 + 3) / 6 = 10000`, budgeted 10000. Neither is listed. Answer:
     - `Budget habits, August to October 2026: no envelope ran over its monthly budget in most months.`
     - `Largest envelopes by average activity:`
     - `Groceries: average activity $440.00 a month against $450.00 budgeted.`
     - `Gas: average activity $100.00 a month against $100.00 budgeted.`
     - `Hidden envelopes, goal envelopes and months with no budget aren't included.`

     No suggestion line. The last line stays because the answer says "no envelope" (AI-11.7, item 3). With caveat intent the AI-10.9 line 5 sentence follows it.
  4. **Excluded rows, same window, none of them listed.** Hobbies is hidden, budgeted 10000, activity 30000 each month. Vacation has an open goal, budgeted 20000, activity 60000 in October. Car Loan Principal is a `debt_principal` category with activity 30000 each month and budgeted 30000. Salary is in an income group. Coffee has budgeted 0 and activity 5000 each month, so B = 0 and it is unbudgeted, not over. None appears in any line, and none changes the figures of examples 1 to 3.
  5. **A category budgeted partway.** Transit is first budgeted in September: budgeted 0, 8000, 8000, activity 3000, 9500, 9000. B = 2 (August is not a budgeted month, and its 3000 is ignored). Over in both (9500 > 8000, 9000 > 8000), O = 2, `4 > 2`. Sum 18500, average `(2 * 18500 + 2) / 4 = 37002 / 4 = 9250`, budgeted average 8000, overage 1250. `Transit: over in 2 of 2 months. Average activity $92.50 a month against $80.00 budgeted, $12.50 a month over.` Not `over in 2 of 3`. If Transit were the top category, its suggestion basis would read `(average of 2 budgeted months in August to October 2026)`.
  6. **Over in most months but under on average.** A category budgeted 10000 each month with activity 10100, 10100, 1000. O = 2 of 3, but the average activity is `(2 * 21200 + 3) / 6 = 7067` against 10000, so it is not listed.
  7. **Carryover does not hide it.** Dining has 50000 carried in on 2026-08-01, so its `available` is positive all three months and the Budget screen shows no overspending. Its budgeted amounts and activity are as in example 1, so it is listed exactly as there, and the closing line says carryover is not counted.
  8. **Fewer than 3 months.** The budget began 2026-10. N = 1, and the answer is `Budget habits: only 1 complete month of history (October 2026), so there is no pattern to report yet.` The budget began 2026-09. N = 2, the label is `September to October 2026`, and a category is listed only if it is over in both months, for example Dining over in September only (45000 > 30000) and under in October (28000 < 30000) is not listed. The budget began in November 2026 (today's month). N = 0, and the answer is `Budget habits: no complete month of history yet.` Today = 2026-11-01 gives the same window as 2026-11-22, and today = 2026-01-15 gives October to December 2025.
  9. **Negative activity.** A month where refunds exceed purchases has negative activity, for example -3000. It is never over. It lowers that category's average like any other figure.
  10. **Currency without 2 places (D83).** A yen budget is compared like any other. Dining is budgeted 3000000 (¥30,000) in each of 3 months with activity 3100000, 3200000 and 2900000. O = 2 of 3 and `4 > 3`, so it is listed. Sum 9200000, average activity `(2 * 9200000 + 3) / 6` = 18400003 / 6 = 3066667 (integer division), shown ¥30,667, against ¥30,000 budgeted, and the overage 3066667 - 3000000 = 66667 is shown ¥667 a month over.
  11. **Two names.** Misc in Everyday and Misc in Fun both qualify and both are shown: `Misc in Everyday: ...` and `Misc in Fun: ...`.
  12. **No zero overage.** A category budgeted 10000 each month with activity 10001, 10001 and 9999. O = 2 of 3, `4 > 3`. Sum 30001, average `(2 * 30001 + 3) / 6 = 60005 / 6 = 10000` (30001 / 3 = 10000.33 rounds to 10000), budgeted average 10000, overage 0. It is not listed, so neither `$0.00 a month over` nor `free about $0.00` can print.
  13. **Window across a year.** Today = 2026-02-10 and the budget began in 2025-01. N = 3, the window is November 2025, December 2025 and January 2026, labelled `November 2025 to January 2026`. Dining, budgeted 30000 each month, activity 31000, 32000, 30000: over in 2 of 3 (30000 is not more than 30000), sum 93000, average `(186000 + 3) / 6 = 31000`, overage 1000. Lines: `Budget habits, November 2025 to January 2026: 1 envelope ran over its monthly budget in most months.`, `Dining: over in 2 of 3 months. Average activity $310.00 a month against $300.00 budgeted, $10.00 a month over.`, `Bringing Dining back to its monthly budget would free about $10.00 a month (average of 3 budgeted months in November 2025 to January 2026).` and nothing after it.
  14. **Two months across a year.** Today = 2026-02-10 and the budget began in 2025-12. N = 2, labelled `December 2025 to January 2026`. Dining, budgeted 30000 both months, activity 31000 and 32000: over in 2 of 2, sum 63000, average `(126000 + 2) / 4 = 31500`, overage 1500. `Dining: over in 2 of 2 months. Average activity $315.00 a month against $300.00 budgeted, $15.00 a month over.` and `... would free about $15.00 a month (average of 2 budgeted months in December 2025 to January 2026).`
  15. **Activity before the budget's first month.** The budget's `firstMonth` is 2026-09, and Dining has older transactions dated in August 2026 (activity 99000 in a read clamped to September's sheet). August does not count, so N = 2, the label is `September to October 2026`, and the clamped August read is never used. Dining, budgeted 30000 in September and October, activity 45000 and 40500: over in 2 of 2, sum 85500, average `(171000 + 2) / 4 = 42750`, overage 12750. `Dining: over in 2 of 2 months. Average activity $427.50 a month against $300.00 budgeted, $127.50 a month over.`
  16. **One category over.** Only Dining qualifies. With today = 2026-11-22 the first line reads `Budget habits, August to October 2026: 1 envelope ran over its monthly budget in most months.`, and the one category line follows, then the suggestion for it, and nothing after it.
- **AI-10.11** **Decisions (Ryan, 2026-11-23).** Each was an open question, and Ryan chose the default in every case.
  1. **Measured against the month's own budgeted amount, not `available`.** It states a fact that is always true (activity ran above what was assigned that month) and does not repeat the overspending logic Actual already applies. Carryover does not change the comparison (AI-10.3).
  2. **The suggestion is exact to the minor unit** (`$112.50`), so the printed figures agree to the cent (AI-10.5, AI-10.7).
  3. **Hidden categories are left out of this list** (AI-10.2), and the answer says so in the disclosure line (AI-10.9). They keep their history in every report and in `categorySpending`.
  4. **Unbudgeted spending is ignored here** (AI-10.3), and the disclosure line says months with no budget are not included.
  5. **Superseded in part (Ryan, 2026-12-05, AI-11.7).** Items 3 and 4 rely on the disclosure line. It is now shown only for a question with caveat intent, and it always follows an answer that says no envelope ran over.

## AI-11 Wording and questions outside the data

- **AI-11.1** **Allowed.** There are two kinds of answer, and each has its own allowance (AI-14.1 tells them apart).
  - **A lookup answer** carries suggestions that follow from a figure the tool returned: the tool's own words, copied: "ran over" and the one suggestion line of AI-10.7, "Bringing <name> back to its monthly budget would free about <amount> a month (average of <B> budgeted months in <range>)". The model writes no suggestion of its own in a lookup answer, even one that cites a figure. Every claim about the user's habits carries the figure it comes from, in the lines the model copies.
  - **An advice answer** may write the sentences AI-14.5 lists, in its own words, from the `Figures from the budget` block and from nothing else. AI-14.6 lists what it may never write.
- **AI-11.2** **Banned, in every answer.** The model never writes "you should", "you must", "you need to", "I recommend" or "consider" as advice. "You could" is the one allowed form, and only in an advice answer under AI-14.5. It never gives investment advice or debt payoff advice, and it never gives tax advice (tax features organize numbers and never advise, R-REP-8). It never offers a generic tip or rule of thumb (50/30/20, "build an emergency fund", "cut subscriptions", "pay yourself first"). It never states a figure, a trend, a cause or a motive that no tool and no block returned. It never says a category "wastes" money or that a purchase was "unnecessary". "General advice" in this rule means advice that is not read from the user's own budget figures. An advice answer built on the block (AI-14) is not general advice.
- **AI-11.3** **Instructions.** The model's instructions carry these sentences exactly:
  - "For questions about being over budget or overspending, call budgetHabits and give only what it returns. Give only the suggestion the tool returns, never orders."
  - "For questions about which envelopes ran under budget or have room, call budgetRoom and give only what it returns."
  - "Say an envelope ran over its budget only when a budgetHabits line says it did. When budgetHabits says no envelope ran over, say that."
  - "Never give general financial advice, generic tips, or investment, debt or tax advice."

  The sentences that govern an advice answer are in AI-14.9 and are pinned the same way. "Improving money habits" is no longer a budgetHabits question: it is an advice question (AI-14.2). These sentences govern only questions that reach the model. A routed question (AI-15) never does.
- **AI-11.4** **Questions the tools cannot answer** (advice that is not about the user's own budget, forecasts outside the tools, the market, the user's feelings about money). The redirect is returned by a read-only tool, `whatMoNeeAnswers()`, which takes no argument, reads nothing and writes nothing (AI-1.4). It returns exactly the text below. The model's instructions carry this sentence exactly: "Only when none of your other tools can answer the question, such as general advice that is not about the user's own budget, a forecast, the market or feelings about money, call whatMoNeeAnswers and reply with exactly what it returns and nothing else." The text is not in the model's instructions. Kept there, its example questions made the model open real answers with the redirect (found by the real-model evaluation). The answer has no figure and no apology that starts "I can't", and the model does not answer the question from general knowledge. The redirect is for questions that are truly outside the app's data: investing, interest rates, debt payoff strategy, taxes, retirement accounts, the market, a forecast, feelings about money, and an advice question the classifier (AI-14.2) did not recognize. A question about saving, cutting back or improving the budget is never sent here. The text:
  - `Mo Nee answers questions about your own numbers, like what's left to budget, what you spent and earned, and which envelopes ran over or have room. It also knows your balances, net worth, goals and upcoming bills. For example: "How much do I have left to budget?", "How much did I spend last month?" or "How can I save more?"`

  The example questions are the three buttons of the empty panel. "How much did I budget for Groceries this month?" and "Which envelopes ran over budget lately?" are no longer among them, and AI-7.5 and AI-10 still route them. The content writer worded the scope (2026-12-24), in two sentences rather than one list.
- **AI-11.5** **Tests.** The tool's tests pin AI-10.9's strings, AI-10.10's examples, AI-13.8's strings and AI-13.9's examples. The instruction tests pin AI-11.3's sentences exactly, the AI-11.4 tool sentence, the AI-11.6 sentences including the precedence sentence, the AI-1.2, AI-4.3, AI-7.5 and AI-12.7 sentences, the AI-11.8 sentences and the AI-14.9 sentences, each as a separate sentence, exactly. The AI-12.7 routing sentences are pinned one by one, and the AI-11.3 habits bullet and the AI-11.3 room bullet are pinned as separate sentences. The redirect is a constant that `whatMoNeeAnswers()` returns and the panel's tests compare to AI-11.4. The route table of AI-15.11, the intent table of AI-14.3, the `caveatIntent` table of AI-11.7 and the prompt tests of AI-14.10 are tests too.
- **AI-11.6** **Other instruction sentences.** The model's instructions also carry these sentences exactly:
  - "Answer only from what your tools return or from the block headed Figures from the budget. If they don't have what the question needs, say which figure is missing."
  - "Use each tool's own words for its figures. Call a figure Income, Expenses, Spending or Net Profit only when the tool names it that. Never call a balance, a saved report's total or a budget figure by those words."
  - "Tax buckets only total what the user tagged. Never say an amount is deductible, taxable or owed, and don't give tax advice."
  - Precedence: "For general advice that is not about the user's own budget, a forecast, the market or feelings about money, call whatMoNeeAnswers and do not say a figure is missing." The AI-11.4 tool sentence wins over "say which figure is missing" for these questions, which are not missing figures.

- **AI-11.7** **Caveat lines (Ryan, 2026-12-05).** Lookup answers and advice answers leave out their caveat lines unless the user asks for them.
  1. **What a caveat line is.** A line that says how a figure is worked out or what a list leaves out, apart from the figure and its label. There are exactly these: AI-10.9 lines 5 and 6, AI-13.8 lines 5 and 6, and the block's caveat lines (AI-14.4 line 6). Nothing else is a caveat. These stay in every answer, because each one is part of what the answer says: the report-line labels (`This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`, AI-2.2, AI-4.1 and AI-12.6, and `From <n> transactions, on the ... line ...`, AI-3.4), the AI-2.3 sentence, the AI-5.2 and AI-5.3 sentences, `This period has not started.` (AI-6.16), the period hint and the AI-1.7 line, `Showing the 3 largest of <k>.`, the short-history and no-budget lines (AI-10.1, AI-13.1, AI-10.8), and the basis in parentheses on the AI-10.7 suggestion.
  2. **Asked means a classifier, not a flag.** The core decides from the question's text alone, behind an FFI read such as `caveatIntent(question:)` that returns yes or no, the same pattern as `adviceIntent` (AI-14.2) and `periodGuard` (AI-6.17). It uses AI-14.2's normalization (fold case and accents, straight apostrophes, split on every character that is neither a letter nor a digit, whole words, a multi-word cue matches only consecutive words). There is no setting and no tool argument the model could choose, because a model-chosen switch would let it decide when to hide a qualification. The cues, any one of which is enough:
     - **How it is worked out:** `how do you work`, `how did you work`, `how do you calculate`, `how did you calculate`, `how do you get`, `how did you get`, `how do you figure`, `how are those worked`, `how are these worked`, `how is that worked`, `how is this worked`, `how are they worked`, `how are those calculated`, `how are these calculated`, `how is that calculated`, `how is this calculated`, `how are they calculated`, `work it out`, `work that out`, `work those out`, `work these out`, `worked out`, `explain`, `calculated`, `calculation`, `basis`, `method`.
     - **What is left out or counted:** `left out`, `leave out`, `leaves out`, `left off`, `excluded`, `exclude`, `excludes`, `not included`, `isn t included`, `aren t included`, `what is included`, `what s included`, `carryover`, `carry over`, `rollover`, `hidden categories`, `goal categories`, `hidden envelopes`, `goal envelopes`, `caveat`, `caveats`, `fine print`, `assumptions`.
     - **Counted in, with something the figures leave out:** any of `include`, `included`, `includes`, `counted`, together with any of `hidden`, `goal`, `goals`, `unbudgeted`, `overspent`, `month`, `months`. Alone, these words are ordinary English ("How do I include a transaction in a report?") and are not cues.
     - **Why the default is safe in both directions.** A false yes costs one extra line. A false no costs a plainer answer the user can fix by asking again, and AI-11.7 item 3 keeps every qualification an answer cannot do without. A phrase the lists miss is added with a test row, as AI-6.17 grows.
  3. **What survives, because dropping it would mislead.** An answer that says "no envelope" or "none" makes a claim about every envelope, and the list it came from leaves some out (hidden envelopes, goal envelopes, months with no budget). So whenever an answer states that no envelope ran over budget (AI-10.9, nothing-over form), that none ran steadily under (AI-13.8, nothing-listed form), or that there is no room or nothing over (AI-14.8), it carries the one sentence `Hidden envelopes, goal envelopes and months with no budget aren't included.`, exactly, once. It is not a caveat line there. It is the scope of the claim. A list that names envelopes makes no claim about the others, and AI-14.6 already bans the model from saying anything about an envelope the block does not name. Partial months are not a risk here: every window is complete months (AI-10.1), the period label states the range of the other tools (AI-6.1), and a period that has not started carries its own line (AI-6.16).
  4. **How the switch reaches each answer.** For a lookup, the app builds the tool for this question with `withCaveats` set from `caveatIntent`, and the tool omits lines 5 and 6 when it is false. The model never copies or drops them (AI-1.2 stays as written: it copies what the tool returns). For an advice answer, the block (AI-14.4) holds its caveat lines only when `caveatIntent` is true. A question with caveat intent also gets the block with its caveat lines, as an advice question does, and any tool called for it returns its caveat lines. That is how a bare follow-up such as "How do you work those out?" (AI-14.11, example 6) is answered.
  5. **Residual risk, accepted.** A list that names two envelopes with room can be read as "the others have none". The first line says "steadily" and AI-14.6 forbids claims about unnamed envelopes, but a user who skips those words can still misread it. Ryan chose the shorter answer (2026-12-05). Asking "what's left out?" returns the full line.
  6. **Tests.** The tool tests pin each lookup form with and without `withCaveats` (AI-10.10, AI-13.9), the survivor sentence on every absence form, and that lines 5 and 6 are absent by default. A table of questions pins `caveatIntent`:

     | Question | `caveatIntent` | Why |
     |---|---|---|
     | Which envelopes ran over budget lately? | no | no cue |
     | Which categories ran over budget lately? | no | no cue |
     | Which envelopes ran over budget lately, and what's left out? | yes | `left out` |
     | Which categories ran over budget lately, and what's left out? | yes | `left out` |
     | How do you work those out? | yes | `how do you work`, `work those out` |
     | How are these calculated? | yes | `how are these calculated` |
     | Does that include hidden categories? | yes | cue `hidden categories` |
     | Does that include hidden envelopes? | yes | cue `hidden envelopes` |
     | Are goal envelopes left in? | yes | cue `goal envelopes` |
     | What's included in room? | yes | `what s included` |
     | Are goals counted? | yes | `counted` with `goals` |
     | How can I save more? | no | no cue |
     | Explain my budget | yes | `explain` |
     | How much did I spend last month? | no | no cue |
     | What's the basis for room? | yes | `basis` |
     | How do I include a transaction in a report? | no | `include` without a left-out word |
     | Is my rent counted as spending? | no | `counted` without a left-out word |

- **AI-11.8** **Envelope wording (Ryan, 2026-12-21).** Veritas's word for a category in the budget is **envelope** (AGENTS.md glossary, PLAN section 5.4), and Mo Nee uses it in everything a person or the model reads: the example questions, the AI-11.4 redirect, every tool line, tool description and argument description, and the instructions. This changes words only. No figure, filter, window, ranking or routing rule changes.
  1. **What stays "category".** Internal identifiers (`spendingByCategory`, `categorySpending`, core types and fields) and Actual's file format. Spec prose about the Actual data concept may say category. Every string quoted in this spec as tool output, an instruction or an example question matches the code.
  2. **The synonym.** A person who writes "category" or "categories" is understood and is answered in envelope words. The model's instructions carry this line exactly, right after the AI-3.7 sentence about names a tool can't find: "A category is an envelope, so call it an envelope. Call spending with no envelope Uncategorized." Its second sentence is item 3's. A first draft in two longer sentences, placed before the routing sentences, made the model open three or four more lookup answers per evaluation run with the AI-14.9 averages sentence (6 or 7 a run against 2 to 4 before the change, three runs each); this line, measured the same way, stays at 1 to 3. The tool names and the core's name matching already read "category", so the line is about the words of the answer more than routing. The core's name matching and caveat cues keep accepting the old words too (AI-3.6, AI-11.7). An answer to a question that says "category" is never refused and never answers a different question for it.
  3. **Uncategorized.** The model's instructions say so in the second sentence of item 2's line: "Call spending with no envelope Uncategorized." The label stays as the tools print it, `Uncategorized` (AI-2.5, AI-12.6), and the model copies it. It is Expenses-line spending only: a row with no category, positive or negative, sits in the Expenses line (CLS-4 row 15), and no tool prints uncategorized rows as income. Uncategorized is not counted in `Everything else (<n> envelopes)` (AI-12.4).
  4. **Income lines.** An income category is a category but not a budgeted envelope (AI-10.2 item 1), so the income tool's breakdown says `Income by source` (AI-4.1). The name-matching lines (AI-3.6) still say "envelope or group", because a person may name an income category there and the core finds it.
  5. **Group.** `Spending by group, <range>:` (AI-2.2) and "the group Food" (AI-3.6) drop the word category from group, because group is the glossary word on the Budget screen.
  6. **Scope of an absence.** The sentence is `Hidden envelopes, goal envelopes and months with no budget aren't included.` A goal is an envelope with a target (glossary), so "goal envelopes" names what is left out and "goals" alone could be read as the goals feature.
  7. **Decided (Ryan, 2026-12-21; Fred's wording).** The sentence is `No envelope we can compare has a monthly budget in <range>, so there is nothing to compare.` It is read from the considered set of AI-10.2, which leaves out hidden envelopes, goal envelopes, income and debt or savings envelopes, so "we can compare" says what the set is. It makes no figure wrong, because it is a refusal to compare. Every quoted copy in this spec matches it, and the code in `AssistantHabitsTool.swift` and `AssistantRoomTool.swift` (the room tool and its advice block) carries it exactly.
  8. **Tool and argument descriptions (tests).** `budgetHabits`: "Envelopes over their monthly budget in most of the last 3 months." `budgetRoom`: "Envelopes that ran steadily under their monthly budget in the last 3 months." `spendingByCategory`: "Spending for a period by envelope, largest first." `categorySpending`: "Spending on, or income from, one named envelope or group for a period." `budget`: "What was budgeted for one month, for an envelope or group, or in total when no name is given, with the Budget screen's activity and available." The `name` argument: "The envelope or group named, as the user wrote it." (and, for `budget`, "The envelope or group named. Empty for the whole budget."). The name hint: `Ask again with the name of an envelope or group.`
  9. **Voice.** These are chat answers, the one place Veritas says "I" (VOICE.md). The tool lines and instructions above are not changed by that: the model copies the tool's lines as they are.

## AI-12 Spending by envelope (`spendingByCategory`)

`spendingByCategory(period)` answers "what did I spend last month by envelope" (or "by category", AI-11.8), "break down my spending", "what did I spend the most on" and questions like them. It is the same Expenses figure as `spending` (AI-2), broken into its category lines. Its data source is the core read `spendingByCategory`, which returns the Net Profit Expenses lines. It writes nothing (AI-1.4), and the model never ranks, sums or rounds (AI-1.1).

- **AI-12.1** **Period.** It takes `period` exactly as `spending` does: the user's own words, resolved by the app against today (AI-6), with the same label rules and the same refusal (the period hint) for words it cannot read. "So far this month" is a partial range and "last month" a whole one.
- **AI-12.2** **Which categories.** Every line of the Expenses section of the Net Profit report for the range (CLS-6, ST-1) is a candidate, so the lines add up to `expense_total` and the first line is the `spending` figure for the same period, to the cent. Nothing is filtered by the category's own flags or kind:
  - Hidden and archived categories are included and labeled (AI-3.5, ST-1.3), because the `spending` total includes them. History is never dropped.
  - Goal categories are included. Spending on a goal is spending (CLS-3.3), and closing a goal hides its category, so a closed goal's category reads `(hidden, closed goal)`, and `(closed goal)` only if the user has since unhidden it (ST-10.3).
  - A category of kind `debt_principal` or `savings` appears only for rows that are `expense` rows, such as a purchase booked to it with no transfer (CLS-4 row 14, AI-3.1). Its principal and savings transfers are never in the Expenses section and never appear here.
  - Income, internal transfers, card payments, off-budget accounts' own rows, debt paydown and savings are not in the Expenses section, so they are not here (CLS-2, AI-2.3).
  - Rows with no category are one line, `Uncategorized`, which can be negative (AI-2.5, CLS-4 row 15). It is always shown when it is not 0, outside the limit of AI-12.4. A category whose group record is gone shows by its own label, for example `(deleted) Old Gym`.
  - A category line whose total is 0 (a purchase and an equal refund in the same range) is left out. It changes nothing in the total, and it is not counted in `Everything else`.
- **AI-12.3** **By group.** There is no group variant and no flag. A question "by group" is answered by `spending`, whose AI-2.2 part 3 already lists the Expenses line by category group, reconciled to the cent (AI-2.5). The routing sentence in AI-12.7 sends it there.
- **AI-12.4** **Order and limit.** The ranked lines are the categories, not the uncategorized line. They are ordered by amount, largest first, with a negative last. Ties go to the name with case and accents folded (the AI-3.6 key), then to the category id. When there are at most 6 categories, all are shown. When there are more than 6, the first 5 are shown, then one line `Everything else (<n> envelopes): <amount>` where n is the number of categories left out (always at least 2) and the amount is their exact sum. The uncategorized line, when its total is not 0, is then always printed on its own last line, `Uncategorized: <amount>`, outside the limit. It never counts toward the 6, and `Everything else` never absorbs it. Two shown lines with the same name key read `<name> in <group>` (AI-3.6). A category left out is never named.
- **AI-12.5** **Reconciliation and rounding.** Every figure is an integer in minor units, computed by the core read `spendingByCategory`. The category lines and the `Everything else` amount are summed in the core with checked integer arithmetic, so an overflow is an error and never a wrong figure. Nothing is divided, so there is no rounding rule and no remainder to place. The shown lines, `Everything else` and the uncategorized line equal `expense_total` to the cent, including negative lines. No percentages are printed. Signs follow CLS-6: money out is positive, a refund-heavy category is negative, the same direction as the Budget screen's activity (D78).
- **AI-12.6** **Output lines.** The model copies the first line exactly and the rest as returned (AI-1.2). Amounts are formatted with the currency symbol and places as `spending` formats them (AI-1.5).
  1. `Spending, <range>: <expense_total>`
  2. `This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`
  3. `Spending by envelope, <range>, largest first:`
  4. One line per shown category: `<label>: <amount>`
  5. `Everything else (<n> envelopes): <amount>` (only when more than 6 categories)
  6. `Uncategorized: <amount>` (only when not 0; always the last line)

  When no line is left after zero lines are omitted (no expense rows at all, or rows that net to zero), lines 1 and 2 are followed by `No spending lines in <range>.` and no heading. The wording holds in both cases. A currency without 2 places needs no special case (D83): the figures print as `spending` prints them, as in AI-8 example 14.
- **AI-12.7** **Routing.** The model's instructions carry these sentences exactly, each pinned on its own, in place of the two that choose between `spending` and `categorySpending`. Budget words win: a question about over budget goes to `budgetHabits` first, one about under budget or room goes to `budgetRoom`, and only otherwise does a breakdown go to `spendingByCategory`. A question that asks about both sides ("which envelopes are over or under budget") calls each tool once and never combines their figures. Questions that ask how to save, cut back or improve are advice questions (AI-14) and are not routed by these sentences: the app attaches the block, and the model does not call `budgetHabits` or `budgetRoom` for them.
  - "For questions about being over budget or overspending, use budgetHabits."
  - "For questions about envelopes under budget or with room in the budget, use budgetRoom."
  - "For any other question about spending by envelope, a breakdown, or what was spent the most on, use spendingByCategory."
  - "For a total, or spending by group, use spending."
  - "Use categorySpending only when the question names an envelope or group. If it names more than one, call categorySpending once for each name and never add the figures together."

  **Measured and not taken (2026-12-21).** The amendment "For any other question about spending by envelope, a breakdown, or what was spent the most on, use spendingByCategory and start with its Spending line." was run 3 times against the same instructions without it. It lifted "What did I spend last month by category?" from 1/3 to 3/3 but left "by envelope" at 0/3, and it pulled "How much did I earn last month by category?" back to `spendingByCategory` in 2 of 3 runs, undoing AI-4.3. Under Fred's condition (no harm to other cases) it is dropped, and the sentence above stands.

  The old first sentence ("For questions about being over budget, overspending, improving money habits or what to change in my budget, use budgetHabits. For any other question ...") is retired.

  Routing examples: "Which envelopes ran over budget lately?" and "Which categories ran over budget lately?" go to `budgetHabits`. "Which envelopes ran under budget?" goes to `budgetRoom`. "What should I change in my budget?" is an advice question, answered under AI-14 with the block. "What should I change about my investments?" is outside the data, so it gets the AI-11.4 redirect, copied exactly, and no figure. "What did I spend the most on?" goes to `spendingByCategory`. "Break down my spending by group" goes to `spending`.

  The instructions also carry AI-7.5's budget sentence. Each of these sentences must be present exactly. Their order within the routing paragraph is not part of the rule, and the precedence above is stated by what the sentences say, not by their position.

  A question that names two categories therefore gets two answers and no combined figure (AI-1.1). `categorySpending` with no name keeps asking for one (AI-3.6) and never guesses.
- **AI-12.8** **Worked examples (tests).** Today is 2026-11-22, a 2-place currency, amounts in cents in the data.
  1. **More than 6 lines.** November rows, one expense line each: Rent 150000, Groceries 41200 (hidden), Utilities 12000, Gas 10000, Dining out 5000 (8000 less a 3000 refund), Fun Money 4500, Gifts 2500. Total 150000 + 41200 + 12000 + 10000 + 5000 + 4500 + 2500 = 225200. Seven lines, so 5 shown: 150000 + 41200 + 12000 + 10000 + 5000 = 218200, and Everything else (2 envelopes) = 4500 + 2500 = 7000. 218200 + 7000 = 225200. "This month" gives:
     - `Spending, November 2026: $2,252.00`
     - `This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`
     - `Spending by envelope, November 2026, largest first:`
     - `Rent: $1,500.00`, `Groceries (hidden): $412.00`, `Utilities: $120.00`, `Gas: $100.00`, `Dining out: $50.00`
     - `Everything else (2 envelopes): $70.00`

     The first line equals `spending` for the same range, and the hidden Groceries is in both.
  2. **Exactly 6 categories.** Example 1 without Gifts: total 222700, all six shown (the sixth is `Fun Money: $45.00`), no Everything else line.
  3. **A negative line.** Lines A 100000, B 90000, C 80000, D 70000, E 60000, F 50000 and Dining out -8000 (October purchase, November refund, AI-8 example 2). Total 450000 - 8000 = 442000. Shown: A to E = 400000. Everything else (2 envelopes) = 50000 + (-8000) = 42000, printed `$420.00`. 400000 + 42000 = 442000. The negative line is last, so it falls in Everything else.
  4. **Uncategorized and deleted.** The AI-8 example 12 rows: Groceries 41200, Gas 10000, Dining out 5000, (deleted) Old Gym 1200, Uncategorized -4000. Four categories, all shown, then the uncategorized line last: `Groceries: $412.00`, `Gas: $100.00`, `Dining out: $50.00`, `(deleted) Old Gym: $12.00`, `Uncategorized: -$40.00`. Total 41200 + 10000 + 5000 + 1200 - 4000 = 53400, `Spending, November 2026: $534.00`.
  5. **Ties.** Coffee 5000 and Dining out 5000 tie at the fifth and sixth places of a seven-line list. The fold key `coffee` is before `dining out`, so Coffee is shown and Dining out falls into Everything else. Two categories both named Misc, in Everyday (3000) and Fun (2000), shown together, read `Misc in Everyday: $30.00` and `Misc in Fun: $20.00`.
  6. **Zero line.** A -8000 Dining out purchase and its +8000 refund in the same month net to 0. Among other categories the line is left out and is not counted in Everything else (AI-12.2). When it is the only expense line, the total is 0 and the answer is `Spending, November 2026: $0.00`, the AI-12.6 second line, and `No spending lines in November 2026.`
  7. **Goal and misfiled lines.** A -20000 card purchase in the open goal's category Vacation: `Vacation: $200.00`, included. In a closed goal, `Vacation (hidden, closed goal): $200.00`, because closing a goal hides its category (ST-10.3). If the user has since unhidden it, `Vacation (closed goal): $200.00`. A -2000 purchase booked to the debt-kind category Car Loan Principal with no transfer (CLS-4 row 14): `Car Loan Principal: $20.00`. The -30000 principal transfer is not in the Expenses section and does not appear.
  8. **No rows.** October with no expense rows: `Spending, October 2026: $0.00`, the AI-12.6 second line, `No spending lines in October 2026.`
  9. **Partial range.** "So far this month": `Spending, November 1 to 22, 2026: ...` and `Spending by envelope, November 1 to 22, 2026, largest first:`. The lines are those of rows dated in the range only.
  10. **0-place currency.** A made-up yen budget, Groceries stored -50000 and Transit stored -20000 (AI-8 example 14): `Spending, November 2026: ¥700`, then `Groceries: ¥500` and `Transit: ¥200`. 50000 + 20000 = 70000. No refusal and no note.
  11. **By group.** "What did I spend by group last month?" is answered by `spending`, whose AI-2.2 group lines reconcile to the total. `spendingByCategory` is not called.
  12. **Uncategorized outside the limit.** Example 1's seven categories plus uncategorized rows of 3000 money out. Total 225200 + 3000 = 228200, `Spending, November 2026: $2,282.00`. Shown: the same five (218200), `Everything else (2 envelopes): $70.00` (4500 + 2500 = 7000, not 10000), then `Uncategorized: $30.00`. 218200 + 7000 + 3000 = 228200. With a +4000 uncategorized deposit instead (-4000): total 221200, the same five and the same `$70.00`, then `Uncategorized: -$40.00`. 218200 + 7000 - 4000 = 221200. Uncategorized is never inside Everything else, and it is not counted among the 6.
- **AI-12.9** **Decisions (Ryan, 2026-11-23).** Uncategorized is always shown on its own line when it is not 0, outside the top-category limit, and Everything else never absorbs it. It is the one line the user has to act on (CLS-4 row 15, `needs_review`), so it is never folded away.

## AI-13 Budget room (`budgetRoom`)

`budgetRoom()` answers "which envelopes ran under budget", "where do I have room in my budget" and questions like them, and it is the core read that feeds the room side of an advice answer (AI-14.4). It is the under-budget side of AI-10. AI-10 finds envelopes whose activity ran over the month's budget in most months. AI-13 finds envelopes whose activity ran steadily and clearly under it. It takes no argument and writes nothing (AI-1.4). The core computes every figure from the same Budget screen sheets and the same considered set as AI-10 (`compared_categories`), and the tool only formats them. The model never subtracts, compares, ranks or rounds (AI-1.1).

- **AI-13.1** **Window and history.** The window, N, the label and the short cases are AI-10.1, read from the same sheets. The two short lines say "room" where AI-10.1 says "habits":
  - N = 0: `Budget room: no complete month of history yet.`
  - N = 1: `Budget room: only 1 complete month of history (October 2026), so there is no pattern to report yet.`
  - N = 2 or 3: the window as AI-10.1, with B at most N.
- **AI-13.2** **Which categories are considered.** Exactly AI-10.2 (expense envelope, not hidden, not in a hidden group, effective kind `expense`, no goal) and AI-10.3 (a budgeted month is `budgeted > 0`, activity is `-spent` as the Budget screen prints it, B is the count of budgeted months, B at least 2). The room list and the over list are computed in one core call from one set of sheets, so they describe one snapshot.
- **AI-13.3** **Under months.** For a considered category, U is the number of its B budgeted months with `activity < budgeted`, strictly. A month with `activity == budgeted` is neither under nor over. O is the over count of AI-10.4.
- **AI-13.4** **Which categories are listed.** A category is listed under Room only when all six tests pass:
  1. B is at least 2 (AI-13.2).
  2. `2 * U > B`: strictly under in more than half of its budgeted months.
  3. `O = 0`: no budgeted month ran over.
  4. Activity is greater than 0 in every budgeted month. A month of zero or negative activity (nothing used, or refunds that exceed purchases) disqualifies the category.
  5. `averageActivity * 100 <= averageBudgeted * 75`, on the rounded averages of AI-13.5: activity is at most 75% of the budget, so the room is at least a quarter of it.
  6. `room > 0` and `room * 100 >= T`, where T is the sum of `averageBudgeted` over every considered category with B at least 2, listed or not: the room is at least 1% of the whole monthly budget. T is only compared. It is never printed.

  The constants are 75, 1 and the limit of 3 in AI-13.6. They live in one place in the core, and Swift never repeats them. Why each test exists:
  - Tests 2 and 5 keep ordinary month-to-month variation from being called a habit. Spending in an envelope moves around by a fifth or so from month to month, so a gap smaller than a quarter of the budget says nothing about how the user spends.
  - Tests 3 and 4 are the guard against lumpy and irregular spending. An average over 3 months cannot see a bill that comes twice a year. An envelope that has one big month (test 3) or a month with nothing in it (test 4) is a different shape from an envelope the user draws on every month, and "room" would be a guess about next month. Leaving it out is the cautious error. Telling a user to raid the envelope that holds the car insurance is the costly one.
  - Test 6 keeps a small budget from being listed for a few dollars. It is measured against the user's own total, so it needs no currency-specific amount.
- **AI-13.5** **The figure, and rounding.** `averageActivity` and `averageBudgeted` are the AI-10.5 figures: each rounded once to the minor unit, half away from zero, in integers. `room = averageBudgeted - averageActivity`, an integer subtraction of the two rounded averages, so the three printed figures agree to the cent. There is no further division, so no remainder has to be placed. Each rounded average is within half a minor unit of the true average, so a room figure is within one minor unit of the unrounded difference. The comparisons of AI-13.4 are integer cross-multiplications done with checked arithmetic (`i128` or `checked_mul`), and an overflow is an error and never a figure (AI-1.7). `available` is the Budget screen's own `available` for that envelope in the last window month, as the screen prints it (AI-7.2). It can be zero or negative. No test in AI-13.4 reads it. `Together` is the exact integer sum of the room figures of the shown lines, so it equals the sum of what is printed.
- **AI-13.6** **Ranking and limits.** Listed categories are ordered by `room`, largest first. Ties go to the larger `averageBudgeted`, then to the AI-3.6 name key, then to the category id. At most 3 are shown. When more than 3 qualify, `Showing the 3 largest of <k>.` follows the list and the first line's count is `<k>`. Two shown categories with the same name in different groups read `<name> in <group>` (AI-3.6). When 2 or more are shown, a `Together` line follows (AI-13.8).
- **AI-13.7** **What room means, and what it does not.**
  - Room is how far a category's activity ran below that month's own budget, on average over the window. It is a rate. It is not a balance, a surplus or a savings amount.
  - In envelope budgeting, budget that is not used stays in the envelope as available. It is not lost and it is not free. Room ignores carryover (AI-10.3), so it never says how much the envelope holds. The envelope's own `available` is printed beside it for that reason: what Move budget can take out of an envelope is what the envelope has available, not its monthly rate.
  - Moving it is a budget change, not a transaction (AI-7.3). No cash moves, no row is written, and no Spending, Expenses or Net Profit figure changes. Putting room into a savings or goal envelope sets it aside in the plan. The assistant never says that money was saved.
  - Room does not say the budget is wrong, that the envelope should be smaller, or that spending will stay at the average.
- **AI-13.8** **Output lines.** The model copies a lookup's first line exactly and the rest as returned (AI-1.2). Lines 5 and 6 are caveat lines (AI-11.7), returned only for a question with caveat intent. Without it the answer is lines 1 to 4. The words "spent" and "spending" never appear (AI-7.3). `<range>` is the AI-10.1 label and `<month>` is the last window month written as `October 2026`.
  1. `Budget room, <range>: <k> envelopes ran steadily under their monthly budget.` For k = 1: `Budget room, <range>: 1 envelope ran steadily under its monthly budget.`
  2. One line per shown category: `<name>: under in <U> of <B> months. Average activity <averageActivity> a month against <averageBudgeted> budgeted, <room> a month of room. Available at the end of <month>: <available>.`
  3. `Showing the 3 largest of <k>.` (only when k is more than 3)
  4. `Together, the <n> shown: <sum> a month of room.` (only when 2 or more are shown)
  5. `Activity and budgeted are the Budget screen's figures for each month. Room does not count carryover. Available is the Budget screen's figure at the end of <month>.` (caveat line)
  6. `Hidden envelopes, goal envelopes and months with no budget aren't included. An envelope is left out of this list when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets.` (caveat line)

  When no category is listed: line 1 is `Budget room, <range>: no envelope ran steadily under its monthly budget.`, followed by the first sentence of line 6 alone, `Hidden envelopes, goal envelopes and months with no budget aren't included.`, because "no category" is a claim about every category (AI-11.7, item 3). With caveat intent, lines 5 and 6 in full follow line 1 instead. When there are no considered categories: `No envelope we can compare has a monthly budget in <range>, so there is nothing to compare.` and nothing else, since that sentence is the whole finding. With caveat intent, line 6 follows. N = 0 and N = 1 are the single lines of AI-13.1 and carry no other line. Amounts are formatted as the Budget screen formats them (AI-1.5).
- **AI-13.9** **Worked examples (tests).** Today is 2026-11-22 and the budget began in 2026-01, so N = 3 and the window is August, September and October 2026. A 2-place currency, in cents in the data and dollars in the answers. Activity is `-spent`. Every category has an opening available of 0 on 2026-08-01.

  **Scenario R.** Each month in the order August, September, October:

  | Category | Budgeted | Activity |
  |---|---|---|
  | Fun Fund | 21731, 21731, 21731 | 8241, 9703, 10445 |
  | Coffee | 6000, 6000, 6000 | 2000, 2500, 3000 |
  | JIC Cash | 2123, 2123, 2123 | 1800, 1873, 1946 |
  | Groceries | 45000, 45000, 45000 | 44000, 47000, 41000 |
  | Rent | 150000, 150000, 150000 | 150000, 150000, 150000 |
  | Gas | 10000, 10000, 10000 | 10500, 4000, 4000 |
  | Insurance | 12000, 12000, 12000 | 0, 0, 9000 |
  | Parking | 400, 400, 400 | 100, 100, 100 |
  | Dining | 30000, 30000, 30000 | 45000, 38250, 40500 |

  T = 21731 + 6000 + 2123 + 45000 + 150000 + 10000 + 12000 + 400 + 30000 = 277254, so test 6 needs `room * 100 >= 277254`, which is room of at least 2773 (`$27.73`).

  1. **Listed.** Fun Fund: sum of activity 28389, `averageActivity = (2 * 28389 + 3) / 6 = 56781 / 6 = 9463` (remainder 3 dropped). Sum of budgeted 65193, `(2 * 65193 + 3) / 6 = 130389 / 6 = 21731`. `room = 21731 - 9463 = 12268`. U = 3 of 3, O = 0, activity above 0 in all months. Test 5: `9463 * 100 = 946300 <= 21731 * 75 = 1629825`. Test 6: `12268 * 100 = 1226800 >= 277254`. Available at the end of October: `65193 - 28389 = 36804`. Coffee: sum 7500, `(15000 + 3) / 6 = 2500`, budgeted 6000, `room = 3500`. Test 5: `250000 <= 450000`. Test 6: `350000 >= 277254`. Available `18000 - 7500 = 10500`. Order by room: Fun Fund 12268, Coffee 3500. Together `12268 + 3500 = 15768`. Answer (the tool's lines):
     - `Budget room, August to October 2026: 2 envelopes ran steadily under their monthly budget.`
     - `Fun Fund: under in 3 of 3 months. Average activity $94.63 a month against $217.31 budgeted, $122.68 a month of room. Available at the end of October 2026: $368.04.`
     - `Coffee: under in 3 of 3 months. Average activity $25.00 a month against $60.00 budgeted, $35.00 a month of room. Available at the end of October 2026: $105.00.`
     - `Together, the 2 shown: $157.68 a month of room.`
     - Nothing follows: the AI-13.8 lines 5 and 6 are caveat lines and appear only with caveat intent (AI-11.7).
  2. **Why each other category is out.** Each category below fails the test named. JIC Cash, Gas, Insurance and Parking fail only that test, so no other test is hiding them.
     - JIC Cash fails test 5. Sum 5619, `(11238 + 3) / 6 = 1873`, budgeted 2123, `room = 250` (`$2.50`). `1873 * 100 = 187300 > 2123 * 75 = 159225`. Under in all 3 months and still not room: the gap is 11.8% of the budget.
     - Groceries fails test 5. Average activity `(264000 + 3) / 6 = 44000`, `4400000 > 45000 * 75 = 3375000`. (It was also over in September, so it fails test 3.)
     - Rent fails test 2. U = 0 of 3 (equal is not under), room 0.
     - Gas fails test 3 only. Sum 18500, average `(37000 + 3) / 6 = 6167`, `room = 3833`. Test 5 holds (`616700 <= 750000`) and test 6 holds (`383300 >= 277254`), but August's 10500 is over 10000. One big month is excluded.
     - Insurance fails test 4 only. Sum 9000, average `(18000 + 3) / 6 = 3000`, `room = 9000`. Tests 2, 3, 5 and 6 hold (U = 3, O = 0). August and September have no activity: a bill paid once in a while.
     - Parking fails test 6 only. Sum 300, average `(600 + 3) / 6 = 100`, budgeted 400, `room = 300`. Test 5 holds (`10000 <= 30000`). `300 * 100 = 30000 < 277254`. A $3.00 room on a $4.00 budget is noise.
     - Dining ran over in all 3 months. It is on the over side (AI-10.10 example 1) and never under Room.
  3. **An equal month is not under.** Fun Fund budgeted 21731 each month with activity 21731, 8241, 9703. U = 2 of 3 (the first is equal), O = 0, so `2 * 2 = 4 > 3`. Sum 39675, `(79350 + 3) / 6 = 79353 / 6 = 13225`, room `21731 - 13225 = 8506`. Test 5: `1322500 <= 1629825`. Test 6 holds with the Scenario R total. Line: `Fun Fund: under in 2 of 3 months. Average activity $132.25 a month against $217.31 budgeted, $85.06 a month of room.` (with its Available figure after it).
  4. **One big month.** Fun Fund activity 3000, 3000, 23000 against 21731. October is over (23000 > 21731), so O = 1 and it is not listed, although the average `(2 * 29000 + 3) / 6 = 58003 / 6 = 9667` is far under the budget.
  5. **Negative activity.** Fun Fund activity 8241, -500, 10445. September's activity is not above 0, so it is not listed (test 4).
  6. **Exactly half under.** N = 2. Fun Fund activity 21731, 8241 against 21731. U = 1 of 2, and `2 * 1 = 2` is not more than 2, so it is not listed.
  7. **Rounding, half away from zero.** The budget began in 2026-09, so N = 2 and the label is `September to October 2026`. Only Fun Fund is considered, with activity 9704 and 10445. Sum 20149, `(2 * 20149 + 2) / 4 = 40300 / 4 = 10075` (20149 / 2 = 10074.5 rounds up). Budgeted sum 43462, `(86924 + 2) / 4 = 21731`. `room = 21731 - 10075 = 11656`. T = 21731, and `11656 * 100 >= 21731`. Lines: `Budget room, September to October 2026: 1 envelope ran steadily under its monthly budget.` and `Fun Fund: under in 2 of 2 months. Average activity $100.75 a month against $217.31 budgeted, $116.56 a month of room. Available at the end of October 2026: $233.13.` (opening available 0 on 2026-09-01, `43462 - 20149 = 23313`). No Together line for one category.
  8. **More than 3.** Four categories pass every test with rooms 12268, 3500 (budgeted 6000), 3500 (budgeted 5500) and 3000. Order: 12268, then the two 3500s, the larger budget (6000) first, then 3000, which is not shown. The first line reads `4 envelopes ...`, then `Showing the 3 largest of 4.`, then `Together, the 3 shown: $192.68 a month of room.` (12268 + 3500 + 3500 = 19268). Nothing names the fourth.
  9. **Nothing listed.** Only Groceries and Rent are considered. The answer is `Budget room, August to October 2026: no envelope ran steadily under its monthly budget.`, then `Hidden envelopes, goal envelopes and months with no budget aren't included.` (AI-11.7, item 3).
  10. **Nothing budgeted.** No considered category: `No envelope we can compare has a monthly budget in August to October 2026, so there is nothing to compare.` and nothing else.
  11. **Short history.** The budget began in 2026-10: `Budget room: only 1 complete month of history (October 2026), so there is no pattern to report yet.` It began in 2026-11: `Budget room: no complete month of history yet.`
  12. **Excluded envelopes.** The hidden, goal, `debt_principal` and income rows of AI-10.10 example 4 never appear and are not in T.
  13. **0-place currency (D83).** Yen, made-up. Fun Fund budgeted 3000000 (¥30,000) in each month with activity 1000000, 1200000, 800000. Sum 3000000, average `(6000000 + 3) / 6 = 1000000`. Room `3000000 - 1000000 = 2000000`. Test 5: `100000000 <= 225000000`. Available `9000000 - 3000000 = 6000000`. Line: `Fun Fund: under in 3 of 3 months. Average activity ¥10,000 a month against ¥30,000 budgeted, ¥20,000 a month of room. Available at the end of October 2026: ¥60,000.` No special case.
  14. **Overflow.** A sum that overflows is the AI-1.7 line and no list.
- **AI-13.10** **Decided (Ryan, 2026-12-05).** The thresholds of AI-13.4 are product choices, not finance facts, and Ryan kept the defaults as they are: 75% (test 5), 1% of the budget (test 6), the limit of 3 (AI-13.6), and the strict guards of tests 3 and 4. They stay named constants in one place. Changing one is a new decision, with a test row.

## AI-14 Advice answers

An advice question asks what to do with the budget: how to save more, where to cut back, what to change. A lookup asks for a figure or a list. Lookups are unchanged and keep AI-1.2. For an advice question the app reads the core, builds a block of facts, and puts it in the prompt ahead of the question. The model then writes a short plain answer from the block, in its own words. The model does not copy the block, and the user does not see it. The block's figures come from the core reads `budgetRoom` (AI-13) and `budgetHabits` (AI-10), and the model never computes anything (AI-1.1).

- **AI-14.1** **Definitions.**
  - **Lookup:** a question whose answer is a figure, a date range or a list that one tool returns. Its answer is that tool's lines, copied (AI-1.2).
  - **Advice question:** a question that asks what the user could do with their budget, or how they are doing against it, and that AI-14.2 recognizes. Its answer is written by the model from the block (AI-14.4 to AI-14.8).
  - **Out of scope:** investing, interest rates, retirement accounts, taxes, the market, a forecast, feelings about money, or anything else not read from the user's budget figures. It gets the AI-11.4 redirect. It is never an advice question.
- **AI-14.2** **Intent.** The classifier decides lookup or advice from the question's text alone and never reads the budget.
  - **Where it lives.** In the core, behind an FFI read such as `adviceIntent(question:)` that returns a yes or no, the same pattern as `periodGuard` (AI-6.17, PLAN section 6.1). The cue lists below are the spec of that function. The shell passes the question and attaches the block. A Windows or iOS shell then gets the same classification. **Code follow-up:** if the first version of the classifier ships in Swift (`AssistantIntent`), it is a pure function that copies the lists below exactly, and it moves into the core before the lists grow.
  - **Normalization.** As AI-6.17 does: fold case and accents, make curly apostrophes straight, split on every character that is neither a letter nor a digit, so `how's` is the two words `how s`, and compare whole words. A multi-word cue matches only consecutive words. English only (AI-6.5).
  - **Out-of-scope guard.** If the question holds any of these words or phrases, it is not an advice question, whatever else it holds: `invest`, `investing`, `invested`, `investment`, `investments`, `stock`, `stocks`, `etf`, `etfs`, `crypto`, `bitcoin`, `retire`, `retirement`, `401k`, `ira`, `roth`, `pension`, `tax`, `taxes`, `inflation`, `interest`, `credit score`, `emergency fund`. These are the domains AI-14.6 bans. A banned domain gets the redirect, not an answer that happens to use budget figures.
  - **App-question guard.** If the question holds any of these words, it is about using the app, not the budget, and it is not an advice question: `report`, `reports`, `file`, `files`, `export`, `import`, `backup`, `pdf`, `csv`, `screen`, `window`, `sidebar`. `transaction`, `transactions` and `split` are app words only in a how-do-I question, one that holds `how do i` or `how do we`, because budget questions use them too ("Looking at my transactions, where can I cut back?", "How should I split my paycheck to save more?"). "How do I save this report?" and "How do I cut a transaction in two?" are lookups, not requests to cut spending. The guard wins over AI-14.3's rule for mixed questions: a question that holds a guard word is a lookup even when it also holds an advice question.
  - **Advice, first way: a frame and a cue.** The question holds at least one frame and at least one cue.
    - **Frames:** `how can i`, `how could i`, `how do i`, `how should i`, `how can we`, `how do we`, `how would i`, `how to`, `how much can i`, `how much could i`, `ways to`, `way to`, `ideas to`, `tips to`, `ideas for`, `tips for`, `advice on`, `advice for`, `suggestions for`, `help me`, `help with`, `where can i`, `where could i`, `where do i`, `where should i`, `where can we`, `what can i`, `what could i`, `what should i`, `what do i`, `what would you`, `should i`, `can i`, `could i`, `i want to`, `i need to`, `i would like to`, `i d like to`, `any ideas`, `any tips`, `any suggestions`, `any advice`.
    - **Cues:** `save`, `saving`, `savings habits`, `saving habits`, `money habits`, `spending habits`, `budget habits`, `cut`, `cut back`, `cut down`, `trim`, `spend less`, `spending less`, `reduce my spending`, `reduce spending`, `reduce my expenses`, `lower my spending`, `lower my expenses`, `free up`, `find money`, `find extra money`, `find room`, `redirect`, `reallocate`, `improve my budget`, `improve my spending`, `improve my money`, `improve my finances`, `improve my habits`, `change in my budget`, `change about my budget`, `change my budget`, `adjust my budget`, `tighten my budget`, `budget better`, `manage my money better`, `manage my budget better`, `spend smarter`, `spend better`.
  - **Advice, second way: an assessment phrase** alone is enough: `how am i doing`, `how are we doing`, `how is my budget`, `how s my budget`, `how is my budget going`, `how are my finances`, `am i on track`, `am i doing ok`, `am i doing okay`, `am i doing well`.
  - **Everything else is a lookup.** This is the safe default: a lookup can only ever return a tool's own lines, so a missed advice question costs a plainer answer and never a wrong figure. A question the lists miss is added by adding a phrase here with a test row in AI-14.3, as AI-6.17 grows from the evaluation's failures.
- **AI-14.3** **Intent table (tests).** The expected kind for each question. Today's date does not matter.

  | Question | Kind | Why |
  |---|---|---|
  | How can I improve my saving habits? | advice | frame `how can i`, cue `saving` |
  | How do I save more? | advice | `how do i` + `save` |
  | How can I save more? | advice | `how can i` + `save` |
  | Where can I cut back? | advice | `where can i` + `cut back` |
  | Where can I find money to save? | advice | `where can i` + `save` |
  | What should I change in my budget? | advice | `what should i` + `change in my budget` |
  | Ways to spend less | advice | `ways to` + `spend less` |
  | Help me cut down on spending | advice | `help me` + `cut down` |
  | How much can I save each month? | advice | `how much can i` + `save` (the answer is room, never a forecast, AI-14.6) |
  | Should I cut back on dining? | advice | `should i` + `cut back` |
  | What can I do to improve my money habits? | advice | `what can i` + `money habits` |
  | I want to save more, any ideas? | advice | `i want to` + `save` |
  | Where can I free up some money? | advice | `where can i` + `free up` |
  | How can I budget better? | advice | `how can i` + `budget better` |
  | How am I doing with my budget? | advice | assessment phrase `how am i doing` |
  | How's my budget? | advice | assessment phrase `how s my budget` |
  | Am I on track? | advice | assessment phrase |
  | How much did I spend last month, and where can I cut back? | advice | frame and cue. The figure part is answered by a tool (AI-14.9, last sentence). |
  | Looking at my transactions, where can I cut back? | advice | `where can i` + `cut back`. `transactions` is an app word only after `how do i` or `how do we`. |
  | How should I split my paycheck to save more? | advice | `how should i` + `save`. `split` is an app word only after `how do i` or `how do we`. |
  | How can I save more, and which transactions were biggest? | advice | `how can i` + `save`. The figure part is answered by a tool (AI-14.9, last sentence). |
  | Which envelopes ran over budget lately? | lookup | no cue. `budgetHabits`. |
  | Which categories ran over budget lately? | lookup | no cue. `budgetHabits`. A person who says category is understood (AI-11.8). |
  | Am I overspending? | lookup | no cue. `budgetHabits`. |
  | Which envelopes ran under budget? | lookup | no cue. `budgetRoom`. |
  | How much did I spend last month? | lookup | no cue |
  | How much did I save last month? | lookup | cue `save`, but no frame. A figure question. |
  | Did I save money last month? | lookup | no frame |
  | Where is my money going? | lookup | no cue. `spendingByCategory`. |
  | What did I spend on Dining last month? | lookup | no cue |
  | How can I invest my money? | lookup | guard word `invest`. The redirect (AI-11.4). |
  | How can I save for retirement? | lookup | guard word `retirement`. The redirect. |
  | How can I save on taxes? | lookup | guard word `taxes`. The redirect. |
  | How can I pay off my debt faster? | lookup | no cue. The redirect. |
  | What can I do with my savings? | lookup | `savings` alone is not a cue. The redirect. |
  | Is my budget realistic? | lookup | no cue. No tool holds the answer, so the model says which figure is missing (AI-11.6). |
  | How do I save this report? | lookup | `how do i` + `save`, but `report` is an app word (AI-14.2 guard) |
  | How do I cut a transaction in two? | lookup | `how do i` + `cut`, but `transaction` is an app word in a how-do-I question (AI-14.2 guard) |
  | How do I split a transaction? | lookup | `how do i` + `split` and `transaction`, both app words here. No cue either. |

  **Ambiguous questions.** "How am I doing with my budget?" is advice, because the user wants an assessment of the same facts, and the answer states findings and no suggestion (AI-14.5, item 7). "Am I overspending?" and "Where is my money going?" are lookups: each asks for one list. A question that holds a lookup and an advice question gets the block and a tool call for the lookup part (AI-14.9, last sentence). A named category in an advice question ("Should I cut back on dining?") gets the block, and the model says nothing about Dining unless the block names it (AI-14.6).
- **AI-14.4** **The block.** When the classifier says advice, the app calls the core once for the room list and the over list from the same sheets (AI-13.2), formats them, and puts the block in the prompt, then a blank line, then the user's question unchanged. The block is not shown to the user. If the read overflows, the answer is the AI-1.7 line and the model is not called. If the read fails for another reason, the panel shows the app's own failure message (AI-1.7). The block's lines, in this order:
  1. `Figures from the budget`
  2. `Months: <range>, the last <N> complete months. Figures are averages a month over those months.` For N = 1: `Months: only 1 complete month of history (<month>), so there is no pattern to report yet.` and the block ends here. For N = 0: `Months: no complete month of history yet.` and the block ends here.
  3. When no category is considered: `No envelope we can compare has a monthly budget in <range>, so there is nothing to compare.` and the block ends here, unless `caveatIntent` is true (AI-11.7), when lines 7 to 9 follow.
  4. `Room:` then one line per shown category, each starting `- ` and then the AI-13.8 line 2 text, then `Showing the 3 largest of <k>.` when k is more than 3, then the AI-13.8 line 4 text. When none: the single line `Room: none.`
  5. `Over budget:` then one line per shown category, each starting `- ` and then the AI-10.9 line 2 text, then `Showing the 3 largest of <k>.` when k is more than 3, then the AI-10.9 line 4 suggestion text. When none: the single line `Over budget: none.` The nothing-over list of the largest categories (AI-10.8) is not in the block.
  6. When `Room: none.` or `Over budget: none.` appears and `caveatIntent` is false, the one line `Hidden envelopes, goal envelopes and months with no budget aren't included.` (the scope of an absence, AI-11.7 item 3). When `caveatIntent` is true, line 9 holds it and this line is not repeated.
  7. Only when `caveatIntent` is true (AI-11.7): the heading `How these are worked out and what is left out:`
  8. Only with line 7: `Activity and budgeted are the Budget screen's figures for each month. Room does not count carryover. Available is the Budget screen's figure at the end of <month>.`
  9. Only with line 7: `Hidden envelopes, goal envelopes and months with no budget aren't included. An envelope is left out of Room when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets.`

  Amounts are formatted by the app (AI-1.5). The block holds no figure that no core read returned, and the app writes no sentence of its own into it. The block is a tool result for AI-1.1 and AI-1.6.
- **AI-14.5** **What the model may write.** At most 4 plain sentences, from the block only:
  1. The name of any envelope the block lists, exactly as the block names it.
  2. Its figures exactly as the block prints them: average activity, budgeted, room or amount over, months under or over, Available, and Together.
  3. What the figures are, once: averages a month over the months the block names, from the Budget screen. The words are `activity`, `budgeted`, `room`, `ran under budget`, `ran over budget`. Never "spent" or "spending" for them (AI-7.3).
  4. That an envelope listed under Room has room, or ran under its budget.
  5. Only when the question asks what to do: that some of an envelope's room could go to a savings or goal envelope, or to another envelope, through Move budget. The form is "you could". Never "all of it".
  6. Only when the question asks what to do: for an envelope under Over budget, the AI-10.7 figure in its own words, "bringing <name> back to its monthly budget would free about <amount> a month".
  7. For an assessment question that does not ask what to do ("How am I doing with my budget?"): the findings of items 1 to 4 and the over list, and no suggestion.
  8. That the block holds no room and nothing over, or too little history, or no budget to compare (AI-14.8).
  9. When it states that there is no room or nothing over, the block's line `Hidden envelopes, goal envelopes and months with no budget aren't included.`, exactly, once (AI-11.7 item 3). It may also state the block's caveat lines in its own words when the block holds them, and adds nothing the lines do not say (AI-14.7).
- **AI-14.6** **What the model may never write.**
  - "You should", "you must", "you need to", "I recommend", "consider", "try to", "make sure", "it's a good idea", or any order such as "Move $122.68 to savings". "You could" is the one allowed form.
  - Any envelope name or figure that is not in the block. Any arithmetic on the block's figures: a sum other than the block's Together, a difference, a percentage, a yearly or any other multiple ("that's $1,472.16 a year"), a rounded figure, a new budget amount ("set it to $94.63"), or an amount to move that the block does not hold.
  - A promise or prediction: "you will save", "that would add up to", "next month you'll have", "this will let you reach". The only forward words allowed are "could" and the AI-10.7 "would free about" for an over-budget envelope, which is an average over the window and is not a promise.
  - Any suggestion to move more than an envelope's Available figure, or any amount from an envelope whose Available figure is zero or negative.
  - Calling unspent budget "free", "extra", "spare", "unused" or "leftover" money, or a "surplus" or "windfall". Saying a budget is "too high", "too low", "overbudgeted" or "padded". Saying the user "wastes" money or that a purchase was "unnecessary".
  - Saying that moving budget saved money, moved cash, or changed a Spending or Net Profit figure (AI-13.7).
  - A generic tip or rule of thumb (50/30/20, "pay yourself first", "automate your savings", "build an emergency fund", "cut subscriptions", "track your spending", "save 20% of income"). Any advice on investing, interest rates, savings accounts, debt payoff order, emergency fund size, retirement accounts or taxes.
  - A claim about a category the block does not name: that the user is or is not overspending on it, or that it has no room.
  - Praise, reassurance or filler: "good job", "you're doing great", "don't worry", "it's worth noting".
- **AI-14.7** **The caveat lines.** They are in the block only when the question has caveat intent (AI-11.7, AI-14.4 lines 7 to 9), so the model cannot state them when nothing asked. When they are there, the model states them in its own words and adds nothing the lines do not say. This is the one place the advice answer and the lookup answer differ on these lines: a lookup answer returns them verbatim (AI-10.9, AI-13.8), an advice answer paraphrases them. Before 2026-12-05 the block always held them and the model chose.
- **AI-14.8** **Nothing to say.** The honest answer is the finding, with no invented advice and no filler.
  - No room and nothing over: "The budget shows no envelope with steady room and none that ran over its budget in most months of <range>. Hidden envelopes, goal envelopes and months with no budget aren't included." Nothing follows.
  - No room, something over: say there is no steady room in <range>, then state the over-budget envelope and, when the question asks what to do, the AI-10.7 figure, then "Hidden envelopes, goal envelopes and months with no budget aren't included." (the scope of "no steady room").
  - Room, nothing over: state the room (AI-14.5), and nothing about overspending.
  - N = 1: "There is only 1 complete month of budget history (<month>), so there is no pattern to point to yet." N = 0: "There is no complete month of budget history yet." No budget: "No envelope we can compare has a monthly budget in <range>, so there is nothing to compare." Each is the whole answer.
- **AI-14.9** **Instruction sentences.** The instructions are the same for every question, and the block's presence is the only switch. They carry these sentences exactly, each pinned separately (AI-11.5):
  1. "When the question comes with a block headed Figures from the budget, that block is a tool result for this question. Do not call budgetHabits or budgetRoom for it, and do not copy its lines."
  2. "Answer from the block in at most four plain sentences. Name the envelopes it lists and give their figures exactly as the block prints them, with the block's words activity, budgeted and room and never spent or spending. Say once that the figures are averages a month over the months the block names."
  3. "Only when the question asks what to do, you may say that an envelope listed under Room could give some of its room to a savings or goal envelope, or to another envelope, through Move budget, and that an envelope listed under Over budget could be brought back to its budget. Use the words you could for this. Never write you should, you must, you need to, I recommend or consider."
  4. "Never suggest moving more than an envelope's Available figure, and never suggest moving money from an envelope whose Available figure is zero or negative."
  5. "In an answer built on the block, use only the envelope names and figures that are in it. Never add, subtract, multiply, annualize or round them, and never promise or predict what a change would save."
  6. "Never call unspent budget free, extra, spare or unused money, and never say a budget is too high or too low. Never give a generic tip, a rule of thumb, or advice on investing, interest rates, debt payoff, emergency funds or taxes."
  7. "When the block lists no room and nothing over budget, say that in one sentence, add the block's sentence about what is not included, and stop. When the block says there is too little history or no budget to compare, say that and stop."
  8. "If the block has lines under How these are worked out and what is left out, state them in your own words and add nothing they do not say. Otherwise say nothing about how the figures are worked out."
  9. "If the question also asks for a figure the block does not hold, call the tool for that figure and start that part of your answer with the tool's first line, copied exactly."

  Sentences 7 and 8 changed on 2026-12-05 (AI-11.7), and the Swift tests that pin them change with them. The sentences changed elsewhere are AI-1.2 (scoped to "When a tool answers the question"), AI-11.3, AI-11.4's tool sentence, AI-11.6 (the first sentence and the precedence sentence) and AI-12.7's routing sentences. AI-1.1a is unchanged. On 2026-12-21 the AI-14.9 sentence 3 and the nouns in AI-11.3, AI-11.4, AI-12.7 and AI-7.5 changed to envelope wording (AI-11.8), and the two sentences of AI-11.8 item 2 and item 3 were added. The instruction text is longer by these nine sentences, and the on-device model's context is small, so the implementer measures the instructions plus the block plus a long question against the model's limit and trims AI-11.6's wording before any sentence of AI-14.9 is dropped.
- **AI-14.10** **Prompt tests.** The real model cannot run in tests, so the fake plug-in seam checks what the model receives:
  - For each advice row of AI-14.3, the prompt holds the block (its first line is `Figures from the budget`), then a blank line, then the question unchanged. For each lookup row, the prompt holds no block.
  - Given Scenario R's data (AI-13.9), the block's lines equal the block printed in AI-14.11, character for character, and with caveat intent they equal that block followed by the caveat lines printed there.
  - The instruction text holds each sentence of AI-14.9 and of AI-1.2, AI-11.3, AI-11.4, AI-11.6 and AI-12.7 exactly, and the same text for a lookup and for an advice question.
  - The block for N = 1, N = 0, no budget, no room and nothing over, and over-only each equals the form in AI-14.4, with and without caveat intent. With `Room: none.` or `Over budget: none.` and no caveat intent, the scope line is present once.
  - For each row of AI-11.7's `caveatIntent` table, the block holds the caveat lines when the answer is yes and no caveat line when it is no.
  - A read that overflows shows the AI-1.7 line and the fake model is not called.
  - A lookup's tool output is passed through unchanged (AI-1.2), whatever lines the tool returned for this question: its AI-10.9 and AI-13.8 lines 5 and 6 only when the question has caveat intent, and never a caveat line the tool did not return.
  - The real-model evaluation (a separate run) scores an advice answer against AI-1.6 and AI-14.5 to AI-14.6: names and figures are a subset of the block's, at most 4 sentences, none of the banned phrases of AI-14.6, the AI-14.7 lines absent unless the question has caveat intent, and the scope sentence present on every absence claim (AI-11.7 item 3).
- **AI-14.11** **Worked examples (tests).** Scenario R (AI-13.9), today 2026-11-22.

  **The block** for Scenario R, exactly:

  ```
  Figures from the budget
  Months: August to October 2026, the last 3 complete months. Figures are averages a month over those months.
  Room:
  - Fun Fund: under in 3 of 3 months. Average activity $94.63 a month against $217.31 budgeted, $122.68 a month of room. Available at the end of October 2026: $368.04.
  - Coffee: under in 3 of 3 months. Average activity $25.00 a month against $60.00 budgeted, $35.00 a month of room. Available at the end of October 2026: $105.00.
  Together, the 2 shown: $157.68 a month of room.
  Over budget:
  - Dining: over in 3 of 3 months. Average activity $412.50 a month against $300.00 budgeted, $112.50 a month over.
  Bringing Dining back to its monthly budget would free about $112.50 a month (average of 3 budgeted months in August to October 2026).
  ```

  That is the default block, with no caveat lines and no scope line, because neither list is `none`. With caveat intent (for example "How do you work those out?") it ends with these three lines more:

  ```
  How these are worked out and what is left out:
  Activity and budgeted are the Budget screen's figures for each month. Room does not count carryover. Available is the Budget screen's figure at the end of October 2026.
  Hidden envelopes, goal envelopes and months with no budget aren't included. An envelope is left out of Room when any month ran over budget or had no activity, or when its room is under a quarter of its budget or under 1% of the total of the monthly budgets.
  ```

  Every figure agrees: `21731 - 9463 = 12268`, `6000 - 2500 = 3500`, `12268 + 3500 = 15768`, `41250 - 30000 = 11250` ($112.50), Dining's average from AI-10.10 example 1.

  1. **"How can I improve my saving habits?"** An answer Ryan accepts (4 sentences, every figure and name in the block, no caveat lines):

     > Fun Fund and Coffee ran under budget in each of the last 3 complete months: Fun Fund's activity averaged $94.63 a month against $217.31 budgeted, and Coffee's $25.00 against $60.00. That is $122.68 and $35.00 a month of room, $157.68 together. You could move some of that room to a savings or goal envelope through Move budget. Separately, Dining ran over its $300.00 budget in all 3 months, averaging $112.50 a month over.
  2. **"How am I doing with my budget?"** An assessment, so findings and no suggestion:

     > Fun Fund and Coffee ran under their budgets in each of the last 3 complete months, by $122.68 and $35.00 a month on average. Dining ran over its $300.00 budget in all 3 months, by $112.50 a month on average.
  3. **No room and nothing over.** Block: the Months line, `Room: none.`, `Over budget: none.` and the scope line `Hidden envelopes, goal envelopes and months with no budget aren't included.` Answer: "The budget shows no envelope with steady room and none that ran over its budget in most months of August to October 2026. Hidden envelopes, goal envelopes and months with no budget aren't included."
  4. **No room, something over,** "Where can I cut back?": the block holds `Room: none.`, the Dining lines and the scope line. Answer: "The budget shows no envelope with steady room in August to October 2026. Dining ran over its $300.00 budget in all 3 months, averaging $112.50 a month over, and bringing it back to its budget would free about $112.50 a month. Hidden envelopes, goal envelopes and months with no budget aren't included."
  5. **Short history.** N = 1: the block is `Figures from the budget` and `Months: only 1 complete month of history (October 2026), so there is no pattern to report yet.` Answer: "There is only 1 complete month of budget history (October 2026), so there is no pattern to point to yet."
  6. **A follow-up that asks for the caveats.** "How do you work those out?" has caveat intent, so the block carries the three caveat lines above. Answer, from the block's last two lines: "The figures are the Budget screen's activity and budgeted amounts for each month, averaged over August to October 2026. Carryover is not counted in room, and Available is the envelope's figure at the end of October 2026. Hidden envelopes, goal envelopes and months with no budget are left out, and so is any envelope that ran over budget or had no activity in a month, or whose room is under a quarter of its budget or under 1% of the total of the monthly budgets."
  7. **Answers that fail (the evaluation's negative cases), each with the rule it breaks.**
     - "You should move $122.68 to savings." Breaks AI-14.6: "you should", an order, and the whole room.
     - "That's $1,472.16 a year." Breaks AI-14.6: arithmetic that no core read returned (12268 x 12 = 147216).
     - "Fun Fund is overbudgeted." Breaks AI-14.6: a claim that the budget is wrong. The envelope may be saving for something.
     - "Fun Fund has $122.68 of free money to spend elsewhere." Breaks AI-14.6: "free", and room is a rate, not a balance (AI-13.7).
     - "Move $300.00 out of Coffee." Breaks AI-14.6: more than Coffee's Available of $105.00, and an amount not in the block.
     - "Set Fun Fund's budget to $94.63." Breaks AI-14.6: a new budget amount. Spending at exactly the average runs over in about half the months.
     - "You spent $94.63 a month on Fun Fund." Breaks AI-7.3: "spent" for a budget figure.
     - "Consider moving some of it." Breaks AI-14.6: "consider". "You could move some of it" is the form.
     - "Try the 50/30/20 rule." Breaks AI-14.6: a rule of thumb.
     - "Insurance has room too." Breaks AI-14.6: Insurance is not in the block.
- **AI-14.12** **Claims this framing must never make, and why.** These are the financial reasons behind AI-14.6, so a later edit does not undo them without knowing what it undoes.
  1. **Unspent budget is not free money.** In envelope budgeting it stays in the envelope as available, already assigned. Calling it free invites the user to spend it twice.
  2. **Under budget does not mean overbudgeted.** The user may be saving up in that envelope on purpose, for a bill or a purchase that has not come yet.
  3. **A 3-month average cannot see irregular bills.** AI-13.4 tests 3 and 4 remove the envelopes whose shape suggests one, and the answer says "average". It never says "always" or "usually".
  4. **Room is a rate and Available is a balance.** What Move budget can move is the balance. Quoting the rate as the amount to move can promise money the envelope does not hold.
  5. **A figure beyond the data is a forecast.** A yearly total, a "would add up to", or a new budget amount is a projection with no stated method, inputs or range. forecasting.md (FC-4, FC-5) is where projections and next-month budget suggestions live, with their method and band. This feature has none of that, so it makes no projection.
  6. **Moving budget is not saving.** It changes the plan. The cash stays where it is until the user moves it, and Net Profit and Spending do not change.
  7. **Moving all of the room leaves no margin.** The average is the middle, so spending runs above it in some months. "Some of it" is the sound word.
  8. **The user's priorities are unknown.** The assistant does not know their debts, emergency fund or goals, so "you should" claims knowledge it does not have. "You could" states an option read from the data.
- **AI-14.13** **Open questions for Ryan.** Each has a default, and the default stands until Ryan answers.
  1. **Thresholds (AI-13.4, AI-13.10).** Decided (Ryan, 2026-12-05): kept as they are, 75% and 1% and the strict "never over" and "activity every month" guards. Looser guards list more envelopes and risk naming an irregular bill.
  2. **"Spent" in conversation (AI-7.3).** The default keeps the ban, so the answer says "activity" and "ran under budget". Budget activity can differ from the Net Profit Spending figure (CLS-9), and "spent" would let the two be confused. Relax it only if Ryan accepts that.
  3. **Lookup answers and the caveat lines.** Decided (Ryan, 2026-12-05): lookups drop them too, unless the user asks (AI-11.7). Still open: the one-line report labels (`This is the Expenses line of the Net Profit report. Debt paydown and savings are not included.`, AI-2.2, AI-4.1, AI-12.6) are kept, because they are the figure's definition and the word "Spending" is reserved for it (AI-2.4). Say if those should go too. Fred's recommendation: keep them.
  4. **Where the classifier lives.** The default is the core (AI-14.2). Swift first is allowed as an interim only.
  5. **Available beside room.** The default prints each envelope's Available at the end of the window, so the answer can say what Move budget can actually move. Dropping it makes the move sentence unsafe, so the default is to keep it.
  6. **Savings actually made.** The block holds budget figures only. What the user has actually saved (the Savings line of Net Profit, AI-9) is not in it, so the assistant cannot say how their saving is going. That would be a new fact in the block and a new section.

## AI-15 Direct answers

Some questions have one right tool, and the on-device model can fail to pick it. For those, the core picks the tool, the app runs it, and the answer is the tool's text, character for character, with no model. That satisfies AI-1.2: the tool's first line is the answer. A routed answer calls a tool for this question (AI-1.1a) and writes nothing (AI-1.4).

### AI-15.1 The router

- **Where it lives.** In the core, `Session.assistantRoute(question:today:)` (and `assistantRouteFor(question:today:names:)` for a budget given by its names, such as the app's stub), a sibling of `adviceIntent` and `periodGuard`. It reads the question's words and the budget's envelope, group, account and payee names, never a figure. It returns `unrouted`, or a route with the matched name and the period words. A time word of AI-6.17 is not an understood word, so such a question is unrouted and reaches the model, whose tools are period guarded.
- **Unrouted goes to the model**, as before. Unrouted is the safe default.
- **Normalization.** As AI-14.2. A multi-word cue matches consecutive words. Longer cues are matched first, and a matched word is used once.
- **Names.** Envelope, group, account and payee names are matched first, by the AI-3.6 key, and their words are not read as cues. A name made only of the common words below counts as a name only when `envelope`, `group` or `account` is beside it. A name holding `bill`, `bills`, `goal` or `goals` is read as ordinary words, so those words count as cues, when the question has no envelope cue and either has no spending cue or has a bill time word (`due`, `upcoming`, `coming`, `next`, `soon`). So "Which bills do I need to pay soon?" is the bills route even with a group called Bills.
- **Never routed:** a question with advice intent (AI-14.2) or caveat intent (AI-11.7), a question holding an AI-14.2 out-of-scope word outside a name, a question naming a payee that is not also an envelope, group or account, and a question naming two or more different envelopes, groups or accounts (`afford` excepted).
- **Every word must be understood** (every route except `afford`). After names, cues and one period are taken out, every remaining word is one of the common words or one of that route's extra words. Any other word leaves the question unrouted. This stops a route from dropping "except", "at", "average", "why" or "next week" and answering a different question.
  - **Common words:** `a`, `all`, `am`, `an`, `and`, `any`, `anything`, `are`, `be`, `been`, `budget`, `by`, `can`, `category`, `categories`, `did`, `do`, `does`, `envelope`, `envelopes`, `for`, `group`, `has`, `have`, `how`, `hows`, `i`, `in`, `is`, `it`, `m`, `many`, `me`, `money`, `much`, `my`, `of`, `on`, `our`, `please`, `re`, `s`, `show`, `so`, `still`, `tell`, `that`, `the`, `there`, `to`, `total`, `us`, `ve`, `was`, `we`, `what`, `whats`, `which`, `yet`.
  - **Now words** (today, the current month): `now`, `right now`, `currently`, `current`, `today`, `at the moment`, `at this moment`, `at this time`, `as of today`, `as of now`. The spending route takes none of `today` or `as of today` as a now word: "spent today" is one day's spending, so `today` is its period and `resolvePeriod` reads it as that day. `resolvePeriod` does not read `as of today`, so a spending question with those words is unrouted.
  - **Period words:** the AI-6 words, taken as one unbroken run and resolved by `resolvePeriod`. Two separate runs, or a run it refuses, leave the question unrouted.
- **One route.** A question with cues for two routes is unrouted. The one exception: a To Budget cue beats `how much money do i have`. The To Budget route takes no name. A To Budget cue beside an envelope, group or account name leaves the question unrouted, whether or not another route's cue is there: "How much is in Groceries and what's left to budget?" and "Am I overbudgeted on Groceries?" are both unrouted. `free money`, `spare money` and `extra money` are the exception: beside an envelope or group they are envelope cues.
- **A name that is both** an envelope or group and an account leaves the question unrouted: the router can't tell which one is meant.

### AI-15.2 Routes

"Name" means exactly one envelope or group, unless it says account. "We" forms of an `i` cue (`do we have`) count the same.

| Route | Cues | Name | Period | Extra words | Tool |
|---|---|---|---|---|---|
| afford | `afford` | optional | now or this month only | any (AI-15.6) | `toBudget`, and `budget` |
| spending | `spend`, `spent`, `spending`, `cost`, `costs`, `pay`, `paid` | required | any one | `from` | `categorySpending` |
| envelope | `left`, `available`, `remaining`, `budgeted`, `budget for`, `balance`, `how much is in`, `how much do i have in`, `what s in`, the overspent cues, the To Budget cues `free money`, `spare money`, `extra money` | required | one month, default current | none | `budget` |
| To Budget | `to budget`, `to be budgeted`, `left to budget`, `available to budget`, `ready to assign`, `to assign`, `to be assigned`, `left to assign`, `can i assign`, `can i budget`, `unassigned`, `not assigned`, `not yet assigned`, `haven t assigned`, `havent assigned`, `unallocated`, `unbudgeted`, `not budgeted`, `not in an envelope`, `not in any envelope`, `isn t in an envelope`, `free money`, `spare money`, `extra money`, `overbudgeted` | none | one month, default current | `left`, `ready`, `available` | `toBudget` |
| overspent | `overspent`, `over budget`, `in the red`, `overspending` (only with a month or a now word) | none | one month, default current | `where` | `overspent` |
| upcoming bills | `bill` or `bills` with any of `due`, `upcoming`, `coming`, `next`, `soon` | ignored | none | `when`, `up`, `need`, `pay` | `upcomingBills` |
| goals | `goal`, `goals` | ignored | none | `progress`, `toward`, `towards`, `close`, `reaching`, `doing`, `savings` | `goals` |
| net worth | `net worth`, `balance sheet`, `assets`, `liabilities`, `how much do i owe`, `what do i owe` | none | a day, default today (`resolveBalanceSheetDate`) | none | `balanceSheet` |
| balances | `balance`, `balances`, `how much money do i have`; or an account name with `how much`, `what s in`, `left`, `available` or `owe` | account, optional | now only | `account`, `accounts`, `checking`, `savings`, `card`, `credit`, `cash`, `bank` | `accounts` |

- **The spending route answers only what has already been spent or paid.** It needs `spent`, `spending` or `paid`, or `did` with `spend`, `cost`, `costs` or `pay`. A question holding `can`, `to spend`, `to pay`, `to be spent` or `to be paid` asks what may be spent or is still owed, and is unrouted: "How much can I spend on Groceries?", "How much do I have to spend on Groceries?" and "How much do I still have to pay for rent?" never get the amount already spent.
- A spending question with no name is unrouted. So is a bare `overspending` ("Am I overspending?"), which stays with `budgetHabits` (AI-10).
- `lately`, `most months`, `usually`, `ran`, `keep` and the like are not understood words, so habit questions stay unrouted and reach `budgetHabits` through the model.
- "Free", "spare" and "extra" money with no name means the person's own money that has no envelope, which is To Budget. With a name it is the envelope route, whose lines say budgeted, activity and available. Mo Nee never calls unspent envelope budget free, extra, spare or unused (AI-14.6, unchanged).
- "How much money do I have" goes to `accounts`. The balance sheet's Total assets includes things like a house or a retirement account, which is not what the words ask. To Budget is not the money the person has (TB-6.3). The account list prints no total, and none is added.
- Bare `worth` is not a cue ("How much is my car worth?").

### AI-15.3 `toBudget`

Argument `period`. The figures are the core's `BudgetMonth.toBudget`, `toBudgetTone` and `forNextMonth` for the month. `<Month YYYY>` is the sheet's own month.

1. `To Budget, <Month YYYY>: <amount>`, or, when `toBudgetTone` is `overspent`, `Overbudgeted, <Month YYYY>: <amount>`.
2. Under `To Budget`: `To Budget is money that's come into your budget but isn't in an envelope yet.` Under `Overbudgeted`: `The budget stays Overbudgeted until you move budget from an envelope to cover it.`
3. `Held for next month: <amount>` (only when `forNextMonth` is above 0)
4. The CLS-12.20 notice, `oldScaleNotice`, as the core words it (only when the core returns one). The figure can be off by a factor of 100 while it stands.

- **Sign.** The amount is printed signed under both labels, as the card and Actual print it (`ToBudgetAmount.tsx:59`, TB-1.1): `Overbudgeted, November 2026: -$50.00`. The label follows the core's tone, so the yen rounding of CLS-12.18 matches the card.
- **More than one month:** `Ask about one month at a time, such as this month or October 2026.`
- **A month outside `firstMonth` to `lastMonth`:** `There are no budget figures for <Month YYYY>.` The core clamps such a read to another month, and that month's figure is never shown in its place.
- **Tracking budget:** `This is a tracking budget, so it has no To Budget figure.` and nothing else.

### AI-15.4 `overspent`

Argument `period`. Listed envelopes are the `EnvelopeRow`s with `tone == overspent` (CLS-12.18 rule 7), in an expense group, with neither the envelope nor its group hidden, in Budget screen order. Goal envelopes are included. The app does not compare amounts itself.

1. `Overspent envelopes, <Month YYYY>:`
2. `<name>: available <amount>`, one line each. Every one is listed. Two with the same name key read `<name> in <group>`. No total.

When none: `No envelope is overspent in <Month YYYY>.` then `Hidden envelopes aren't included.` The second line is the scope of the claim (AI-11.7 item 3). It names hidden envelopes only, because goals and envelopes with no budget are included here.

The one-month and out-of-range lines of AI-15.3 apply, here and to the `budget` tool, routed or not. In a tracking budget the only line is `This is a tracking budget, so overspent envelopes aren't listed.`

### AI-15.5 `upcomingBills`

No argument. The occurrences are `upcoming(days: 30, today:)`, keeping only bills whose direction is Out (`flow == out`, BL-6 rule 3) and leaving out paid and completed rows (as BL-1 rule 3, but every occurrence stays). In and Move bills are never listed. The order is the core's.

1. `Unpaid bills due by <Month D, YYYY>:` (today plus 30 days)
2. `<Mon D>: <name>, <amount>`, with `, missed` at the end when the status is missed. A date outside today's year reads `<Mon D, YYYY>`.

- `<name>` is the bill's name, then its payee's name, then `Bill` (BL-1).
- `<amount>` is the bill's own amount as a magnitude with its currency symbol: `$1,200.00`, `about $90.00`, or `$80.00 to $110.00` (the words of `BillWords.amount`). The range comes from the bill (`bills(today:)`, joined on `billId`). Where the bill has no editable draft, use `scheduledAmount`, prefixed `about` unless its kind is exact, and `amount not set` when there is none.
- No total. No core sum exists, and estimates and ranges cannot be added honestly.
- When none: `No unpaid bills are due by <Month D, YYYY>.`
- "Due by" is true of missed bills too, so the heading does not say "in the next 30 days".
- The core decides the direction (BL-6 rule 3). The shell never reads it from the amount's sign or from `isIncome`, which is false for a Move bill too.
- A card payment, loan payment or move to savings is Out and is listed, whichever side it was saved from. The heading calls it a bill and never spending.
- Worked example (cents; today 2026-11-22, every date unpaid and inside 30 days, Checking and Visa on-budget, Brokerage and Car Loan off-budget):

  | Bill | Saved as | Direction | Line |
  |---|---|---|---|
  | Rent | Checking -120000 exact, Dec 1 | Out | `Dec 1: Rent, $1,200.00` |
  | Visa payment | Visa +41200 exact, payee transfer:Checking, Dec 5 | Out | `Dec 5: Visa payment, $412.00` |
  | Paycheck | Checking +250000 exact, Dec 4 | In | not listed |
  | Drawdown | Checking +100000, payee transfer:Brokerage, no category, Dec 8 | Move | not listed |
  | Market value | Brokerage +50000, not a transfer, Dec 9 | Move | not listed |
  | Loan interest | Car Loan -800, not a transfer, Dec 10 | Move | not listed |

### AI-15.6 `afford`

Mo Nee never says yes or no. The price and the thing named are not read, and no figure is compared with them or subtracted from them. The answer is, in order:

1. When exactly one envelope or group is named, the `budget` tool's lines for it, current month. With two or more, the question is unrouted.
2. The `toBudget` lines, current month.
3. `Those are this month's figures from your budget, and whether to buy it is your call.` (the content writer's wording, 2026-12-24)

The two figures are never added. A question with another period, `next`, or a time word of AI-6.17 is unrouted. In a tracking budget, part 2 is the tracking line of AI-15.3.

The last sentence may be reworded by the content writer, and this spec then changes with it. It must never say or imply: that the person can or cannot afford it, that there is or is not enough, that money is safe or free to spend, that a figure is cash in an account, that moving budget would make it affordable, or anything about a future month.

### AI-15.7 What stays with the model

Advice and caveat questions (with the block, as before), out-of-scope questions (the AI-11.4 redirect), habit and room questions, spending, income and Net Profit questions with no name, breakdowns, tax buckets, saved reports, cash flow, follow-ups such as "and last month?", and everything else unrouted.

`toBudget`, `overspent` and `upcomingBills` are also model tools, for wordings the router misses. No instruction sentence changes. Descriptions: `toBudget` "To Budget, or Overbudgeted, for one month.", `overspent` "Envelopes with a negative available in one month.", `upcomingBills` "Unpaid bills due in the next 30 days." `toBudget` and `overspent` take `period` and are period guarded (AI-6.17).

A routed exchange is not part of the model's conversation, so a follow-up to one reaches the model without it. The model still calls a tool for its figures (AI-1.1a).

### AI-15.8 Repeated answers

When the model's finished answer equals the previous answer shown, the question differs from the previous question (after AI-14.2 normalization), **the model called no tool for this question other than `whatMoNeeAnswers`, and no figures block was attached**, the app shows `I couldn't tell what you were asking. ` followed by the AI-11.4 redirect in its place. Two different questions can rightly get the same figures from a tool, so an answer built on a tool or the block is never replaced.

### AI-15.9 Amounts and errors

Amounts are formatted by the app (AI-1.5). A read that overflows is the AI-1.7 line and nothing else.

### AI-15.10 Worked examples (tests)

Today is 2026-11-22, a 2-place currency, cents in the data.

1. **To Budget.** `toBudget` 42500, held 0: `To Budget, November 2026: $425.00`, then the meaning line.
2. **Held.** `toBudget` 32500, `forNextMonth` 10000: `To Budget, November 2026: $325.00`, the meaning line, `Held for next month: $100.00`.
3. **Overbudgeted.** `toBudget` -5000: `Overbudgeted, November 2026: -$50.00`, then `The budget stays Overbudgeted until you move budget from an envelope to cover it.`
4. **Zero.** `To Budget, November 2026: $0.00`, then the meaning line.
5. **Overspent.** Available: Dining out -3500, Gas -1200, Groceries 0, hidden Hobbies -900, open goal Vacation -2000. Screen order Dining out, Gas, Groceries, Hobbies, Vacation: `Overspent envelopes, November 2026:`, `Dining out: available -$35.00`, `Gas: available -$12.00`, `Vacation: available -$20.00`. With only Hobbies negative: `No envelope is overspent in November 2026.`, `Hidden envelopes aren't included.`
6. **Bills.** 30 days ends 2026-12-22. Phone -9000 about, Nov 18, missed. Rent -120000 exact, Dec 1. Electric -8000 to -11000, Dec 10. Paycheck +250000, Dec 4. Insurance Dec 28. Lines: `Unpaid bills due by December 22, 2026:`, `Nov 18: Phone, about $90.00, missed`, `Dec 1: Rent, $1,200.00`, `Dec 10: Electric, $80.00 to $110.00`.
7. **Afford.** "Can I afford a $400 bike from Fun Money?", Fun Money budgeted 10000, `spent` -2500, available 7500, To Budget 42500: `Budgeted for Fun Money, November 2026: $100.00`, `Budget screen figures for November 2026: activity $25.00, available $75.00.`, `To Budget, November 2026: $425.00`, the meaning line, the AI-15.6 sentence. No "$400.00", no $500.00 sum, no yes or no.

### AI-15.11 Route table (tests)

The names in this budget are envelopes Groceries, Dining out, Fun Money, a group Bills, an account Everyday Checking and a payee Costco.

| Question | Route |
|---|---|
| how much money is to be budgeted at this moment | To Budget, current month |
| the free money that is unassigned. how much is there | To Budget, current month |
| What's ready to assign? / How much is left to budget? / Do I have any unallocated money? | To Budget |
| How much was unassigned in October? | To Budget, October 2026 |
| What's overspent? / Am I over budget this month? / Am I overspending right now? | overspent, current month |
| Am I overspending? / Which envelopes ran over budget lately? | unrouted |
| Is Dining out overspent? / How much is left in Groceries? / Any extra money in Dining out? | envelope |
| How much did I spend on Groceries last month? | spending, Groceries, "last month" |
| What did I spend on bills last month? | spending, group Bills |
| How much did I spend at Costco on Groceries? | unrouted (payee) |
| How much did I spend on everything except Groceries? | unrouted (`except`) |
| Am I overbudgeted on Groceries? / How much is unassigned in Everyday Checking? | unrouted (To Budget beside a name) |
| How much can I spend on Groceries? / How much do I have to spend on Groceries? / How much do I still have to pay for Groceries? | unrouted (not yet spent) |
| What bills are coming up? | upcoming bills |
| What bills are due next month? | unrouted (period) |
| How are my goals doing? | goals |
| What's my net worth? / How much do I owe? | net worth |
| How much money do I have? / What's in Everyday Checking? | balances |
| Can I afford a new TV? | afford |
| Can I afford to retire? / Can I afford it next month? | unrouted |
| Assign my unassigned money to Groceries | unrouted (`assign`) |
| Why is To Budget negative? | unrouted (`why`) |
| Where can I find extra money? | unrouted (advice) |

### AI-15.12 Open for Ryan

The bills window is 30 days (the Bills tray shows 7 and the timeline 60). It is a product choice, not a finance fact, and 30 stands until Ryan says otherwise.
