# Veritas

Veritas is an app for managing your money. It's built to help people make their own financial decisions. Whatever they decide, right or wrong, is their call. Veritas's job is to give them correct information and the tools to act on it. It budgets with envelopes and covers the rest too: accounts, bills, paychecks, goals, reports, statements, forecasts and Magic Money.

The Rust core does every calculation and reads and writes every file. A front end only draws what the core gives it and sends back what the person did.

## Ask first

- anything a person sees or reads: a new screen, a new kind of visual element, copy, a website page
- a new dependency, a network call or a new entitlement

## Rules

- **Every figure comes from the core.** A front end never computes money, dates or totals on its own.
- **Nothing is tied to one operating system.** Storage, secrets and logic work the same on every platform. An OS feature can only be an optional shortcut on top.
- **Veritas works without an internet connection or an account.** Nothing sends data anywhere the person didn't choose.
- **Actual Budget interop is exact.** Veritas reads and writes Actual's format and matches its budget math. Where they could differ, Actual's behavior decides: cite `reference/actual/` by file and line and check it against the oracle. Each new Actual release gets checked for changes. Veritas is its own product, so never describe it as a replacement for Actual.
- **The design system wins.** Build from `VeritasDesign` and `design/`.
- **Money semantics go through Fred.** What counts as income, spending, debt paydown, savings or a tax category is his call, cited from `docs/finance/`.
- **`fixtures/private/` is real money.** Never open, commit, upload or quote it.

## Branches

`dev` is the integration branch and `mega` is the main branch. Changes reach `dev` through pull requests merged with a merge commit, and CI's `done` check is the only one a merge needs. Only a release merges `dev` into `mega`, and pushing to `mega` publishes the website.

## Where to Look

- `docs/glossary.md`: the words Veritas uses. They're binding in code and in copy.
- `.agents/VOICE.md`: how Veritas sounds.
- `design/`: the design system.
- `docs/finance/`: the money rules.
- `.claude/agents/`: the specialists. Fred for money, `ui-designer` for how it looks and moves, `content-writer` for every word a person reads. Before merge, `code-reviewer` reviews and `the-coverage-cowboy` proves it works.
