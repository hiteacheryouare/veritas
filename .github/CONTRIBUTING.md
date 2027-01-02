# Contributing to Veritas

Pull requests are welcome. These guidelines govern every contribution to the Veritas repository, whether it was written by a person, by an AI agent or by both, and a contribution that does not follow them will not be merged.

## 1. The Repository

- `apps/`: the apps, one folder for each platform, and the website in `apps/docs`
- `crates/`: the Rust core, which computes every figure and reads and writes every file format
- `contracts/`: the interface between the core and the apps
- `design/`: the design system and the brand
- `docs/`: decisions, file format notes, and the money rules in `docs/finance/`
- `fixtures/synthetic/`: made-up budgets and bank files for tests and bug reports
- `tools/` and `xtask/`: test tooling and the build and check commands

`AGENTS.md` at the root of the repository sets out how the project is run, and `PLAN.md` holds the architecture and the glossary. Read both before you begin a large change.

## 2. Governance

Veritas is owned by Lattice & Company.

Ryan Mullin serves as Lead Developer and holds sole and final authority over the product's direction, technical decisions, releases and contributor access. This authority is not subject to vote, consensus or appeal, except as the Lead Developer may permit.

Contributing to the repository confers no governance rights.

## 3. Branches and Releases

The repository follows Git flow:

- `mega` is the main branch and the default branch on GitHub. Pushing to it publishes the website.
- `dev` is the integration branch.

Every pull request shall target `dev`, from a branch of any name. Pull requests are merged with a merge commit, so every commit in a pull request is kept. Direct commits to `mega` are prohibited, and `mega` receives changes only when a release merges `dev` into it.

Only the Lead Developer, or a person the Lead Developer designates, may cut a release.

## 4. Development Environment

