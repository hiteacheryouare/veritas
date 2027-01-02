<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../design/brand/svg/lockup-horizontal-white-on-dark.svg">
  <img alt="Veritas" src="../design/brand/svg/lockup-horizontal-primary-on-light.svg" width="320">
</picture>

<br />

**Own Your Finances**

<br />

[![CI](https://github.com/hiteacheryouare/veritas/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/hiteacheryouare/veritas/actions/workflows/ci.yml)
![Version](https://img.shields.io/badge/version-1.0.0--alpha--5-brightgreen)
![License](https://img.shields.io/github/license/hiteacheryouare/veritas)

![Swift](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Liquid%20Glass-0A84FF?logo=swift&logoColor=white)
![Rust](https://img.shields.io/badge/Rust-1.99-000000?logo=rust&logoColor=white)
![SQLite](https://img.shields.io/badge/SQLite-bundled-003B57?logo=sqlite&logoColor=white)
![Astro](https://img.shields.io/badge/Astro-7-BC52EE?logo=astro&logoColor=white)
![Bootstrap](https://img.shields.io/badge/Bootstrap-6-7952B3?logo=bootstrap&logoColor=white)

![Stars](https://img.shields.io/github/stars/hiteacheryouare/veritas?logo=github)
![Forks](https://img.shields.io/github/forks/hiteacheryouare/veritas?logo=github)
![Issues](https://img.shields.io/github/issues/hiteacheryouare/veritas?logo=github)
![Last Commit](https://img.shields.io/github/last-commit/hiteacheryouare/veritas?logo=git&logoColor=white)

</div>

---

Veritas is an app for managing your money. It budgets with envelopes and keeps track of everything around the budget: your accounts, the bills and paychecks you expect, the goals you're saving for, and where your money is headed. It works offline.

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../apps/docs/src/assets/screenshots/budget-dark.png">
    <img src="../apps/docs/src/assets/screenshots/budget-light.png" alt="The Budget page of a sample budget, with To Budget at the top and envelope groups showing budgeted, spent and available amounts" width="790">
  </picture>
</div>

## Features

- **Budget:** Envelopes in groups with To Budget at the top, one month or several side by side, and Move budget whenever plans change
- **Accounts:** A register for every account, on budget or off, with Move money between them, interest and loans
- **Bills and paychecks:** The money you expect to leave and arrive on a repeat, with what's coming up and what was missed
- **Goals:** A target on an envelope, with progress, pace and an archive for the goals you finish
- **Reports:** Dashboards and custom reports, Net profit, Money flow, Statements, a Tax summary and Monte Carlo analysis
- **Forecast:** Where your balances are headed based on your recent months, plus What-ifs that try out a change, like a raise or a big purchase, without touching your budget
- **Magic Money:** Connect an AI app on your device to a budget, choose what it can see, and approve or dismiss each change it suggests

Veritas imports from Actual Budget, YNAB, Mint, Monarch and Copilot, reads bank files in OFX, QFX, QIF and CSV, and exports to Actual Budget, YNAB, JSON, CSV and OFX. Veritas is an independent project and isn't affiliated with any of those apps.

## Download

Veritas isn't out yet. You can build it from source below.

## Development

**Requires:** Xcode 27, [rustup](https://rustup.rs) and Node.js 24. The Rust toolchain is pinned in `rust-toolchain.toml` and installs on first use, and the Node version is pinned in `.nvmrc`.

```bash
git clone https://github.com/hiteacheryouare/veritas
cd veritas
cargo xtask reference      # clone the pinned Actual Budget checkout the tests compare against
cargo xtask oracle setup   # install the pinned Actual engine the differential tests drive
cargo xtask app            # build the app into target/xcode
```

| Command | Description |
|---|---|
| `cargo xtask app` | Build the app (Debug) |
| `cargo xtask app-release` | Build the app (Release) |
| `cargo xtask app-test` | Run the app's UI tests |
| `cargo xtask bindings` | Build the core and regenerate its Swift bindings |
| `cargo xtask ci` | Run every check CI runs, plus the app build |
| `cargo test --workspace` | Run the core's tests |
| `cd apps/docs && npm ci && npm run build` | Build the website |

Before you contribute, read the [contribution guidelines](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md). To report a vulnerability, follow the [security policy](SECURITY.md). Ideas and questions go to [Discussions](https://github.com/hiteacheryouare/veritas/discussions).

## Architecture

```
apps/
  macos/            → The macOS app: a thin Xcode project over two Swift packages
    Packages/
      VeritasKit/   → The core's Swift bindings, models, copy and the design system
      VeritasMacUI/ → The SwiftUI screens
  docs/             → The website, with the guide and the Learn articles (Astro)
crates/             → The Rust core: budget math, file formats, reports, forecasts
                      and the Magic Money helper
contracts/          → The interface between the core and the apps
design/             → The design system, brand and mockups
docs/               → Decisions, file format notes and the money rules
fixtures/synthetic/ → Made-up sample budgets and bank files for tests and bug reports
tools/              → Test tooling, including the harness that drives Actual's own engine
xtask/              → Build and check commands
```

Every figure on screen comes from the Rust core. The app draws it and never computes money on its own.

## License

ISC © [Ryan Mullin](https://github.com/hiteacheryouare), [Lattice & Company](https://github.com/latticeandcompany), and contributors

---

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../design/brand/lattice/lattice-and-company-horizontal-white.svg">
  <img alt="Lattice &amp; Company" src="../design/brand/lattice/lattice-and-company-horizontal-black.svg" width="240">
</picture>

<br />
<br />

<sub>Veritas is a <a href="https://latticeandcompany.github.io">Lattice &amp; Company</a> project, built and maintained by <a href="https://hiteacheryouare.github.io">Ryan Mullin</a>.</sub>

</div>
