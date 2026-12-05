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
