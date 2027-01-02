# Fiscal year (FY)

Status: decided, 2027-01-02. Not built. Owner: Fred. Ryan decided that the fiscal year belongs to the budget, not to the app or the computer, and FY-9 lists his other decisions. Nothing is open. Builds on statements.md (ST-n), report-cards.md (RC-n), tax-buckets.md (TAX-n), forecasting.md (FC-n), import-export.md (EXP-n) and snapshot.md (SNAP-n).

This file extends ST-13 and wins where the two differ. ST-13's year and quarter arithmetic and its titles stand. What changes is where the setting is kept (FY-2), what an open report does when it changes (FY-6.2), the key for packet notes (FY-6.4) and one comparison (FY-8.2).

Amounts are integer cents. A fiscal year only chooses dates, so nothing here divides or rounds. Examples are made up. `lc/` is `reference/actual/packages/loot-core/src/` and `dc/` is `reference/actual/packages/desktop-client/src/`, at the pinned `v26.12.0` (`50f3cd0`).

## FY-1 Definitions

| Term | Meaning |
|---|---|
| Start month | The month a budget's fiscal year begins in, 1 to 12. 1 is January, which is the calendar year. |
| Fiscal year | 12 whole months, from the 1st of the start month to the last day of the 12th month. |
| End year | The calendar year the fiscal year's last day is in. With a January start it is the year itself. |
| Fiscal quarter | Three whole months, counted from the start month. |
| Tax year | TAX-1: the calendar year. It is never the fiscal year, whatever the start month. |

**What exists today.** One setting for the whole app: `dates.fiscalYearStart`, read by `DatePreferences.fiscalYearStart` (`apps/macos/Packages/VeritasKit/Sources/VeritasKit/AppPreferences.swift:315`, `:393`). Every budget on the computer shares it, and no file or export has it (`docs/export-audit.md` 5.10, 12.4).

**What Actual has.** Nothing. A search of the pinned source finds no fiscal year, no financial year and no start month for a year.

- Its synced preferences are listed at `lc/types/prefs.ts:19-76`. The only calendar choice is `firstDayOfWeekIdx` (`:22`).
- `budget.startMonth` (`lc/types/prefs.ts:104`) is the month the budget screen opens on, kept on one device. It isn't a year start.
- Its years always begin in January: `getYearStart` returns `-01` and `getYearEnd` returns `-12` (`lc/shared/months.ts:444-450`). Its quarters are calendar quarters (`:452-464`).

So the fiscal year is a Veritas-only fact, and any figure Actual defines stays on the calendar year (FY-3.2).

## FY-2 The setting

- **FY-2.1 One start month for each budget.** It is kept in the budget. Two budgets on one computer can differ, and a copy, a backup or a move to another computer takes it along.
- **FY-2.2 Storage.** One row in `settings` with the key `fiscal_year_start` and the value `2` to `12`. In an Actual file it is the same row in `veritas_meta`, as `entity_name` is (ST-3).
- **FY-2.3 January is no row.** Choosing January removes the row. A budget that never had the setting and one set back to January are the same budget.
- **FY-2.4 A value that isn't `2` to `12`** (`13`, `7.5`, `July`, blank) reads as January. The budget still opens, nothing rewrites the row until the person chooses a month, and the integrity report names it. `1` also reads as January and isn't reported.
- **FY-2.5 Defaults.** January for a new budget and for every import that carries no setting. Veritas doesn't guess from the dates, the currency or the computer's region, and a new budget doesn't copy another budget's choice.
- **FY-2.6 Changing it is one undo step,** as currency is. A read-only budget can't change it.
- **FY-2.7 The core decides the dates.** The core reads the start month from the budget and returns each year's and quarter's first day, last day and title. No screen passes a start month in or works one out.
- **FY-2.8 The old app setting is dropped, not carried.** Veritas is pre-alpha and has no upgrade path for its own settings (Ryan, FY-9). Every existing budget starts at January and the person sets it once in each budget that needs it.

## FY-3 What follows the fiscal year

The rule: **a period we define for reading your own books follows the budget. A period someone else defines, or a repeat with its own date, doesn't.**

### FY-3.1 Follows the budget's fiscal year

