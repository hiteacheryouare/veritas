# Decisions

Every decision behind Veritas, so no question gets asked twice. D1–D24 are PLAN.md §11. The entries after them were made during the build. Newest entries go at the bottom.

## Foundations

### D1. Fork Actual, clean-room it, or start fresh?
- **Options:** fork `actualbudget/actual` / clean-room reimplementation / fresh repo with Actual as a read-only reference and test oracle
- **Decision:** Fresh repo. Actual is MIT, so we may read and port it with attribution (THIRD_PARTY_NOTICES.md). It's cloned at a pinned tag into git-ignored `reference/actual/`, and `@actual-app/api` at the same version is the oracle in `tools/actual-oracle/`. A fork would mean deleting about 90% of a React app and fighting upstream merges forever.
- **Date:** 2026-11-09

### D2. What is the core written in, and how do the UIs reach it?
- **Options:** Swift-only / TypeScript core like Actual / Rust core with generated bindings
- **Decision:** A Rust core shared by every UI through UniFFI (Swift now, C# for Windows later).
- **Date:** 2026-11-09

### D3. What is the working file format?
- **Options:** a Veritas-native schema with import/export translation / Actual's SQLite schema plus additive `veritas_*` tables
- **Decision:** The Actual-schema SQLite file *is* the native format, plus `veritas_*` tables. Round trip by construction; `veritas-store` is the only code that knows physical Actual names. Superseded by D85.
- **Date:** 2026-11-09

### D4. How lossless must interop be?
- **Options:** lossless for everything / lossless for Actual data only
- **Decision:** Lossless for Actual data. Veritas-only extras may be dropped by Actual; in practice they ride along in the raw db.
- **Date:** 2026-11-09

### D5. Live sync with actual-server?
- **Options:** be a CRDT peer / file import and export only
- **Decision:** File import and export only. Live sync is a non-goal; `messages_crdt` and `messages_clock` are never touched.
- **Date:** 2026-11-09

### D6. Which budget types does the v1 UI support?
- **Options:** envelope and tracking / envelope only, tracking preserved read-only
- **Decision:** Envelope only. Tracking ("reflect") files are preserved losslessly and open read-only. An assumption, since Ryan uses envelopes.
- **Date:** 2026-11-09

### D7. When is money counted as spent?
- **Options:** at swipe / at card payment
- **Decision:** At swipe. Loan interest is an expense, principal is the debt paydown line, and card payments are never spending.
- **Date:** 2026-11-09

### D8. Credit cards and loans: on or off budget?
- **Options:** migrate to a new model / keep Ryan's current setup
- **Decision:** Cards stay on-budget and loans stay off-budget. No forced migration.
- **Date:** 2026-11-09

### D9. What does closing a goal or deleting a category do to history?
- **Options:** re-file transactions like Actual's delete / budget move plus hide, never re-file
- **Decision:** Closing a goal is a budget move plus hide. Deleting a category with history defaults to Archive. A real delete is only behind an explicit confirmation. The theory that Actual re-files history on delete is checked in P0.4 (`docs/actual-format.md`).
- **Date:** 2026-11-09

### D10. How are recurring bills stored?
- **Options:** a Veritas-only bills table / Actual schedules plus their owned rule
- **Decision:** Actual schedules, with a per-bill auto-post or confirm-first choice (`posts_transaction`).
- **Date:** 2026-11-09

### D11. AI features?
- **Options:** none / cloud / on-device only
- **Decision:** Optional, off by default, on-device only (Apple Foundation Models), read-only. Narrowed by D87: this still holds for Mo Nee and anything that runs inside Veritas, and a user may export a snapshot or connect their own AI app.
- **Date:** 2026-11-09

### D12. UI technology and look?
- **Options:** cross-platform web UI / native SwiftUI + AppKit
- **Decision:** "Native but opinionated": SwiftUI with AppKit `NSTableView` where SwiftUI can't hit the perf budget. Minimum macOS 27.
- **Date:** 2026-11-09

### D13. How far does US tax support go?
- **Options:** summary export / form-line mapping / liability estimates
- **Decision:** A summary export (PDF and CSV) only.
- **Date:** 2026-11-09

### D14. Bank sync?
- **Options:** support it / out of scope
- **Decision:** Out of scope; Ryan enters everything by hand. Bank-sync columns are preserved untouched.
- **Date:** 2026-11-09

### D15. Actual's budget templates and automations?
- **Options:** execute them / preserve without executing
- **Decision:** Preserved but not executed in v1. An assumption Ryan didn't state.
- **Date:** 2026-11-09

### D16. Platform order?
- **Options:** any order
- **Decision:** macOS, then iOS, then Windows.
- **Date:** 2026-11-09

### D17. Personal tool or open source?
- **Options:** personal only / open source from day one / personal first, structured for open source
- **Decision:** Built for Ryan first, structured for open source later, with MIT attribution kept from day one.
- **Date:** 2026-11-09

### D18. How is Swift code organized?
- **Options:** everything in the Xcode project / local Swift packages with a thin app shell
- **Decision:** All Swift lives in local packages (`VeritasKit`, `VeritasMacUI`); the `.xcodeproj` is a thin shell so parallel agents don't collide in `project.pbxproj`.
- **Date:** 2026-11-09

### D19. Task runner?
- **Options:** just / make / npm scripts / `cargo xtask`
- **Decision:** `cargo xtask`. No globally installed build tools.
- **Date:** 2026-11-09

### D20. Name and pins?
- **Options:** —
- **Decision:** Veritas. Actual v26.11.0, macOS 27, GitHub repo `veritas` (planned private, made public in D28).
- **Date:** 2026-11-09

### D21. Who does the work?
- **Options:** —
- **Decision:** A fleet of Architect, code writers, code reviewers, coverage cowboys and Fred (PLAN §0.2).
- **Date:** 2026-11-09

### D22. What does a PR need to merge?
- **Options:** —
- **Decision:** CI green, a code reviewer, cowboy tests for every claimed R-ID, and Fred on `finance` PRs.
- **Date:** 2026-11-09

### D23. What does a gate pause?
- **Options:** everything / only dependent work
- **Decision:** Only work that depends on the gate.
- **Date:** 2026-11-09

### D24. Can Ryan's real budget be used for testing?
- **Options:** no / locally only
- **Decision:** Locally only, in git-ignored `fixtures/private/`. It never leaves the machine; only aggregate pass/fail results do.
- **Date:** 2026-11-09

## Build

### D25. How do the Rust toolchain and Xcode get onto the machine?
- **Options:** Ryan installs them / Docker-only Rust / the agent installs them
- **Decision:** The agent installs Rust user-locally into git-ignored `.tooling/` (`RUSTUP_HOME`, `CARGO_HOME`, no shell profile edits), and every trace is deleted when the run ends. Xcode needs Ryan's Apple ID, so Ryan installs it.
- **Date:** 2026-11-09

### D26. Which branch do PRs merge into?
- **Options:** `dev` integration branch / directly into `main` / keep `mega` as trunk
- **Decision:** `dev`. Workstream PRs merge into `dev` once they meet the merge bar. At each gate a `dev → main` PR is opened for Ryan to merge. The merge bar is superseded by D97, and `main` is now `mega`.
- **Date:** 2026-11-09

### D27. How is the merge bar enforced when every agent posts as Ryan?
- **Options:** sign-off status check / Ryan approves every PR / a separate bot account
- **Decision:** A `merge-bar` commit status computed from sign-off comments (`merge-bar: <role> <approve|reject> <sha> [R-IDs]`) by trusted accounts, tied to the head commit. See `.github/scripts/mergeBar.ts`. Superseded by D97.
- **Date:** 2026-11-09

### D28. Private or public repo?
- **Options:** private (macOS CI minutes billed at 10×) / public
- **Decision:** Public, which makes macOS runners free. `fixtures/private/` stays git-ignored and never leaves the machine.
- **Date:** 2026-11-09

### D29. How are PRs merged?
- **Options:** squash / merge commit / rebase
- **Decision:** Merge commits only, so commit messages survive.
- **Date:** 2026-11-09

### D30. Does the repo get AGENTS.md and a README?
- **Options:** seed them from PLAN Appendix C / leave them to Ryan
- **Decision:** Leave them to Ryan, along with logos and marketing. Agent rules stay in PLAN.md Appendix C until he writes AGENTS.md.
- **Date:** 2026-11-09

### D31. Whose conventions win where PLAN.md and Ryan's other repos differ?
- **Options:** PLAN.md / the other repos
- **Decision:** PLAN.md's explicit choices win (`xtask`, `thiserror`, `docs/adr/`). Everything else follows his Lattice & Co repos: tabs, LF stored and CRLF checked out, hard-tab rustfmt, ESM Node tools run with type stripping, and decision records in this format.
- **Date:** 2026-11-09

### D32. What direction does the design take?
- **Options:** Quiet native / Account book / What's left
- **Decision:** Quiet native's layout and calm, with fill bars that drain to show what's left, semantic color for every money state (always with an icon and a label), negatives written −34.75, and SF Rounded figures, so Veritas reads as its own app that happens to be native.
- **Date:** 2026-11-09

### D33. Gate 0
- **Options:** approve / approve with notes / hold
- **Decision:** Approved. docs/actual-format.md and docs/finance/ are the basis for Phase 1.
- **Date:** 2026-11-09

### D34. How are paychecks recorded?
- **Options:** net deposit / gross with withholding splits
- **Decision:** Gross with splits, so the W-2 income tax bucket is gross pay (docs/finance/classification.md CLS-10).
- **Date:** 2026-11-09

### D35. How do untagged on→off transfers count in Net Profit?
- **Options:** expense with a review count and a per-category wizard / excluded until reviewed
- **Decision:** Expense, plus a visible review count and a one-time wizard that sets a kind per category.
- **Date:** 2026-11-09

### D36. What does Veritas write into Actual for a goal?
- **Options:** a `#goal` note line plus per-month goal rows / goal rows only / nothing extra
- **Decision:** A `#goal <amount>` note line plus `zero_budgets.goal` / `long_goal` rows, so Actual shows progress once its goal-templates flag is on.
- **Date:** 2026-11-09

### D37. What happens to invalid input in an amount field?
- **Options:** keep the old value everywhere / match Actual per field
- **Decision:** Keep the old value everywhere, with a brief inline hint. Stored data still matches Actual.
- **Date:** 2026-11-09

### D38. What does quick entry fill for a known payee?
- **Options:** category and amount from the payee's last transaction / only what Actual's learned rules fill
- **Decision:** Category and amount from that payee's most recent transaction, computed on the fly. Nothing new is stored.
- **Date:** 2026-11-09

### D39. Fred's remaining finance defaults (FIN-2, FIN-3, FIN-5)?
- **Options:** accept / change
- **Decision:** Accepted. An off-budget asset purchase counts as an expense with a capitalized-transfers equity line. Escrow counts as an expense when paid. A no-spend day ignores bills and loan payments.
- **Date:** 2026-11-09

### D40. Accent color?
- **Options:** indigo (rejected, too close to Actual's purple) / graphite / petrol / olive
- **Decision:** Graphite. The interface stays neutral, so money is the only color on screen. Superseded by D80.
- **Date:** 2026-11-09

### D41. Which extra keyboard shortcuts?
- **Options:** ⌘1–⌘6, ⌘F, ⌘D, ⌥↑/⌥↓, ⌘Return, H in Wrapped
- **Decision:** All except H in Wrapped.
- **Date:** 2026-11-09

### D42. Who signs off a contract PR the Architect wrote?
- **Options:** an independent architect agent / Ryan / the code reviewer alone
- **Decision:** The code reviewer alone. Those PRs carry the `architect-authored` label, and the merge-bar check then doesn't require an Architect sign-off. Superseded by D90.
- **Date:** 2026-11-09

### D43. Gate 1
- **Options:** approve / approve with changes / not yet
- **Decision:** Approved on the third round (design/mockups/). Round 1 cut AI-isms and the purple accent. Round 2 added the account balance graph and tags.
- **Date:** 2026-11-09

### D44. How do tags look?
- **Options:** colored text / pills like Actual
- **Decision:** Pills like Actual's: colored rounded badges inline after the note text.
- **Date:** 2026-11-09

### D45. What does hiding a tag do?
- **Options:** hide from pickers only / hide everywhere in the UI
- **Decision:** A hidden tag drops out of the tag filter and the # autocomplete. It still shows in notes and still counts in reports and tax summaries.
- **Date:** 2026-11-09

### D46. Engine defaults the Architect settled
- **Options:** —
- **Decision:** A leading `-` appends, like Actual (`100.00` then `-5` gives `95.00`). Empty input and malformed input such as `(5` keep the old value (D37). A budget with no income group opens with income 0 and an audit warning; Actual crashes on such a file.
- **Date:** 2026-11-09

### D47. How does Veritas evaluate Actual's regex `matches` rule conditions?
- **Options:** add the `regex` crate / keep those rules read-only
- **Decision:** Add `regex` (rust-lang) to Appendix B. JS-only constructs it can't express, such as lookaround and backreferences, still flag the transaction "may need Actual".
- **Date:** 2026-11-10

### D48. Does D42 cover a contract PR the Architect files from another workstream's commit?
- **Options:** the Architect signs it / treat it as architect-authored
- **Decision:** Treat it as architect-authored. The Architect opening or cherry-picking a contract PR counts as authoring it, so the auto-mode classifier's self-approval block applies, and the independent reviewer clears it (D42). First used on PR #21. Superseded by D90.
- **Date:** 2026-11-10

### D49. Who gives the finance sign-off on a spec PR Fred wrote?
- **Options:** an independent Fred instance / the code reviewer alone / Ryan
- **Decision:** An independent Fred instance, a fresh agent that had no part in writing the spec, re-derives the examples and signs off as `fred`. Fred's earlier self-sign-offs on #6, #10 and #18 happened before this rule.
- **Date:** 2026-11-10

### D50. Where do scenario types live, and how are they stored?
- **Options:** keep them in veritas-forecast / move them to veritas-domain
- **Decision:** Move them to `veritas-domain/src/scenario.rs` (Scenario, ScenarioEvent, ScenarioChange, Cadence, IncomeDelta, ScenarioEventId) and add them to BudgetData. `veritas_scenario.created_at` is unix milliseconds. The store validates event rows on load and skips invalid ones, reporting them the way `LoadReport`/`SkippedRow` already do. Per-kind CHECKs wait for schema v2. The transfer counterpart column is deferred. Events are ordered by id.
- **Date:** 2026-11-10

### D51. Which audit findings make a budget read-only?
- **Options:** only damage SQLite finds / any finding
- **Decision:** Only damage SQLite itself finds (`AuditFailed`). Other findings are reported and the budget stays writable, which matches import accepting non-corrupt budgets that have findings.
- **Date:** 2026-11-10

### D52. Does Veritas need Actual to start?
- **Options:** Actual-first (import is the way in) / Veritas stands on its own
- **Decision:** Veritas stands on its own, with excellent Actual interop (R-IO-0). Ryan chose to keep the Actual-format SQLite file as Veritas's native storage, so a budget made in Veritas is a valid Actual budget from the first write and export stays lossless by construction. The storage clause is superseded by D85; "Veritas stands on its own" stands.
- **Date:** 2026-11-10

### D53. What does first launch offer?
- **Options:** a guided new budget first / a blank new budget first / two equal choices
- **Decision:** Two equal choices, New budget and Import from Actual, with neither one primary. This replaces PLAN §9 scenario 20. Superseded by D86: one onboarding flow, with import as a step inside it.
- **Date:** 2026-11-10

### D54. Which categories does a new budget start with?
- **Options:** Actual's seed set / a Veritas starter set / empty
- **Decision:** A Veritas starter set that Fred designed to fit the classification layer (kinds, savings, debt and tax buckets already set), in docs/finance/starter-categories.md: 35 categories in 9 groups. It reuses Actual's seed rows by id and keeps "Starting Balances" exactly. Ryan approved it as proposed on 2026-11-11.
- **Date:** 2026-11-11

### D55. Mac shell UI defaults
- **Options:** keep the shell's defaults / overlay palette / review screenshots first
- **Decision:** Ryan kept the shell's defaults: Apple title case in menus and sentence case elsewhere, the ⌘K palette as a native sheet, ⌘F as a find bar under the toolbar, "Integrity report" as the user-facing name of the audit, and the placeholder bundle id `app.veritas.Veritas` with ad-hoc signing until he picks a domain and team. The casing clause is superseded by D91, and the audit's name by D92.
- **Date:** 2026-11-10

### D56. Does new-budget setup create 401(k) and HSA accounts?
- **Options:** offer to create them / only mention them / drop those categories
- **Decision:** Offer to create them. Setup asks whether you have a 401(k) or HSA and creates off-budget accounts for the ones you check, so gross-paycheck contributions classify as savings (CLS-10).
- **Date:** 2026-11-11

### D57. How are paycheck withholding categories budgeted?
- **Options:** normal envelopes / auto-cover from the paycheck
- **Decision:** Normal envelopes, as in Actual. Suggestions (R-FC-3) propose the usual withholding so one click covers it. Veritas never budgets them on its own.
- **Date:** 2026-11-11

### D58. Do asset purchases lower projected net worth? (forecast ruling 10)
- **Options:** count them, with a note / add them back / ask per category
- **Decision:** Add them back. The forecast's monthly series leaves out on- and off-budget capitalizing transfers (CLS-4 rows 8 and 9), the way ST-4 E2 does, and shows "N asset purchase(s) excluded". Spec: forecasting.md FC-1 and FC-3 (AP-1).
- **Date:** 2026-11-11

### D59. New-budget flow design sign-off (§5.3)
- **Options:** approve / approve with changes / rework
- **Decision:** Ryan approved the first-launch screen and the three-step new-budget setup as shown in the 2026-11-11 screenshots. The Accounts step uses an account type picker instead of an off-budget checkbox.
- **Date:** 2026-11-11

### D60. What does the session write when a rule can't run in Veritas?
- **Options:** apply the rest and record the note / write nothing from that run and show the note
- **Decision:** When any rule in a run is undetermined, the session writes nothing from that run and shows the note; this replaces "apply the rest and record the note". The transaction, and any payee a rule would have made, is left for Actual. `RunOutcome.transaction` is `None` for such a run, and a schedule plan moves a bill with such a run into `SchedulePlan.left`, with none of its posts, writes or new payees, and leaves out the `lastScheduleRun` update. (Narrowed by D64: a hand-typed row is saved as typed.) A new transfer's other leg runs the rules too. When that run is undetermined, a hand-typed row and its leg are saved as Actual builds the leg before its rules, with the leg marked "may need Actual" (D64). A schedule post is left to Actual whole, leg included, like any other undetermined run in the post (see `TransferLeg`).
- **Date:** 2026-11-11

### D61. Sidebar group label and new-budget account types
- **Options:** "Investments" / "Other assets" / Ryan's own wording
- **Decision:** The third sidebar group reads "Investments & Other assets". Setup offers ten account types (Checking, Savings, Cash, Credit card, Line of credit, Investment, Retirement, Property, Loan, Mortgage), with debts entered as a positive "Amount owed". A line of credit is on budget like a card (D8), and the setup HSA account is an Investment. Amended 2026-12-05 by statements.md ST-11.10.7: setup offers all fifteen labels of ST-11.10.1 (adding Student loan, Auto loan, Personal loan, Vehicle and Other asset, and showing Investment as Brokerage, Property as House and Loan as Other loan).
- **Date:** 2026-11-11

### D62. Currency codes that aren't in Actual's table (CLS-12.7)
- **Options:** 2 places and an audit finding / refuse read-write
- **Decision:** Use 2 places and list the code in the audit, as Actual does (`?? 2`, currencies.ts:85). Refusing would break a budget Actual opens fine.
- **Date:** 2026-11-12

### D63. Zero-decimal currencies (CLS-12.8)
- **Options:** follow Actual path by path / read everything at 2 places / not in v1
- **Decision:** Follow Actual path by path. The register enters and shows amounts at 2 places, budget cells use the currency's places, and Veritas never rescales a stored integer. Fred had recommended not supporting them in v1; Ryan chose parity. Superseded by D83.
- **Date:** 2026-11-12

### D64. A hand-entered transaction when a rule can't run
- **Options:** save the typed row, skip rule effects / don't save
- **Decision:** Save the row exactly as typed, apply no rule effects, and mark it "may need Actual". D60's "write nothing" covers what rules would have written, never what the user typed.
- **Date:** 2026-11-12

### D65. Editing a bill
- **Options:** keep Veritas's behavior / match Actual's editor
- **Decision:** The next date resets only when the bill's date or account changes. It also resets when a transfer's closed or deleted other account is replaced. After replacing any closed or deleted account, a past unpaid date turns auto-post off (bills.md BL-6 rule 11). Actual's editor resets it on every save (its stored conditions use `acct`/`description` while the server checks `account`), which drops a missed occurrence and undoes a skip; Veritas doesn't copy that. The stored rule is identical either way.
- **Date:** 2026-11-12

### D66. Spent and closed goals
- **Options:** Fred's recommendations / keep suggesting refills / always move later budget at close
- **Decision:** A goal that's reached and then spent reads "Reached → Spent", with no refill suggestion or ETA until it's reopened or re-targeted. Closing a goal shows any budget in later months, with an unchecked "Also move those to {destination}"; if left unchecked, those months carry a "closed goal has budget" flag (GOAL-10).
- **Date:** 2026-11-12

### D67. What-if events dated in the past
- **Options:** keep and flag / drop on load / ignore silently
- **Decision:** Keep them, leave them out of the projection, and show them as "in the past" so the user can delete or re-date them.
- **Date:** 2026-11-12

### D68. Where the backup schedule lives
- **Options:** on this Mac / in the budget file
- **Decision:** On this Mac, per budget, next to the security-scoped bookmark for its backup folder. Another device sets its own.
- **Date:** 2026-11-12

### D69. Unbuilt Settings sections
- **Options:** hide until built / keep the placeholders
- **Decision:** Settings shows only sections that work (Backups, Actual, Appearance). AI and Tags appear once they do something.
- **Date:** 2026-11-12

### D70. Shell copy and layout
- **Options:** approve / approve with changes / rework
- **Decision:** Ryan approved the Settings › Backups, Integrity report (findings, clean, refused import) and Open budget copy and layout as shown in the 2026-11-12 screenshots, along with the plain integrity-finding names.
- **Date:** 2026-11-12

### D71. Re-targeting a reached goal
- **Options:** a new goal row / the same goal goes back to active / refuse
- **Decision:** Re-targeting sets the new target (and date) on the same goal and puts it back to `active`. Its first `reached_month` is kept as history, so Wrapped counts the goal once, in the year it was first reached. This amends R-GOAL-3: a re-target is the one way a reached goal returns to active. The store keeps one `veritas_goal` row per category, which is why a second row was not an option.
- **Date:** 2026-11-13

### D72. Dismissing a closed goal's new-activity notice
- **Options:** only reopening clears it / a Dismiss button / clear it automatically when the envelope is covered
- **Decision:** The "Closed goal has new activity" notice (GOAL-6) gets a Dismiss button. Dismissing records the latest month with activity the user has seen. The notice comes back only when activity appears in a later month than the one dismissed, or the dismissed months' activity total changes, or when the close month's ending available becomes a non-zero amount other than the one it had when dismissed. Reopening still clears it, as before. Dismissing never moves money.
- **Date:** 2026-11-13

### D73. Every Actual dashboard widget is native
- **Options:** draw common widgets and send the rest to Actual / draw every widget natively
- **Decision:** Veritas draws every Actual 26.11 dashboard widget type natively, and filtered custom reports too. No widget says "Open in Actual". The widget types are summary, calendar, formula, crossover, budget analysis, balance forecast, age of money and Monte Carlo, plus the ones already drawn (net worth, cash flow, spending, custom report, markdown, Sankey). Numbers match Actual's own computation for the same widget config. Layout follows Actual's 12-column grid and sizes, so a user's dashboards carry over 1:1. Cards use Veritas's own type and colors. Card and axis labels follow docs/finance/statements.md ST-10.10: a card that uses raw money movement or every non-income category is labeled Money in, Money out or Everything except income categories and never Income, Expenses, Spending or Net Profit (Ryan, 2026-11-14).
- **Date:** 2026-11-13

### D74. Card figures in a currency without 2 places
- **Options:** parity, showing each figure as Actual's card does, 100× included / rescale register-scale figures so they read at their real size, which no longer matches Actual
- **Decision:** Show the correct amount. Every dashboard card computes on the register's scale (D63: the register at 2 places, budget cells at the currency's), so its figures read at their true amount in a 0-place or 3-place currency even where Actual's own dashboard shows them wrong. The core moves budget cells, holds and the Monte Carlo settings' amounts to the register's scale before computing, so the Mac formats every card figure one way. Veritas now differs from Actual in a non-2-place budget on: the spending card's budget line and its Budget-mode difference; the budget analysis card's budgeted, balance and overspending adjustment (and their totals); every node and link of a budgeted Sankey; the balance forecast's tracking-budget source; a formula's `BUDGET_QUERY` figures; and a Monte Carlo pot linked to an account, which Actual sizes 100× against the settings. In a 3-place currency a budget amount rounds half away from zero to the register's 2 places, so its third decimal is not shown on cards. The spending card keeps its Budget-mode difference, now a true amount (Ryan, 2026-11-16). Why: Ryan's ruling, 2026-11-16. Fred had recommended parity with CLS-12.10's line. Superseded by D83.
- **Date:** 2026-11-16

### D75. The formula card's functions
- **Options:** every HyperFormula function / a supported subset, with the rest shown as Actual shows an unknown function
- **Decision:** The formula card computes arithmetic and comparison, IF, AND, OR, NOT, SUM, AVERAGE, MIN, MAX, ROUND, ABS, CONCATENATE and `&`, LEN, LEFT, RIGHT, UPPER, LOWER, TODAY, DATE, YEAR, MONTH, DAY, EOMONTH, QUERY and BUDGET_QUERY, matching Actual's result for each. Any other function shows as an inline error with Actual's own message (`Formula error: NAME`), as an unknown function does in Actual. A cell reference such as `=A1` makes the card a problem card, since the card has no other cells (Ryan, 2026-11-14).
- **Date:** 2026-11-14

### D76. Loan payment parts are recorded, not guessed
- **Options:** read a payment's expense lines by position / match parts by category / record each part when the wizard writes the payment / pre-fill nothing
- **Decision:** When the loan payment wizard writes a payment, it records which expense line is interest, escrow or fees in a Veritas-only table, `veritas_loan_payment_part`, in the same transaction and undo step (DEBT-6 A.7). DEBT-3's pre-fill and FC-2's forecast read parts only through that mapping. A payment without one (made in Actual, imported or older) pre-fills no expense line, and the forecast labels its split as estimated. Nothing is ever inferred from a line's position, category or name for a pre-fill (CLS-3.4). Classification still follows category kinds (CLS-4). Actual ignores the table. Why: reading lines by position filed escrow as interest after a 0-interest payment (Fred and the Architect, 2026-11-16).
- **Date:** 2026-11-16

### D77. A goal's suggestion in a budget without 2 places
- **Options:** suggest from the true carry, computing the goal's position on one scale / give no suggestion once the goal has recorded spending; for the ETA, give a goal's ETA a true-carry figure / give no ETA once the goal has recorded spending
- **Decision:** Ryan chose to give no suggestion and no ETA once the goal has recorded spending, over computing the true carry (2026-11-18). In a budget whose currency doesn't have 2 places, an active goal with recorded spending gets no suggestion, because its `available` mixes the register and budget scales (CLS-12.10, CLS-12.14). Its suggestion line reads "{Goal}: spending recorded, keeping {current budgeted}" in the budget's currency (FC-5, SG-8). Its ETA line reads "No ETA: spending recorded" in place of the whole line, with no range and no onTrack value, and its Goals screen pace line shows the same text with no needed figure, because `remaining` mixes the same two scales. A what-if does not change it (FC-6, E-15). The Architect chose the exact wording of both lines. **Trigger:** the goal category's spending through the end of the month whose envelope the line reads is not 0. For the ETA and the pace line that is the current budget month; for a suggestion it is the suggested month. It is not "through today", because Actual's `available` reads every row in the month's envelope, including rows dated after today. Spending to date, the figure the Goals screen shows, stays through today (DEBT-8). **Precedence:** the rule covers active goals only, so reached and closed goals are untouched. Among active goals it is checked first, before "no target date" and "no history", because every later check reads the mixed `available` (SG-9, E-16). A 2-place budget's goals keep their DEBT-8.1 suggestion, ETA and pace line. Superseded by D83.
- **Date:** 2026-11-18

### D78. The Budget screen's Spent sign
- **Options:** show Actual's raw `catSumAmount`, negative for spending, as Actual's Spent cell does / show money out as positive, as the Gate 1 mockups do
- **Decision:** Budget screen Spent shows money out as positive (Gate 1 mockups, D43), unlike Actual's raw `catSumAmount`. The core keeps Actual's sign and only the Mac display flips it (`EnvelopeRowView.swift`, `EnvelopeGroupView.swift`: `-spent`), as `design/mockups/budget.html` and `design/interaction.md` show. The assistant matches the Veritas screen (AI-7.2). Ryan's Gate 1 approval, recorded by the Architect.
- **Date:** 2026-11-22

### D79. A first-launch tour
- **Options:** scope: the whole app / one screen; style: coach marks on the real screen / a separate walkthrough window; stops: every screen / the Budget grid and Accounts only; when: never on its own / once after the first budget opens
- **Decision:** Ryan chose a coach-mark tour of the app at first launch. Small cards anchored to the real UI, each with short sentences, at most three, a step counter ("2 of 5"), Back, Next and Skip. It stops only at the Budget grid (To Budget, then assigning money in a Budgeted cell) and at Accounts and a register (opening an account, adding a transaction, quick entry), five steps, and moves the sidebar to each screen itself. It runs once, right after the first budget opens, whether created or imported (after D53's two ways in). Skip or Done ends it for good, kept as an app preference in UserDefaults and never in the budget file. Help › Show Tour replays it any time. A step whose target the open budget doesn't have, such as a Budgeted cell in a budget with no envelopes or the account steps in a budget with no open accounts, is left out, and the counter counts only the steps shown. A read-only or tracking budget also leaves out the steps that edit: the Budgeted cell, Add transaction and quick entry. A budget with nothing to point at shows no tour and leaves it for a later budget.
- **Date:** 2026-11-23

### D80. Ryan's brand
- **Options:** for brand colors used as text: use them exactly / derive darker same-hue shades for light mode and lighter ones for dark mode that meet WCAG AA; for the wordmark: ship ITC Benguiat / trace it from Ryan's PNG
- **Decision:** Ryan supplied his brand on 2026-11-25 (`brand/`): primary #23169C, secondary #007EA7, bad #DB162F, good #56E39F, warning #F5B700, a Canva logo with the wordmark in ITC Benguiat, and Bootstrap Icons' coin (MIT). The primary becomes the accent, replacing D40's graphite; its dark-mode accent is #98ACFF, the same OKLCH hue at 4.5:1 on every dark surface. Bad, good and warning map to overspent, available and low, and secondary to income and links (design/tokens.md). Fills, bars, dots and chart marks use the five colors exactly. Where one is text or a small icon, Ryan chose same-hue shades, darker in light mode and lighter in dark mode; a color that already reads keeps its value. `tools/brand/palette.py` derives them with a margin, to 4.65:1. `ContrastTests` in VeritasDesignTests checks, against 4.5:1: every text and money text token on the window, grouped, raised and field surfaces, on each of those tinted by selection (`accent-soft`) or hover, on the sidebar and its selected row, and on RuleApplySheet's reconciled-warning row (money-low at 8%); text-on-accent on accent-fill, text-on-brand on brand, and the statement's notice on paper. Against 3:1: the focus ring and accent fill on those surfaces, and every brand fill's chart edge and chart mark on the window, grouped and raised surfaces. The fills themselves are not 3:1 everywhere: in light mode the mint is 1.6:1 and the yellow 1.8:1, and in dark mode the red is about 3:1 and the secondary 2.9:1 on raised. A chart mark that is the information carries the fill's text shade as a 1 pt edge (Sankey nodes, calendar bars, money in/out bars, legend dots), or, where a mark can't take a stroke (lines and Swift Charts series), uses that shade in place of the fill wherever the fill falls short. Drain bars and goal rings are exempt: the amount, an icon and a word beside them carry the state (design/tokens.md). Ryan chose to trace the wordmark from his PNG, so no Benguiat font file is downloaded or shipped. The coin is redrawn from the MIT icon. The app icon is an Icon Composer file with light and dark appearances; the system derives the clear and tinted ones. The logo appears in the app icon, the About window and the first-launch screen, and never on financial statements (D81 reverses that for exported reports' cover and back pages).
- **Date:** 2026-11-25

### D81. Branded report exports
- **Options:** keep exported statements and the Tax summary unbranded (D80) / give each exported report PDF a Veritas cover and back page
- **Decision:** Ryan reversed D80's "never on financial statements" on 2026-11-30: every exported report PDF (statements, the statement set, the Tax summary) opens on a Veritas cover (lockup, report name, period, entity) and closes on a back page (a large Veritas mark, "Prepared with Veritas", export date, entity, and the legal line once, moved there from each page's footer). The pages in between stay unbranded, and keep their header with entity, title, period and page number. On screen, statements stay unbranded. Wrapped's issue keeps its own covers (FC-8).
- **Date:** 2026-11-30

### D82. Actual pin moved to v26.12.0 (Ryan, 2026-12-01)
- **Options:** stay on v26.11.0, so every budget Actual 26.12 saves opens read-only / move the pin to v26.12.0
- **Decision:** Ryan approved moving the pin to v26.12.0 on 2026-12-01, including the oracle's `@actual-app/api@26.12.0` install. This supersedes the Actual version in D20; D20's name, macOS 27 and repo choices stand. The reference checkout, the oracle, the migration manifest (61 ids, cutoff unchanged at `1780606215001`), the new-budget template and the synthetic fixtures all move together (docs/actual-bump.md). Actual 26.12's one migration, `1792441821604_dashboard_page_sort_order`, adds `dashboard_pages.sort_order`; Veritas reads it, lists pages by `(sort_order, id)` and writes it on create. A budget last saved by Actual 26.11 or older now asks to be opened in Actual 26.12.0 first, since Veritas never runs Actual's migrations (PLAN §6.2–6.3); a Veritas export still opens in Actual 26.11, which ignores the new column. The custom report interval `Quarterly` is read, computed and editable.
- **Date:** 2026-12-01

### D83. One scale for every currency
- **Options:** keep the register scale and the budget scale (D63, D74, D77) / one scale, as Actual 26.12 stores it / one scale plus an opt-in one-time "multiply old amounts by 100" fix-up
- **Decision:** One scale. Actual 26.12 stores every currency at 2 implied decimals and dropped the per-currency scale for budget cells (release note `store-every-currency-at-two-decimals`, `shared/util.ts:416`), and nothing rescales old data. Ryan chose on 2026-12-01: budgets in a currency without 2 places open read-only until the fix lands, then the full one-scale fix. Veritas reads and writes every money integer at 2 implied decimals in every currency: register rows, budget cells, holds, stored goals, Veritas goals, loan funding, rule and schedule amounts, Monte Carlo settings and movement notes (classification.md CLS-12.15 to CLS-12.19). The currency's places decide only how a number is shown (half away from zero) and how digits-only fields read typed digits. Typed text is read as Actual reads it, `Math.round(amount * 100)`. A movement note prints the amount divided by 100 with the currency's places, as `integerToCurrencyWithDecimal` does, so a yen move of 2000000 reads `20,000`. Loan funding writes the principal row's magnitude exactly, with no conversion and no leftover. Removed: the mixed-scale note and `zeroPlaces`, D74's rescaling of dashboard figures (Veritas now equals Actual's cards in every currency), D77's suppression of suggestions and ETAs, the disabled To Budget actions, the funded-principal rounding and the 10^(2 - places) movement-note factor. Old data: Veritas never guesses and never rewrites. A budget that was not created under this rule and holds non-zero budget amounts, holds or goals in a currency without 2 places shows a one-time notice and an audit finding with counts, and the user enters the amounts again, as Actual's release note says (CLS-12.20). Supersedes D63, D74 and D77. One qualification to D82's "a Veritas export still opens in Actual 26.11": after D83 that holds for 2-place budgets, but Actual 26.11 reads a yen, won or rial budget's budget cells, holds and goals 100 times too large, because 26.11 expects the old budget scale. D62 and D78 stand. CLS-12.8 to CLS-12.14 are retired. Ryan ruled on the old-data question on 2026-12-01: the notice and audit finding only, no automatic or opt-in fix-up (FIN-6). The notice's marker is a Veritas-owned meta row, never an Actual table. While the notice stands, the To Budget actions show a preview before writing (TB-2.7). Why: compatibility is the spec, and a stored integer is only right if Actual 26.12 reads it the same way.
- **Refined 2026-12-29 (Fred, INT-9.2):** the one stored scale stays. Interest we work out in a currency with fewer than 2 places is rounded once to the currency's own smallest unit, so a yen budget is never given 36.64 yen of interest. Figures already stored, typed or imported are not changed, and the reconcile bar shows both decimals when one of them leaves a fraction (CLS-12.3).
- **Date:** 2026-12-01

### D84. Actual 26.12 money rules: match Actual
- **Options:** match Actual 26.12 for each money change / differ where Veritas's own number would be safer
- **Decision:** Match Actual exactly, item by item, as Ryan's standard of parity requires (2026-12-01). Fred's rulings are in docs/finance/parity-26-12.md: PAR-1 budget months up to 60 ahead and how far carryover reaches (G1), PAR-2 budget analysis without hidden groups and with last month's overspending carried in (G4), PAR-3 the Sankey card's per-payee netting, transfer-cycle cancelling and "(No payee)" node (G6), PAR-4 Monte Carlo one-off withdrawals (G7), PAR-5 the minimum-spending cap (G8), PAR-6 balance forecast lines, start-today range and contributors (G9), PAR-7 what counts as posted (G10), PAR-8 non-finite arithmetic (G14) and PAR-9 the goal stored when automations are saved (G15, TB-3.3 keeps its rule), PAR-11 which category rows a report may list and the spending card's budget line (G5), and PAR-12 the report editor's date clamp. PAR-1 recomputes the budget range after every commit, undo, redo or incoming sync that touches budget amounts, transactions, categories or the budget type, as well as when the budget or the Budget screen opens (amended 2026-12-02: reading `get-budget-bounds` as screen-open only was Fred's error). PAR-3 groups the Sankey by the joined account and payee, so a deleted payee or a transfer payee with a deleted account groups with the rows that have no payee. D73's difference from Actual's Sankey naming is retired, because Actual 26.12 names that node by its category. Veritas differs on purpose in three results and several labels. The first result (FIN-7, Ryan, 2026-12-01): when typed text is not a clean number or a formula that evaluates, such as `1/0`, `(5` or `5+`, Actual's `fromEdit` fields strip it to its digits and store that (10.00 for `1/0`, 5.00 for `(5`), and Veritas rejects it, keeps the old value and shows the D37 hint, never falling back to the digits. The same refusal covers text Actual reads by ignoring what is left over (`12abc`, `5)`, `1.5.5`, `5000 JPY`) and applies to the register's debit and credit fields too (PAR-8), and a Monte Carlo one-off amount that is not finite is refused at save, where Actual's clamp would store the maximum (PAR-0, PAR-4). The second result (Ryan, 2026-12-03): a category-filter `matches` pattern Veritas cannot use is refused, and the card or report shows a problem. That covers a pattern JavaScript rejects, where Actual returns false for every category and lists no rows, and a valid JavaScript pattern the Rust regex port cannot reproduce (lookaround and similar), where Actual matches as JavaScript does (PAR-11 rule 5). A silently empty report reads as no spending. The third result: when the session's date moves back mid-session, Veritas restarts the budget range from that earlier date, where Actual's open session keeps every created month (PAR-1 rule 2). No budget row is touched. The labels, all display only (PAR-0): the Sankey percent labels on an exact tie (so oracle fixtures avoid exact ties), the "All accounts" node name, two added Monte Carlo popover sentences (the plan, not recorded transactions, which keeps Actual's Income and Spending words on that card, Ryan 2026-12-03; and one-off withdrawals), the lump-sum tax labels ("20% tax", "60% taxable", "Untaxed"), the singular forms in the forecast contributors panel, the third forecast line's category colour in place of Actual's red (ST-10.4), the To Budget plan's source line, and no '+' on a zero in the contributors panel. Actual's quirk that a report drops the money of a category its in-memory filter excludes, even when the transaction query selected it, is kept as Actual's behavior (PAR-11 rule 3). Why: each of these changes Actual's own numbers, and a Veritas card that disagrees with Actual for the same settings is wrong.
- **Date:** 2026-12-01, amended 2026-12-02 for the follow-ups from PRs #161 to #166, and 2026-12-03 for the regex and Monte Carlo wording rulings and the final stack review

### D89. Pinned sidebar items are local to each budget
- **Options:** store pins in the budget's database / keep them with the other per-budget local settings / keep them app-wide
- **Decision:** Pins sit with the other per-budget local settings (`LocalBudgetSettings.pins(for:)`), keyed by the budget's folder, so an Actual round trip never carries them and a budget keeps its own. A pin is a report (Net Profit, Sankey, a standard report, a custom report or a dashboard card), an account or a goal. The sidebar's fixed rows are Budget, Accounts, Bills, Goals, Reports and Insights; Pinned shows below them only while something is pinned. A pin whose target can't be found when the sidebar resolves its names (a deleted goal or account, a removed card) is hidden but stays in the saved list, so it comes back if the thing does. A read that fails for a moment hides the pins that read feeds for one pass, until the next change refreshes the names. Deleting a budget clears its pins.
- **Date:** 2026-12-05

## General-purpose direction

Ryan, 2026-12-05: Veritas becomes a general-purpose budgeting app with its own identity, and keeps exporting to Actual and other formats close to losslessly. D85 to D88 carry this out. Each has its own file in `docs/adr/` with options, consequences, a phased plan and Ryan's answers to its open questions, all given on 2026-12-05.

### D85. What is the working file format now?
- **Options:** keep the Actual file / a native schema modeling every Actual column / a native schema for Veritas's model, with the imported Actual file kept read-only as an origin that export replays onto / a native schema with Actual exports rebuilt from scratch
- **Decision:** The third. Veritas owns its SQLite schema, and Actual becomes an adapter crate whose round trip is proved by the oracle and the canonical dump, as today. A budget is one `.veritas` document file, saved atomically so any copy is consistent, with the Actual origin inside it, because Ryan's criterion was whatever is easiest to back up and move between devices. A daily Actual zip backup is on by default. Supersedes D3 and D52's storage clause. See [D85-native-store.md](D85-native-store.md).
- **Date:** 2026-12-05

### D86. How do other apps' files come in and go out?
- **Options:** providers in Swift / providers in a Rust crate behind one import and one export interface
- **Decision:** A Rust crate, `veritas-providers`, with a staged import plan the user reviews, per-provider loss lists, dedupe by stable id, fingerprint and hand-entry matching (always a click), and one onboarding flow with import inside it. OFX export only, no QFX. `csv` approved; `encoding_rs`, `quick-xml` and `schemars` declined, so those parts are hand-written. Supersedes D53. See [D86-import-export-providers.md](D86-import-export-providers.md).
- **Date:** 2026-12-05

### D87. How can people use their own AI?
- **Options:** snapshot export / a proposal format with an approval inbox / a local stdio MCP server (Ryan picked all three); for the sandbox: helper reads the budget / socket relay / XPC service / redacted read model plus an inbox folder in an App Group
- **Decision:** All three, with the MCP helper reading only a redacted read model the app publishes and writing proposals to an inbox folder. No AI change is applied without a per-change click. Redaction defaults: notes hidden, payees shown, exact amounts. `rmcp` approved for the helper binary only. Mo Nee is unchanged. Narrows D11 and R-AI-1. See [D87-bring-your-own-ai.md](D87-bring-your-own-ai.md).
- **Date:** 2026-12-05

### D88. How do assets whose value moves on their own work?
- **Options:** keep hand-typed adjustment rows / valuations with a fixed adjustment / valuations as the record with a derived adjustment; in Actual, a side table, balance-adjustment rows, or both
- **Decision:** Update value, update cadence and statement import as Ryan picked, with the derived adjustment, steps between valuations, zero growth in forecasts, and both rows and a side table in Actual exports. The equity line reads "Changes in asset value". Valuation uses ST-11.10's House, Vehicle and Other asset labels, already in setup. Fred's rules are in `docs/finance/valuations.md`. See [D88-asset-valuations.md](D88-asset-valuations.md).
- **Date:** 2026-12-05

### D91. How are buttons and menu items cased?
- **Options:** Apple title case in menus and sentence case elsewhere (D55) / Title Case for every button and menu item, sentence case for the rest
- **Decision:** Title Case for every button and menu item, following macOS: toolbar items, context menus, dialog buttons, disclosure labels, command palette entries and the accessibility labels that name a button ("Add Transaction", "Keep This One"). Headings, window and dialog titles, field labels, checkboxes, picker choices, column headers, tooltips, notices and toasts stay sentence case. Short words stay lowercase (a, an, the, and, but, or, for, nor, and prepositions of four letters or fewer) unless they come first or last or belong to a verb ("Set Up", "Back Up"). An ellipsis follows a label only when more input comes next. Supersedes D55's "sentence case elsewhere". The full rule is in `design/system.md` and the content writer's rulings.
- **Date:** 2026-12-21

### D92. What is the integrity report called?
- **Options:** keep "Integrity report" (D55) / "Budget check"
- **Decision:** Ryan approved "Budget check" as the name people see for the invariant audit. Code and contracts keep `IntegrityReport` and `AuditFailed`. Supersedes that part of D55.
- **Date:** 2026-12-21

### D93. What changes in grievance round 4?

- **Decision (Ryan, 2026-12-25):**
  - Mo Nee and the Apple Foundation Models plug-in are removed. Magic Money is Connect plus Suggestions, and turning on the AI connection asks for consent first.
  - Suggestion cards lead with one sentence the core writes, with the before and after figures and the AI's reason below it. Refusals, stale figures and warnings also stay visible. Everything else opens under Details, which starts open for experienced people.
  - Actual schedules split into bills, paychecks and scheduled transactions. Bills and Paychecks share the Bills page. Scheduled transactions and rules share a new Automations page. A person can re-file any of them.
  - Reports, Statements, Tax and Wrapped are tabs at the top of the Reports page.
  - Veritas's own report cards come first, and imported Actual cards keep working. One editor with a live preview covers both.
  - The forecast no longer suggests or applies budget amounts.
  - The website sells the app and financial empowerment, never the zero-sum method, and never names a competitor.
  - Opus 5.5 writes all user-facing copy.
- **Supersedes:** the on-device assistant parts of D87, D11, R-AI-1, R-FC-3, and R-BILL-5's "income can be a bill".

### D94. How does the Wallet work?

- **Decision (Ryan, 2026-12-26):** docs/finance/wallet.md is the spec.
  - The Wallet is its own page. Accounts stay in their groups, gift and transit cards get one new sidebar group, and used-up cards leave the sidebar. It ships in the grievance round 4 release.
  - Credit and debit cards store only the last four digits, the expiry date and the name on the card.
  - A gift or transit card's number and PIN are encrypted in the budget file under one password per budget. A forgotten password can't be recovered. Balances and history never need it, and neither ever goes into an export.
  - A picture on a gift or transit card stays out of every export and the AI snapshot, because it can show the number. It stays in the budget file, its backups and its snapshots. A credit or debit card's picture is exported.
  - The card password needs at least 8 characters, checked when it is set or changed and never when unlocking.
  - New crates approved: argon2, chacha20poly1305 and zeroize.
  - Budget follows a card purchase, with a line saying what moved and one undo. A card can use another envelope or turn it off. A shared "Gift cards" envelope is preselected.
  - Transit counts when loaded by default. Foreign-currency cards are recorded in the budget's currency.
  - When an account changes so that a credit or debit card can't be on it, the account wins and the card is removed in the same undo step (WAL-1.3b).
  - A gift card at zero is offered to be put away. Its number and PIN are kept, with an unticked choice to erase them.
  - Nothing stored may depend on macOS, because Windows, web and mobile versions are planned.

### D95. How do loans, interest and part payments work?

- **Decision (Ryan, 2026-12-26):** docs/finance/loans.md and docs/finance/interest.md are the specs.
  - A tool people can reuse beats a first-class feature. Loans and interest get no new screens, and someone who pays rent never sees loans or lines.
  - Part payments, one date's own amount and bills with several lines are general bill tools, for paychecks too. Money coming into the budget gets the same "what was this for" question as money leaving it.
  - Interest on savings asks first, with Skip, Edit and Add. An account can have it added automatically. A figure the person enters is theirs.
  - A loan's balance stays the principal, with an estimate of what is owed today beside it. A loan nobody is paying gets its interest added every month without asking, unless interest isn't building. Added loan interest counts in Net Profit.
  - No interest is tracked for credit cards.
  - A home with its mortgage is a Net worth card filtered to both, with no link field and no page for a home.
  - After an Actual export, a partly paid date shows there as paid, and the export review says so.
  - Adding interest can be undone from the toast. Accounts shows how many accounts have interest waiting. "Update all values" has no Skip. "Are you paying again?" is asked once.
  - No captions that explain or reassure, and no notes at the foot of a page, beyond the one already there and the unpaid interest line.
- **Ryan, 2026-12-27:** a row a bill's own rule links clears only the dates its amount covers, oldest first, instead of every missed date. With one date waiting nothing changes. The rule is loans.md LN-5.10. It replaces this record's earlier line that such a row still cleared them all.
- **Ryan, 2026-12-29:** the unpaid interest in Loan details means everything unpaid just after the last payment, including interest we've already added. We show how much of it is already in the balance.
- **Ryan, 2026-12-29:** saving a loan's setup redoes our own estimates for past months, amounts and dates, even in a past year. Cleared entries and figures the person typed stay as they are.
- **Ryan, 2026-12-29:** the person sees each entry's old and new amount and date before saving, and nothing changes until they confirm.
- **Ryan, 2026-12-29:** Loan details opens by itself after someone adds a loan with a rate, once. It doesn't after an import, or when a rate is added to a loan that was already there.
- **Ryan, 2026-12-29:** a notice about something the person just did shows ahead of the bill reminder.
- **What it changes in bills that already work** (follows from the specs. Ryan had these described to him in plain words on 2026-12-27 and raised no objection. On 2026-12-29 he confirmed the three marked confirmed. He has not confirmed the others):
  - One Mark Paid pays the dates its amount covers, oldest first. It no longer clears every missed date. Confirmed by Ryan, 2026-12-29.
  - Post Today and Post for a date leave older missed dates waiting. Confirmed by Ryan, 2026-12-29.
  - A short Mark Paid on money going out starts on "still due".
  - Deleting a payment brings its date back. Confirmed by Ryan, 2026-12-29.
  - A late payment dated inside the next date's window moves that date and goes without the schedule id. The payment record links it instead.
  - A loan bill that has only ever posted as one transfer waits for its first Mark Paid.
  - Money from a loan can't be newly filed as income.
- **Supersedes:** docs/finance/bills.md BL-6 rule 8, decided item 1, and examples 4 and 16 as first written.

### D96. Can one button approve several suggestions?
- **Options:** a click on every change, as D87 has it / one button for a group of budget changes, with a check box on each / one button for a whole reply
- **Decision:** One button for a group. Two or more clean budget changes for one month from one reply share a card, with a row and a check box for each. The button applies the checked ones, all or none, as one undo step, and says how many. A change with a warning, a moved figure, a name to choose, a refusal, a large amount or an envelope that is already in the group keeps a card of its own, and so does anything that isn't a budget change. Nothing approves a whole reply. The rules are PROP-11 in docs/finance/proposals.md.
- **Date:** 2026-12-30 (Ryan)
- **Amends:** D87, decision 2 and "No AI change is applied without a per-change click".

## Process

### D90. Do contract PRs still need an Architect sign-off?
- **Options:** keep the Architect line on `contract` PRs / the reviewer checks the contract and its consumers
- **Decision:** The reviewer checks it. The merge bar no longer requires an `architect` line on any PR (PR #230), so the `architect-authored` label and D42/D48 have nothing left to decide. Work lands in milestone chunks: the Coverage Cowboy tests first, then one fix round, then the reviewer and the cowboy confirm the same head. Only real bugs and data-safety gaps block a merge; other findings go to the next chunk. Fred still signs `finance` PRs.
- **Date:** 2026-12-16
- **Superseded by D97** for the merge bar and Fred's sign-off. The reviewer still checks `contract` PRs.

### D97. Is there still a merge bar?
- **Options:** keep the `merge-bar` sign-off check / drop it and require only CI
- **Decision:** Drop it. The `merge-bar` workflow, its scripts and the sign-off lines are gone (PR #317), and `done`, the job that sums up CI, is the only required check on `dev` and `mega`. A PR merges when `done` passes and Ryan, or the agent he put in charge, says so. The code reviewer, the Coverage Cowboy and Fred are still there to ask, and nothing waits on their sign-off.
- **Date:** 2027-01-01 (Ryan)
- **Supersedes:** D22 and D27, the merge bar in D26, and the merge bar and Fred's sign-off in D90.
