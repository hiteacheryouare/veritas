# Third-party notices

Veritas ports algorithms from Actual Budget. Each ported module is listed below
with the Actual source it derives from. Actual is distributed under the following
license.

## Actual Budget

Source: https://github.com/actualbudget/actual (pinned to v26.12.0)

```
Copyright James Long

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

### Ported modules

| Veritas | Actual source |
|---|---|
| `crates/veritas-engine/src/arithmetic.rs` | `packages/loot-core/src/shared/arithmetic.ts`; `currencyToAmount` and `getNumberFormat` in `packages/loot-core/src/shared/util.ts` |
| `crates/veritas-engine/src/amount_field.rs` | `amountToInteger` in `packages/loot-core/src/shared/util.ts`; `forEdit` in `packages/desktop-client/src/hooks/useFormat.ts`; the single-operator rule in `InputValue`, `packages/desktop-client/src/components/table.tsx` |
| `crates/veritas-engine/src/envelope.rs` | `packages/loot-core/src/server/budget/envelope.ts`; `createAllBudgets`, `getBudgetRange` and the `sum-amount` query in `packages/loot-core/src/server/budget/base.ts` |
| `budget_months` in `crates/veritas-ffi/src/budget.rs`; `focusIndex` in `apps/macos/Packages/VeritasKit/Sources/VeritasKit/BudgetMonthCount.swift` | the `latestStartMonth` clamp and the `0` key's place for this month in an envelope budget, in `packages/desktop-client/src/components/budget/DynamicBudgetTable.tsx` |
| `crates/veritas-engine/tests/arithmetic.rs`, `crates/veritas-engine/tests/fixtures/actual-arithmetic-vectors.json` | `packages/loot-core/src/shared/arithmetic.test.ts` (test vectors), and outputs of the Actual code above |
| `apps/macos/Packages/VeritasKit/Sources/VeritasKit/Rules/RuleWords.swift` | `friendlyOp` and `mapField` in `packages/desktop-client/src/util/rule.ts` |
| `crates/veritas-rules/src/choices.rs` | `TYPE_INFO`, `FIELD_INFO` and `getValidOps` in `packages/loot-core/src/shared/rules.ts`; `conditionFields`, `getActionFields`, `getSplitActionFields` and the action op list in `packages/desktop-client/src/components/rules/RuleEditor.tsx`; `getAllocationMethods` in `packages/desktop-client/src/util/rule.ts` |
| `crates/veritas-session/src/tags.rs` | `createTag`, `deleteTag` and `updateTag` in `packages/loot-core/src/server/tags/app.ts`; `parseTagsInWord` and `parseNotes` (tags only) in `packages/desktop-client/src/notes/linkParser.ts`, with the tag cases of `linkParser.test.ts`; `getCurrentWordRange` in `packages/desktop-client/src/hooks/useCurrentWordRange.ts`; the suggestion list and `handleSelect` in `packages/desktop-client/src/components/autocomplete/TagAutocomplete.tsx` and `useFilteredTags` in `packages/desktop-client/src/hooks/useTags.ts` |
| `crates/veritas-reports/src/filter.rs` | `conditionsToAQL` in `packages/loot-core/src/server/transactions/transaction-rules.ts`; the AQL compiler's null rules in `packages/loot-core/src/server/aql/compiler.ts` |
| `crates/veritas-reports/src/report_query.rs` | `makeQuery` and `getLiveRange` in `packages/desktop-client/src/components/reports` |
| `crates/veritas-reports/src/report_eval.rs` | `createCustomSpreadsheet`, `recalculate`, `filterHiddenItems`, `filterEmptyRows`, `trimIntervals` and `sortData` in `packages/desktop-client/src/components/reports` |
| `crates/veritas-reports/src/custom_report.rs`, `crates/veritas-reports/src/dashboard.rs`, `crates/veritas-reports/src/widget_meta.rs` | the custom report and dashboard models and handlers in `packages/loot-core/src/server/reports/app.ts` and `packages/loot-core/src/server/dashboard/app.ts` |
| `crates/veritas-reports/src/json.rs` | the `JSON.stringify` output Actual's report and widget columns store |
| `crates/veritas-reports/src/widgets/mod.rs` | the card components and spreadsheets in `packages/desktop-client/src/components/reports` |
| `crates/veritas-reports/src/widgets/time_frame.rs` | `calculateTimeRange` and `calculateSpendingReportTimeRange` in `packages/desktop-client/src/components/reports/reportRanges.ts` |
| `crates/veritas-reports/src/widgets/summary.rs` | `packages/desktop-client/src/components/reports/reports/SummaryCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/summary-spreadsheet.ts` |
| `crates/veritas-reports/src/widgets/calendar.rs` | `packages/desktop-client/src/components/reports/reports/CalendarCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/calendar-spreadsheet.ts` |
| `crates/veritas-reports/src/widgets/age_of_money.rs` | `packages/desktop-client/src/components/reports/reports/AgeOfMoneyCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/age-of-money-spreadsheet.ts` |
| `crates/veritas-reports/src/widgets/budget_analysis.rs` | `packages/desktop-client/src/components/reports/reports/BudgetAnalysisCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/budget-analysis-spreadsheet.ts` |
| `crates/veritas-reports/src/widgets/crossover.rs` | `packages/desktop-client/src/components/reports/reports/CrossoverCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/crossover-spreadsheet.ts` |
| `crates/veritas-reports/src/widgets/cash_flow.rs` | `simpleCashFlow` in `packages/desktop-client/src/components/reports/spreadsheets/cash-flow-spreadsheet.tsx` |
| `crates/veritas-reports/src/widgets/net_worth.rs` | `packages/desktop-client/src/components/reports/reports/NetWorthCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/net-worth-spreadsheet.ts`, and the stacked order and colors in `packages/desktop-client/src/components/reports/graphs/NetWorthGraph.tsx` |
| `crates/veritas-reports/src/widgets/spending.rs` | `packages/desktop-client/src/components/reports/reports/SpendingCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/spending-spreadsheet.ts`, `packages/desktop-client/src/components/reports/spendingAverageRange.ts` |
| `crates/veritas-reports/src/widgets/sankey.rs` | `packages/desktop-client/src/components/reports/reports/SankeyCard.tsx`, `packages/desktop-client/src/components/reports/spreadsheets/sankey-spreadsheet.ts`, `topNNodes` in `packages/desktop-client/src/components/reports/reports/Sankey.tsx` |
| `crates/veritas-reports/src/widgets/forecast.rs` | the `forecast/generate` handler in `packages/loot-core/src/server/forecast` |
| `crates/veritas-reports/src/widgets/balance_forecast.rs` | `packages/desktop-client/src/components/reports/reports/BalanceForecastCard.tsx`, `packages/desktop-client/src/components/reports/reports/balanceForecastChartData.ts` |
| `crates/veritas-reports/src/widgets/monte_carlo/` (`mod.rs`, `config.rs`, `simulation.rs`, `investment.rs`, `detail.rs`, `history.rs`, and `mulberry32` in `js.rs`) | `packages/desktop-client/src/components/reports/reports/monte-carlo/MonteCarloCard.tsx`, `monteCarloSimulation.ts`, `monteCarloHistoricalReturns.ts` and `useResolvedMonteCarloConfig.ts`; `accountBalance` in `packages/desktop-client/src/spreadsheet/bindings.ts` |
| `crates/veritas-reports/src/widgets/formula/mod.rs`, `crates/veritas-reports/src/widgets/formula/engine.rs` | `packages/desktop-client/src/components/reports/reports/FormulaCard.tsx`, `FormulaResult.tsx`, and the query and budget plumbing of `packages/desktop-client/src/hooks/useFormulaExecution.ts` (not its formula engine, D75) |
| `crates/veritas-reports/src/widgets/formula/months.rs` | `_parse` in `packages/loot-core/src/shared/months.ts` |
| `crates/veritas-reports/src/widgets/formula/functions.rs` (QUERY, QUERY_EXTRACT_CATEGORIES, QUERY_EXTRACT_TIMEFRAME_START and _END, BUDGET_QUERY only; the rest of the formula engine is clean-room, D75) | `query`, `queryExtractCategories`, `queryExtractTimeframeStart`, `queryExtractTimeframeEnd`, `budgetQuery`, `categoryRangeToIds` and `createBudgetQueryPrefetchKey` in `packages/loot-core/src/shared/formulas/customFunctions.ts` |
| `tools/actual-oracle/src/widgets.ts` (test tooling, not shipped) | verbatim copies of `simpleCashFlow`, the non-React flow of `useFormulaExecution.ts`, `topNNodes` and `getDefaultLayerRange` from `Sankey.tsx`, and the stacked order of `NetWorthGraph.tsx` |

## recharts

`node_value` in `crates/veritas-reports/src/widgets/sankey.rs` ports the node value of `getNodesTree` in recharts' `src/chart/Sankey.tsx` (https://github.com/recharts/recharts), which Actual's Sankey graph prints under each node, and `withRechartsValues` in `tools/actual-oracle/src/widgets.ts` (test tooling, not shipped) copies it. recharts is distributed under the following license.

```
The MIT License (MIT)