| Thing | What changes | Why |
|---|---|---|
| Net profit and the standard reports | The Year range | ST-13.1. It is the person's reporting year |
| Money flow | Year and Quarter | The same |
| Income statement, Owner's equity, Cash flow | Year and Quarter | A statement covers an accounting period, and this setting says what that period is |
| Opening equity on a yearly statement | It is net worth on the day before the fiscal year starts (ST-4) | It follows from the range |
| Statement packets and their notes | One packet for each fiscal year | ST-3.2, with the key in FY-6.4 |
| Veritas's own report cards | "This year so far", "A past year" and what they compare with | RC-1.2, RC-1.3 |
| The register's "This year" dates | FY-3.5 | "This year" means one thing in one budget (Ryan, FY-9) |
| What a connected AI app is told | FY-3.6 | It can answer "this year" the way the budget does (Ryan, FY-9) |
| A yearly budget view or year total, if one is added | Its 12 months | Budgeted amounts stay monthly. Only the columns and their total follow |

### FY-3.2 Stays on the calendar year

| Thing | Why |
|---|---|
| Tax summary, tax buckets, both CSVs and the PDF | TAX-1. FY-3.4 gives the reason and the source |
| Wrapped, its archive and its prior-year change | Always January 1 to December 31 (FC-8, ST-13.1, PLAN R-WRAP-1). It is a December story about a calendar year |
| Imported Actual cards and custom reports: Year to date, Last year, Prior year to date, Current quarter, Previous quarter and the Yearly and Quarterly intervals | Actual's behavior is the spec: `dc/components/reports/getLiveRange.ts:19-55`, `dc/components/reports/reportRanges.ts:337-369`. The same card must show the same number in both apps. This includes custom reports made in Veritas, because they are kept in Actual's format |
| Formula cards, `YEAR()` and filters such as "date is 2026" | Actual's: `lc/server/transactions/transaction-rules.ts:640` |
| `#template` lines, and copying a budget amount through the end of the year | Actual's: `lc/server/budget/actions.ts:748` uses December |

### FY-3.3 Has no year to move

| Thing | Why |
|---|---|
| Balance sheet, net worth | A point in time (ST-2). Only the key for its notes depends on the year (FY-6.4) |
| The monthly budget, To Budget, rollover | By month. No budget figure changes with the setting |
| Goals | A goal has an amount and may have a target date (DEBT-8). It has no yearly target. The date, the monthly suggestion and the pace (FC-6) count months. If a yearly target is ever added, it follows the fiscal year and needs its own section here first |
| Forecast, what-ifs | They run forward by month from today (FC-3, FC-4). Seasonal history compares a month with the same month a year before, in any fiscal year |
| Bills, paychecks, asset value reminders | "Yearly" repeats from its own date |
| Interest and APY | A rate "a year" is a length of time, not a period on a calendar |
| Budget birthday | From the first transaction (CEL-2) |
| "Last 12 months", "6 months", single months and custom ranges | They name their own months |
| Dates written without their year ("Nov 9") | The year is left off when it is the current calendar year |

### FY-3.4 Why tax doesn't follow

- The IRS has two ordinary tax years. A calendar year is "12 consecutive months beginning on January 1st and ending on December 31st". A fiscal year is "12 consecutive months ending on the last day of any month except December 31st" [S1].
- A person "must adopt the calendar year" if they keep no books or have no annual accounting period, among other cases [S1].
- Someone who filed their first return on the calendar year and later becomes a sole proprietor "must continue to use the calendar year" unless the IRS approves a change [S1].
- So choosing a fiscal year in Veritas doesn't change anyone's tax year, and no copy may suggest it does.

**Known limit.** A taxpayer with a real fiscal tax year has no tax summary for it. Nor does anyone whose country's tax year isn't the calendar year: the UK's runs "from 6 April 2026 to 5 April 2027" [S4]. The Income statement with a Custom range gives whole months, without the buckets.

### FY-3.5 The register's "This year"

- It runs from the first day of the fiscal year that holds today, through today. It covers the list and the graph, as it does now. Today it always starts on January 1 (`AccountRegisterScreen.swift:1001`).
- With a January start it reads "This year". With any other it reads "This fiscal year".
- It is remembered as a choice, not as two dates. When the start month changes while it is chosen, by any route in FY-6.2, its dates move and it stays chosen. Today the picker finds the choice by comparing dates, so a changed start would leave it on "All dates" over a list that is still filtered.
- The other choices don't change.

