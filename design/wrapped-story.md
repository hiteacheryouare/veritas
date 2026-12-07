# Wrapped, the story

Replaces `wrapped-editorial.md` (the magazine of facing pages). Wrapped is a full-screen story, one moment per screen, with a share card and a portrait PDF page for every moment. Ryan's decisions, December 2026, are at the end. Every figure comes from the core's `WrappedReport` (FC-8); the app formats and never computes.

## When it exists

- The current year's Wrapped, year to date, is on offer only when today's local civil date is in December.
- Every other time, Insights → Wrapped lists finished years only. From January 1 that includes the year just ended.
- The core's `wrapped_years` is unchanged. The app narrows its list (`WrappedSeason.offered`). The day comes from `AppClock` through `WorkspaceModel.today()`, so a test pins it.
- A year is always the live computation. Nothing is snapshotted: a late import or a reverted goal changes the figures in an archived year, as FC-8 W-10b says. A past year runs January 1 to December 31 whatever today is.

## The page under Insights

The Wrapped page is the archive. In December this year's card sits above it: the year, "Through December 5.", Watch, Save as PDF. Below, "Past years", one row each with Watch and Save as PDF. With nothing to list it says "No past years yet." and that this year's Wrapped opens in December.

## The story

A brand-colored surface fills the window over the sidebar. The toolbar hides.

| Input | Action |
|---|---|
| Click right 70% of the screen, → or Space | Next moment (the last one ends the story) |
| Click left 30%, ← or Shift-Space | Previous moment |
| Home, End | First, last moment |
| Esc | Leave |

Top bar: a progress line (one segment per moment), Hide amounts, Share, Save as PDF, Close. Bottom right: previous and next. Moments change over the `turn` motion; under Reduce Motion they cross-fade. A moment's chart marks arrive in order the first time it is seen in a session, within the `stage` budget, and never grow from the baseline.

### Moments

A moment is skipped when its data is absent, decided from the unredacted report so Hide amounts never adds or drops one.

| Moment | Figure | Line | Chart |
|---|---|---|---|
| Opening | The year | The budget's name | none. Detail is the period, "January 1 to December 5." |
| In and out | Total in, or with amounts hidden the share spent | "came in." / "of what came in was spent." | Spent and left over, one bar |
| Where it went | The top category's name | "took the largest share." | Top five and Everything else, by share |
| Who you paid | The top payee's name | "is who you paid the most." | Top five and Everything else, by share |
| Paid down and saved | Debt paydown, else savings | "paid toward debt." / "moved to savings." | Both, by share, when both exist |
| Biggest month | The month's name | "was your biggest month for spending." | Twelve months by share, typical month dashed. Skipped when the biggest month is no larger than the typical one |
| Quiet days | The no-spend count | "no-spend days." | The year's calendar |
| Goals reached | The count | "goals reached." | Twelve months with a dot per goal |
| Net worth | The change | "Net worth went up." | Month-end line |

Words follow FC-8's copy rule: no cause, no judgment, no growth word on a partial prior year, never "spent nothing", never "went out". A share the core leaves out reads "n/a" in the figure slot, with a label line, never a sentence that says it is n/a.

## Share cards

A card is one moment on a 4:5 canvas (540 by 675 pt), saved at 2x as 1080 by 1350, with the Veritas wordmark and "2026 Wrapped, through December 5" along the foot. Cards start with no dollar amount and no budget, payee or goal name:

- **Show amounts** off: the redacted form of the moment (shares, counts, names, dates).
- **Show names** off: the opening drops the budget's name; the payee moment shows its payment count, not the payee; the goals moment lists months, not goals. Category names stay.
- Each switch is disabled on a moment it would not change.

The story on screen has its own Hide amounts, independent of any card.

## PDF

Portrait, one moment per page, the same 540 by 675 pt canvas as a card, real selectable text. Save as PDF offers Without Amounts (default name "Wrapped 2026.pdf") and With Amounts ("Wrapped 2026 with amounts.pdf"). Names are kept in the PDF.

## Color

Solid surfaces from the existing tokens, the same in light and dark: `brand`, `brand-deep`, and `money-available-fill` for paid down and goals, with `text-on-brand` or `text-paper` for ink. Marks are the ink at three strengths; the highlighted mark is mint on the dark surfaces and brand on mint. All of it goes through `WrappedTheme`, the one file that names a token.

## Decisions

1. Archive, not snapshot (Fred, 2026-12-06).
2. Share cards hide payee, goal and budget names as well as amounts by default (Fred's advice; Ryan decided amounts).
3. The editorial spreads, contents page and groups page are gone.