Copyright (c) 2015-present recharts

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## fdlibm

`crates/veritas-reports/src/widgets/monte_carlo/fdlibm.rs` ports `__ieee754_log`, `__kernel_cos`, `__kernel_sin`, `__ieee754_rem_pio2` and `cos` from fdlibm as V8 adapts it in `src/base/ieee754.cc`, so the Monte Carlo card's random draws match Actual's to the bit. fdlibm's notice, as V8 keeps it:

```
====================================================
Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.

Developed at SunSoft, a Sun Microsystems, Inc. business.
Permission to use, copy, modify, and distribute this
software is freely granted, provided that this notice
is preserved.
====================================================
```

## V8

The same file follows V8's adaptation of fdlibm. "The original source code covered by the above license above has been modified significantly by Google Inc. Copyright 2016 the V8 project authors. All rights reserved." V8 is distributed under the following license.

```
Copyright 2014, the V8 project authors. All rights reserved.
Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above
      copyright notice, this list of conditions and the following
      disclaimer in the documentation and/or other materials provided
      with the distribution.
    * Neither the name of Google Inc. nor the names of its
      contributors may be used to endorse or promote products derived
      from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## Bootstrap Icons

Source: https://github.com/twbs/icons, the `coin` icon (`brand/coin.svg`)

The Veritas coin (`design/brand/`, `apps/macos/Veritas/AppIcon.icon`, and `BrandArtwork.swift` in VeritasDesign) is drawn after this icon's ring, inner ring and dollar sign. `tools/brand/build-brand.swift` redraws its geometry.

```
The MIT License (MIT)