### FY-3.6 What a connected AI app is told

- The snapshot header (SNAP-0.7) carries `fiscalYearStartMonth`, a number from 1 to 12. It is always there, so 1 says January and nothing has to be guessed. A value FY-2.4 rejects is sent as 1.
- When it isn't 1, the snapshot prints X-18 (SNAP-8), which names the current fiscal year and its months.
- From the bridge, `net_profit` and `transactions` carry X-18 in `notices` (SNAP-0.10.1), because those are the answers someone adds up into a year. A `transactions` answer whose list is left out keeps carrying X-13 alone (SNAP-0.10.5).
- It is a month and not money, so rounding, percentages only and the leave-outs don't change it.
- It adds no figure and no yearly total. SNAP-5 stays at 6 months.

## FY-4 Allowed values

- **FY-4.1 A month, never a day.** A fiscal year starts on the 1st. Three reasons:
  - The budget is monthly. A year starting on the 15th would cut an envelope's month in two, and half of a budgeted amount isn't a figure anyone recorded.
  - Year and quarter reports are made of whole months, so the months add up to the year with no remainder.
  - An IRS fiscal year ends on the last day of a month [S1], so it starts on the 1st.
- **FY-4.2 What that leaves out.** A 52-53-week year, which the IRS allows [S1], and a year that starts mid-month, such as the UK tax year [S4]. Both are known limits.
- **FY-4.3 Always 12 months.** There is no short year (FY-6.1).

## FY-5 What a year is called

- **FY-5.1 By its end year.** When the start isn't January the title is "FY 2027", with a space. "FY 2027" with a July start is July 1, 2026 to June 30, 2027. Quarters are "Q1 FY 2027". A January start keeps "2027" and "Q1 2027". This is ST-13, unchanged.
- **FY-5.2 Why the end year.** It is the US government's convention: its year runs October 1 to September 30 [S3], and each one "is identified by the calendar year in which it ends" [S5].
- **FY-5.3 Why not "2026–27".** It is clear for a year but clumsy for a quarter ("Q1 2026–27"), and it puts two years where a list or a chart has room for one. Veritas uses one form everywhere.
- **FY-5.4 Show the months too.** Other people name years by the start, so "FY 2027" alone can be misread by a full year. Any statement, report, card or PDF titled with an FY name also shows its first and last month or day.
- **FY-5.5 The name isn't a tax form's year.** IRS Form 1120 goes the other way: "File the 2025 return for calendar year 2025 and fiscal years that begin in 2025 and end in 2026" [S2]. A corporation's FY 2026 with a July start goes on the 2025 form. Copy never calls an FY name a tax year.
- **FY-5.6 Use the name wherever the year is shown.** The packet sheet prints the bare number, "Packet for 2027" (`StatementPacketSheet.swift:49`), and the PDF cover is given the bare number too (`StatementExport.swift:39`). With a July start both must say "FY 2027".

| Start | First day | Last day | Title |
|---|---|---|---|
| January | 2027-01-01 | 2027-12-31 | 2027 |
| February | 2026-02-01 | 2027-01-31 | FY 2027 |
| July | 2026-07-01 | 2027-06-30 | FY 2027 |
| October | 2026-10-01 | 2027-09-30 | FY 2027 |
| December | 2026-12-01 | 2027-11-30 | FY 2027 |

A February start puts 11 of its 12 months in the year before its name. That is still the rule, and FY-5.4 is what keeps it clear.

## FY-6 Changing the start month

### FY-6.1 It applies to all history at once

- There is one start month, with no "from this date". Every past year and quarter is worked out again with the new one.
- No transaction, budget amount, goal or classification changes. Every row stays in exactly one fiscal year, so the years still add up to the same total.
- There is no gap, overlap or short year. The IRS has short tax years when a tax year changes [S1], but that belongs to a tax return. Someone who wants a statement for the months between uses Custom.
- PDFs and CSVs already saved don't change. They show their own dates.

### FY-6.2 Open reports keep their place

This replaces ST-13.1's "Changed while reports are open" for Year and Quarter ranges. Other ranges don't move.

