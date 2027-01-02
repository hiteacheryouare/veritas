# Veritas

Veritas is a native Mac app for managing an individual's or household's finances. It budgets with envelopes and covers the rest of your money too: accounts, bills, paychecks, goals, reports, statements, forecasts, Wrapped, and Magic Money, the place where you connect an AI app to your budget. It is its own app with its own ideas. It also imports and exports Actual Budget's format with as little loss as possible, but that is a supported format and not the pitch. It runs fully offline. Windows and Linux ports come later, so the design system is built to travel.

Veritas is sure of its numbers. Every figure on screen comes from the Rust core, matches what Actual would compute, and is never rounded, guessed or decorated in the UI.

## How We Work

You own your work from start to finish. Read the code, decide how to build the change, refactor what it depends on, write the tests, and fix what you break. The codebase is the best guide to its own conventions, so follow what you find there. PLAN.md is the long-form plan; §5.4 is the glossary and the words in it are binding.

Stop and ask before you make a product decision:

- a kind of visual element the design system doesn't already have
- a new setting, or a change to what an existing one does
- a new dependency, a network call or a new entitlement
- anything that leaves the repository: a push to `mega`, a release, a published page

Branches: work happens on `ws/<name>` branches and merges into `dev` with a merge commit. A PR merges when CI passes and Ryan, or the agent he put in charge, says so. `mega` is the release branch and the GitHub default, and only a release merges `dev` into it.

## Rules

- **No business logic in Swift.** Numbers on screen come from the core.
- **The design system wins.** Build from `VeritasDesign` and the rules in `design/system.md`. Don't introduce pills, chips, tags, eyebrows, status dots, marquees, gradients as decoration or numbered 01/02/03 sections unless the design system already uses one in that spot.
- **Every word follows `.agents/VOICE.md`.** Veritas is "we", the reader is "you", and the app never says "I".
- **Money semantics go through Fred.** What counts as income, spending, debt paydown, savings or a tax category is his call, cited from `docs/finance/`.
- **Actual's behavior is the spec** for the file format and budget math. Check `reference/actual/` and the oracle, cite file:line, and never guess.
- **`fixtures/private/` is Ryan's real money.** Never open, commit, upload or quote it.
- **Veritas stays offline.** No network entitlement and nothing that phones home.
- Comments only for genuinely confusing code. No prose walls.
- Anything posted on GitHub starts with:
  > [!NOTE]
  > This content was created by an AI agent acting on behalf of Ryan.

## Where to Look

- `.agents/VOICE.md`: how Veritas sounds. Read it before you write any copy.
- `design/system.md`: the design system's rules, then `design/tokens.md`, `design/components.md`, `design/motion.md` and `design/layouts.md`.
- `PLAN.md`: architecture and glossary. `docs/adr/decisions.md` for past rulings.
- `.claude/agents/`: the team. When a job belongs to a specialist, hand it to them.
  - `ui-designer`: how it looks and moves
  - `content-writer`: every word a person reads, in the app and on the website. It runs on Opus 5.5 because Ryan prefers its writing. No other model writes user-facing copy.
  - `fred`: money semantics and financial claims
  - `code-reviewer` and `the-coverage-cowboy`: a second read and proof, when you want them

## Glossary

- **Envelope:** a category in the budget.
- **Move budget:** reassigning budgeted money between envelopes. Not a transaction.
- **Move money:** a paired transfer between two accounts.
- **Goal:** an envelope with a target, a lifecycle and an archive.
- **Bill:** money you expect to leave your accounts on a repeat. A one-time payment is a scheduled transaction unless the person files it as a bill.
- **Paycheck:** income you expect on a repeat. It is not a bill. One-time income is a scheduled transaction unless the person files it as a paycheck.
- **Automation:** a rule, or a transaction scheduled for later. An Actual schedule becomes a bill, a paycheck or a scheduled transaction.
- **Archive:** hide without touching history.
- **Debt paydown:** the principal part of a debt payment.
- **Wallet:** the page for every card you carry.
- **Card:** something in the Wallet. It is an account, or a face on one.
- **Gift card:** a card with its own balance that you spend down.
- **Transit card:** a card you reload and spend with one provider.
- **Put away:** close a used-up card. History stays and it can come back.
- **Set aside:** budget kept for what is on a card. Not a transaction.
- **Magic Money:** every AI feature in one place: connecting an AI app, and Suggestions.
- **Suggestions:** changes an AI app sends back, which the person approves or dismisses.
- **Wrapped:** the year-end story of a budget.