Copyright (c) 2019-2024 The Bootstrap Authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## argon2, chacha20poly1305 and zeroize

`crates/veritas-vault` uses these to encrypt a gift or transit card's number and PIN, and to wipe them from memory (D94):

- argon2 0.6.0: https://github.com/RustCrypto/password-hashes
- chacha20poly1305 0.11.0: https://github.com/RustCrypto/AEADs
- zeroize 1.9.1: https://github.com/RustCrypto/utils

They bring these crates with them:

- aead 0.6.1: https://github.com/RustCrypto/traits
- base64ct 1.8.3: https://github.com/RustCrypto/formats
- blake2 0.11.0: https://github.com/RustCrypto/hashes
- block-buffer 0.12.2: https://github.com/RustCrypto/utils
- cfg-if 1.0.5: https://github.com/rust-lang/cfg-if
- chacha20 0.10.2: https://github.com/RustCrypto/stream-ciphers
- cipher 0.5.3: https://github.com/RustCrypto/traits
- cmov 0.5.4: https://github.com/RustCrypto/utils
- cpufeatures 0.3.1: https://github.com/RustCrypto/utils
- crypto-common 0.2.2: https://github.com/RustCrypto/traits
- ctutils 0.4.9: https://github.com/RustCrypto/utils
- digest 0.11.3: https://github.com/RustCrypto/traits
- getrandom 0.4.3: https://github.com/rust-random/getrandom
- hybrid-array 0.4.16: https://github.com/RustCrypto/hybrid-array
- inout 0.2.6: https://github.com/RustCrypto/utils
- libc 0.2.191: https://github.com/rust-lang/libc
- poly1305 0.9.1: https://github.com/RustCrypto/universal-hashes
- rand_core 0.10.1: https://github.com/rust-random/rand_core
- typenum 1.20.1: https://github.com/paholg/typenum
- universal-hash 0.6.1: https://github.com/RustCrypto/traits

Each is offered under MIT or Apache-2.0 and is used under the MIT license:

```
Copyright (c) 2021-2026 The RustCrypto Project Developers (argon2)
Copyright (c) 2019-2026 The RustCrypto Project Developers (chacha20poly1305)
Copyright (c) 2018-2026 The RustCrypto Project Developers (zeroize)
Copyright (c) 2019-2026 The RustCrypto Project Developers (aead)
Copyright (c) 2019 MobileCoin, LLC (aead)
Copyright (c) 2014 Steve "Sc00bz" Thomas (steve at tobtu dot com) (base64ct)
Copyright (c) 2021-2025 The RustCrypto Project Developers (base64ct)
Copyright (c) 2017-2026 The RustCrypto Project Developers (blake2)
Copyright (c) 2017 Artyom Pavlov (blake2)
Copyright (c) 2015-2016 The blake2-rfc Developers, Cesar Barros (blake2)
Copyright (c) 2018-2025 The RustCrypto Project Developers (block-buffer)
Copyright (c) 2014 Alex Crichton (cfg-if)
Copyright (c) 2019-2026 The RustCrypto Project Developers (chacha20)
Copyright (c) 2016-2025 RustCrypto Developers (cipher)
Copyright (c) 2022-2026 The RustCrypto Project Developers (cmov)
Copyright (c) 2020-2026 The RustCrypto Project Developers (cpufeatures)
Copyright (c) 2021-2026 RustCrypto Developers (crypto-common)
Copyright (c) 2025-2026 The RustCrypto Project Developers (ctutils)
Copyright (c) 2017-2025 RustCrypto Developers (digest)
Copyright (c) 2017 Artyom Pavlov (digest)
Copyright (c) 2018-2026 The rust-random Project Developers (getrandom)
Copyright (c) 2014 The Rust Project Developers (getrandom)
Copyright (c) 2022-2026 The RustCrypto Project Developers (hybrid-array)
Copyright (c) 2022-2025 The RustCrypto Project Developers (inout)
Copyright (c) 2022 Artyom Pavlov (inout)
Copyright (c) The Rust Project Developers (libc)
Copyright (c) 2015-2026 The RustCrypto Project Developers (poly1305)
Copyright (c) 2018-2026 The Rand Project Developers (rand_core)
Copyright (c) 2014 Paho Lurie-Gregg (typenum)
Copyright (c) 2019-2025 RustCrypto Developers (universal-hash)

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
```