- **Anchor.** Each open Year or Quarter range remembers one month. Choosing Year or Quarter sets it to the last month of the range that was open, or this month if that is sooner. Stepping moves it by the same 12 or 3 months, never past this month.
- **On a change** the range becomes the year or quarter that holds the anchor. The anchor itself doesn't move.
- **Any route counts:** Settings, undo, redo, or switching to another budget that keeps the report open.

**What this fixes.** Today the range moves to the year holding its *first* month (`StatementsModel.swift:228`, `NetProfitModel.swift:86`, `SankeyModel.swift:147`, `StandardReportModel.swift:93`). Two things go wrong, and the second matters more once the change can be undone:

1. Someone looking at the year in progress lands on last year.
2. Changing and changing back doesn't return to where they were.

| Today is 2027-01-02, "2027" is open, anchor January 2027 | This spec | Today's code |
|---|---|---|
| January to July | FY 2027 (Jul 2026 to Jun 2027) | FY 2027 |
| Undo, back to January | **2027** | 2026 |

| Today is 2026-11-16, "2026" and "Q4 2026" are open, anchor November 2026 | This spec | Today's code |
|---|---|---|
| January to July, Year | **FY 2027**, which holds today | FY 2026, which ended in June |
| January to July, Quarter | Q2 FY 2027 (Oct to Dec) | Q2 FY 2027 |
| Then July to February, Quarter | **Q4 FY 2027** (Nov to Jan) | Q3 FY 2027 (Aug to Oct) |

`testChangingTheFiscalYearReSnapsTheOpenYearAndQuarter` (`PreferencesAcrossLaunchesTests.swift:247`) asserts today's answers and changes with this rule.

### FY-6.3 Saved report cards

- "This year so far" starts at the latest start month on or before today.
- "A past year" is saved as its end year (`year:2026`, `card_period.rs`). It keeps that number: "2026" becomes "FY 2026", the year ending in 2026. The months change, so the card's title and dates change with them (RC-1.2).
- A finished year can become one in progress: FY 2027 with a July start, seen in August 2027, becomes 2027. The card then runs to today and compares as "This year so far" does.

### FY-6.4 Packet notes

**The fault.** ST-3.2 keys a packet by its end year alone and says a changed setting "simply finds none under the new one". That isn't always so. January to December 2026 and July 2025 to June 2026 both have the key 2026. Notes written about one print under the other's statements, beside figures they don't describe.

**The rule.** A packet is keyed by the **last month** of its fiscal year, `YYYY-MM`.

| Range | Start | Key today | Key in this spec |
|---|---|---|---|
| 2026 | January | 2026 | `2026-12` |
| FY 2026 | July | 2026 | `2026-06` |
| Q1 FY 2027 | July | 2027 | `2027-06` |
| Custom, Jan to Dec 2026 | July | 2027 | `2027-06` |
| Balance sheet as of 2026-06-30 | July | 2026 | `2026-06` |

- The rest of ST-3.2 stands: the key comes from the range's own last day, or the as-of date, and never from today.
- Notes are never moved or deleted when the start month changes. Changing it back brings them back.
- **Settings says so** (Ryan, FY-9). One line by the fiscal year setting says the notes are kept with the years they were written for, and come back if the start month is changed back. It shows only when the budget has statement notes: a note, a preface or a custom page with text in it (ST-3.1). A packet with only a layout doesn't count. Content-writer words it.
- A packet stored under a bare year `Y` is read as `Y-12`, since every budget starts at January (FY-2.8).

### FY-6.5 A goal partway through a year

Nothing changes: not its target, date, balance, progress, pace, `reached_month` or `closed_month`. Example: a target of 120000 by 2027-06, with 45000 in the envelope in January 2027, still needs 75000 after the budget changes from January to July. Wrapped still counts a goal in the calendar year of its `reached_month` (FC-8).

## FY-7 Import and export

| File | The setting |
|---|---|
| `.veritas`, its backups, snapshots and copies | In the file |
| Actual zip | `veritas_meta`, key `fiscal_year_start`. Actual doesn't show it |
| Veritas JSON | In `settings` |
| YNAB, OFX, plain CSV | Not in the file. Nothing in them depends on it |