Veritas needs Xcode 27, [rustup](https://rustup.rs) and Node.js 24. The Rust toolchain is pinned in `rust-toolchain.toml` and rustup installs it on first use. The Node version is pinned in `.nvmrc`.

```bash
cargo xtask reference      # clone the pinned Actual Budget checkout into reference/actual
cargo xtask oracle setup   # install the pinned Actual engine used by the differential tests
cargo xtask app            # build the app into target/xcode
```

For the website:

```bash
cd apps/docs
npm ci
npm test && npm run lint && npm run check && npm run build
```

Dependencies stay inside the project. A contribution shall not rely on a tool installed globally beyond the ones listed above.

## 5. Verification

`cargo xtask ci` runs every check: formatting, Clippy with warnings denied, the Rust tests, the script tests, the Swift package tests, and a Debug and a Release build of the app. Before you open a pull request, run the checks your change can affect.

CI on a pull request runs the jobs that its changed files can affect, and every job that runs shall pass. A push to `dev` or `mega` runs all of them.

A test that fails because the code under test is wrong stays failing until the code is fixed. It shall not be skipped, loosened or deleted to land a change.

## 6. Proof

Every pull request proves that it works.

- **Tests.** A change in behavior comes with tests that use it the way a person would: open a sample budget, take the action and check the result. A test that only confirms that a function was called, or that a framework works, is not proof.
- **Screenshots.** A change that looks different in any way comes with screenshots of the before and after, in light and dark appearance wherever both are affected. Take them from a sample budget in `fixtures/synthetic/`.

## 7. Rules Every Change Follows

- **Money comes from the core.** Every figure a person sees is computed in Rust. The apps and the website display figures and never compute them.
- **Actual Budget's behavior is the specification** for the Actual file format and the budget math. A change to either cites the Actual source in `reference/actual/` by file and line, and the differential tests check it against Actual's own engine.
- **Money rules live in `docs/finance/`.** A change to what counts as income, spending, debt paydown, savings or a tax category cites the rule it follows, or changes that rule in the same pull request.
- **The design system governs the interface.** Build from the `VeritasDesign` components and follow the rules in `design/system.md`.
- **Words follow `.agents/VOICE.md`.** Veritas speaks as "we" and addresses the reader as "you", and features are called by the names in the glossary in `AGENTS.md`.
- **Comments are for code that would otherwise confuse.** Well-named code does not need a comment to explain it.
- Every screen supports light and dark appearance, VoiceOver and the keyboard.

## 8. Ask First

The following require the Lead Developer's agreement before a pull request is opened. Ask in an issue or in [Discussions](https://github.com/hiteacheryouare/veritas/discussions).

- **A new dependency.** This covers a Rust crate, a Swift package, an npm package or a tool the build needs. Only permissively licensed code may be added or ported, and ported code is credited in `THIRD_PARTY_NOTICES.md`.
- **Network access.** Veritas works offline. Any network connection, network entitlement or request to a server, in the app or in the Magic Money helper, needs agreement first.
- **A new kind of interface element.** If the design system does not already have the element in that spot, propose it before building it.

## 9. Scope of Changes

A pull request contains what its stated purpose requires, including any refactor that purpose depends on. Unrelated clean-up, speculative abstraction and features built for an anticipated need belong in a separate pull request or an issue.

## 10. Financial Data

Never attach, commit or paste a real budget, export, bank file, statement or screenshot of real accounts, whether in a pull request, an issue, a comment or a test fixture. Reproduce a problem with the sample budgets and bank files in `fixtures/synthetic/`, or with figures made up for the purpose.

## 11. Features

A new feature may go straight to a pull request, without an issue first. The guidelines above still apply, including the items in section 8 that need agreement first. A feature that is not accepted may be closed with a short explanation.

## 12. Pull Requests

Every pull request shall:

- target `dev`
- pass the CI jobs that run on it
- include the proof that section 6 describes
- say what changed and how it was checked, using the pull request template

The Lead Developer may close any pull request without merging it.

## 13. Commits

Commit titles are short, plain English sentences, such as "Show the lender on loan rows". Conventional-commit prefixes such as `feat:` are not used. A body is required whenever the reason for a change is not evident from the diff, and it explains why the change was made rather than which files changed.

## 14. AI-Assisted Contributions

Contributions written with the help of an AI agent are welcome on the following conditions:

- The person who opens a pull request, issue or comment answers for every line of it, whoever or whatever wrote it.
- Agents are bound by these guidelines and by `AGENTS.md`.
- A pull request, issue or comment written with an agent opens with this note:

  ```md
  > [!NOTE]
  > This content was created by an AI agent acting on behalf of <your name>.
  ```

- The `robotic` label is added automatically to any pull request or issue that carries the note, or that ticks the "Made with an AI agent" box in the pull request template or an issue form.
- Bulk or unreviewed agent-generated pull requests are prohibited and will be closed.

## 15. Prohibited Contributions

The following will be rejected:

- **Anything that locks Veritas to one platform.** The core, the budget file and everything stored in it shall work the same on every platform. Code that belongs to one operating system lives in that platform's app under `apps/`, never in the core, and the budget file shall never depend on one platform's key store, database or file format.
- **Real financial data.** A real budget, export, bank file, statement, account number or screenshot of real accounts, anywhere in the repository or its issues.
- **Money math outside the core.** A figure computed in Swift, in JavaScript, on the website or anywhere other than the Rust core.
- Direct changes to `mega`.

Repeated violations may result in the removal of repository access.

## 16. Reporting Problems

Bugs, feature requests and import or export problems go in [issues](https://github.com/hiteacheryouare/veritas/issues/new/choose), using the matching form. Ideas and questions go to [Discussions](https://github.com/hiteacheryouare/veritas/discussions). A vulnerability is reported privately, as the [security policy](SECURITY.md) describes, and never in a public issue.

## 17. License

By contributing, you agree that your contribution is licensed under the ISC License that covers Veritas.

## 18. Final Authority

Lattice & Company and the Lead Developer reserve full discretion over branch protection, merge approval, release timing, contributor access and these guidelines, which may be amended at any time.

Participation in this repository constitutes acceptance of these guidelines and of the [Code of Conduct](CODE_OF_CONDUCT.md).