## rusqlite, zip, chrono and serde

The core is built on these crates:

- rusqlite 0.41.1, with libsqlite3-sys 0.39.1: https://github.com/rusqlite/rusqlite, which reads and writes the budget's SQLite database. It builds SQLite itself into the core, and SQLite is in the public domain (https://sqlite.org/copyright.html).
- zip 9.5.0: https://github.com/zip-rs/zip2, which reads and writes Actual's export files and Veritas's backups.
- chrono 0.4.45: https://github.com/chronotope/chrono, for dates.
- serde 1.0.229: https://github.com/serde-rs/serde, for the data the core reads and writes.

chrono and serde are offered under MIT or Apache-2.0 and are used under the MIT license. rusqlite, libsqlite3-sys and zip are offered under MIT. serde's license file has no copyright line.

```
Copyright (c) 2014 The rusqlite developers (rusqlite, libsqlite3-sys)
Copyright (c) 2014 Mathijs van de Nes (zip)
Copyright (c) 2014, Kang Seonghoon (chrono)

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
```

## UniFFI

Source: https://github.com/mozilla/uniffi-rs, version 0.32.2 (`uniffi` and the `uniffi_*` crates). It connects the Rust core to the Swift app, and the Swift file it generates (`VeritasCore.swift`) is built into the app. Veritas uses it unmodified. UniFFI is distributed under the Mozilla Public License, version 2.0, whose text is at https://mozilla.org/MPL/2.0/, and its source is available at the address above.

## rmcp

Source: https://github.com/modelcontextprotocol/rust-sdk, version 3.12.1, linked into the `veritas-mcp` helper only (`Veritas.app/Contents/MacOS/veritas-mcp`, D87). It brings `tokio`, `futures`, `schemars`, `tracing`, `jiff` and smaller crates into that binary, each under MIT, Apache-2.0, Zlib or the Unlicense, all permissive (`cargo tree -p rmcp -e normal -f '{p} {l}'` lists them). rmcp is distributed under the following license.

```
The MCP project is undergoing a licensing transition from the MIT License to the Apache License, Version 2.0 ("Apache-2.0"). All new code and specification contributions to the project are licensed under Apache-2.0. Documentation contributions (excluding specifications) are licensed under CC-BY-4.0.

Contributions for which relicensing consent has been obtained are licensed under Apache-2.0. Contributions made by authors who originally licensed their work under the MIT License and who have not yet granted explicit permission to relicense remain licensed under the MIT License.

No rights beyond those granted by the applicable original license are conveyed for such contributions.

---

                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to the Licensor for inclusion in the Work by the copyright
      owner or by an individual or Legal Entity authorized to submit on behalf
      of the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

---

MIT License

Copyright (c) 2024-2025 Model Context Protocol a Series of LF Projects, LLC.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

Creative Commons Attribution 4.0 International (CC-BY-4.0)

Documentation in this project (excluding specifications) is licensed under
CC-BY-4.0. See https://creativecommons.org/licenses/by/4.0/legalcode for
the full license text.
```

## Hanken Grotesk

The website (`apps/docs`) bundles the Latin subset of Hanken Grotesk as a variable WOFF2 file, `apps/docs/src/assets/fonts/hanken-grotesk-latin-variable.woff2`, as served by Google Fonts (fonts.gstatic.com, v12). Source: https://github.com/marcologous/hanken-grotesk

```
Copyright 2021 The Hanken Grotesk Project Authors (https://github.com/marcologous/hanken-grotesk)


This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
http://scripts.sil.org/OFL


-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded, 
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
```