- **FY-7.1 Veritas to Actual to Veritas keeps it,** whether or not the file was opened and edited in Actual. Actual copies the whole database when it exports and clears only its own cache (`lc/server/cloud-storage.ts:145-190`), so `veritas_*` tables come through.
- **FY-7.2 Nothing goes in Actual's `preferences`.** Actual has no field for it, and a made-up id there would be data Actual syncs and never reads.
- **FY-7.3 In Actual, every figure is the same as before.** Actual has no fiscal years, so its yearly reports are calendar years. That is expected and isn't a loss of data.
- **FY-7.4 The Actual export review names it** among what Actual won't show, only when the start isn't January. Where another export's list names the statement name, it names this too.
- **FY-7.5 An Actual file with no setting opens at January.** So do YNAB files and everything else. The import summary says nothing, because nothing was lost.
- **FY-7.6 The file wins.** Importing never applies another budget's start month, and there is nothing in Actual that could disagree with it.
- **FY-7.7 Week start stays as it is.** It belongs to the app, although Actual keeps one in each file. This decision doesn't change it (`docs/export-audit.md` 5.10).

## FY-8 Edge cases

- **FY-8.1 Leap day.** February 29 is in the fiscal year that holds February. A year holding one has 366 days. No figure divides by the days in a year, so no total changes.
- **FY-8.2 A year ending in February, compared with a leap year.** RC-1.3 compares "This year so far" through the same month and day a year before. On February 28, 2029 with a March start, that stops at February 28, 2028 and leaves out the 29th, though both years are complete. **When today is the last day of the fiscal year, compare with the whole year before.** RC-1.3 already has this rule for months. Only a March start can differ: every other year ends on the same day each time.
- **FY-8.3 A start of February 29 can't exist.** There is no start day (FY-4.1). A February start begins on February 1 every year, and a March start begins on March 1 and ends on February 28 or 29.
- **FY-8.4 The first transaction comes partway through a fiscal year.**
  - The year is still 12 months with the same title and dates. It isn't shortened to the first transaction.
  - Months before the first transaction hold no transactions, and their figures are 0. They are never estimated.
  - Opening equity is net worth on the day before the year, which is 0. Starting balances dated inside the year get their own line (ST-4), never income.
  - No card compares with a period that starts before the history does (RC-1.4). So the first partial year is never the base of a comparison, unless its first transaction is on its first day.
- **FY-8.5 A year that hasn't ended.** A report's Year covers all 12 months, a card stops at today (RC-1.2), and both show their dates.

## FY-9 Decisions (Ryan, 2027-01-02)

| # | Decision | Where |
|---|---|---|
| D-1 | The fiscal year belongs to the budget | FY-2 |
| D-2 | The register's "This year" follows it, and reads "This fiscal year" when the start isn't January | FY-3.5 |
| D-3 | Settings shows one line saying statement notes are kept, only when the budget has some | FY-6.4 |
| D-4 | Magic Money tells a connected AI app the start month | FY-3.6, SNAP-0.7, X-18 |
| D-5 | A year is named for the year it ends in, and its months always show | FY-5.1, FY-5.4 |
| D-6 | Existing budgets start at January. The old app setting isn't carried over | FY-2.8 |

## FY-10 Tests

**Ledger.** One on-budget account with no starting balance:

| Date | Income | Spending |
|---|---|---|
| 2026-06-30 | 300000 | 120000 |
| 2026-07-01 | 300000 | 150000 |
| 2026-12-31 | | 40000 |
| 2027-01-01 | | 60000 |
| 2027-06-30 | | 20000 |

| Id | Case | Expected |
|---|---|---|
| FY-T1 | January start | 2026: income 600000, expenses 310000, net profit **290000**. 2027: 0, 80000, **-80000**. Together 210000 |
| FY-T2 | July start | FY 2026: income 300000, expenses 120000, net profit **180000**. FY 2027: 300000, 270000, **30000**. Together 210000, as in FY-T1 |
| FY-T3 | July start, FY 2027 by quarter | Q1 150000, Q2 -40000, Q3 -60000, Q4 -20000. Sum 30000 |
| FY-T4 | July start, Owner's equity for FY 2027 | Opening 180000 (net worth on 2026-06-30) + 30000 = closing 210000 |
| FY-T5 | Two budgets with this ledger, one January and one July, opened in turn | Each gives its own answer, and neither changes the other |
| FY-T6 | July start. Envelope in `charitable`: 5000 on 2026-12-15 and 7000 on 2027-01-15 | FY 2027 expenses 12000. Tax summary 2026: 5000. Tax summary 2027: 7000. Same tax figures with a January start |
| FY-T7 | Wrapped 2026, January start then July | The same report both times |
| FY-T8 | An Actual card set to Year to date, July start, today 2027-01-02 | 2027-01-01 to 2027-01-02 |
| FY-T9 | The FY-6.2 tables | As listed |
| FY-T10 | Notes on 2026 with a January start, then July, then January | FY 2026 has none. 2026 has them again |
| FY-T11 | July start: export to Actual, edit a payee there, export, import | July. `preferences` has no new id |
| FY-T12 | An Actual file with no `veritas_meta`; a stored `13`; a stored `July` | January each time. The integrity report names the last two |
| FY-T13 | July, then undo | January, and no `fiscal_year_start` row |
| FY-T14 | March start. Spending 4000 on 2028-02-29 and 5000 on 2028-03-01 | FY 2028 (2027-03-01 to 2028-02-29) has 4000. FY 2029 (2028-03-01 to 2029-02-28) has 5000 |
| FY-T15 | FY-T14, "This year so far", today 2029-02-28 | 5000 against 4000, for 2027-03-01 to 2028-02-29. Today's code gives 0, for dates ending 2028-02-28. History starts on or before 2027-03-01 |
| FY-T16 | February start, today 2028-02-29 | This year so far is 2028-02-01 to 2028-02-29, compared with 2027-02-01 to 2027-02-28 |
| FY-T17 | July start, first transaction 2026-10-10, today 2027-01-02 | The card covers 2026-07-01 to 2027-01-02 with no comparison. In FY 2028 there is still none: the history doesn't reach back to 2026-07-01 |
| FY-T18 | Register on "This year", today 2027-01-02, January start, then July, then undo | 2027-01-01 to 2027-01-02, "This year". Then 2026-07-01 to 2027-01-02, "This fiscal year". Then the first again. It stays chosen throughout |
| FY-T19 | The Settings line: no packet; a packet with only a layout; a packet with a note | Hidden, hidden, shown |
| FY-T20 | Snapshot, `asOfDate` 2027-01-31, January start, then July | `fiscalYearStartMonth` 1 and no X-18. Then 7, and X-18 says FY 2027 is July 2026 to June 2027. The same with percentages only on |

## FY-11 What the code needs

For whoever builds this. None of it is done.

- `SettingKey` gains the key (`crates/veritas-domain/src/model.rs:172`). The store's `settings` table lists its allowed keys in a `CHECK` (`crates/veritas-store/src/schema/v1.sql:214`), so it needs a new schema version. `statement_packets` changes its key in the same one (`v11.sql:5`), and so does `veritas_statement_packet`.
- `dashboards`, `widgetPreview` and `cardDates` stop taking `fiscalYearStart` (`contracts/ffi.md:564`). The core gains a read for a year's or quarter's dates and title. The arithmetic in `AppPreferences.swift:439-461` and `ReportPeriod.swift:143-191` goes.
- The setting's change signal comes from the budget, not from `@AppStorage` (`FiscalYearChange.swift:7`).
- The register keeps the chosen range, not only its dates, and the core gives the range's first day (FY-3.5).
- The snapshot gains the field and the line, and the bridge adds X-18 to two answers (FY-3.6).
- `CardPeriod::ThisYear`'s comparison gets FY-8.2's rule (`crates/veritas-reports/src/card_period.rs`).
- `docs/export-audit.md` moves the setting from 5.10 and 12.4 to 12.3, or its guard test fails on the new key.
- The guide says the setting belongs to this Mac (`apps/docs/src/content/docs/guide/settings.mdx`). Content-writer updates it.

## Sources

Read 2027-01-02.

- **[S1]** IRS, Publication 538, *Accounting Periods and Methods* (revised January 2022): https://www.irs.gov/publications/p538
- **[S2]** IRS, *Instructions for Form 1120* (2025), "Period Covered": https://www.irs.gov/instructions/i1120
- **[S3]** 31 U.S.C. 1102: https://www.law.cornell.edu/uscode/text/31/1102
- **[S4]** GOV.UK, *Income Tax rates and Personal Allowances*: https://www.gov.uk/income-tax-rates
- **[S5]** Congressional Research Service, *Basic Federal Budgeting Terminology*, 98-410: https://www.congress.gov/crs_external_products/RS/HTML/98-410.web.html
