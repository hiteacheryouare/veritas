import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Forecast (R-FC-1, R-FC-2, R-FC-4, design/mockups/forecast.html): net worth at
/// the chosen horizon with its band and the core's band label, the chart,
/// the compare against up to 3 what-ifs, and below them goal ETAs
/// and the lists the forecast is built from.
struct ForecastScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: ForecastModel
	@State private var whatIfs: WhatIfsModel
	@State private var isAddingWhatIf = false
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: ForecastModel? = nil, whatIfs: WhatIfsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? ForecastModel(workspace: workspace))
		_whatIfs = State(initialValue: whatIfs ?? WhatIfsModel(workspace: workspace))
	}

	private var hasHistory: Bool { model.forecast?.bandMethod != .noHistory }

	var body: some View {
		PageScaffold(explainer: hasHistory ? model.forecast.flatMap { ForecastWords.explainer($0.bandMethod) } : nil) {
			if let forecast = model.forecast, hasHistory {
				ForecastSummary(model: model, forecast: forecast)
			}
		} sections: {
			if let forecast = model.forecast, hasHistory {
				NetWorthForecastChart(model: model, forecast: forecast)
					.padding(Spacing.s4)
					.padding(.trailing, Spacing.s3)
					.cardSurface()
				CompareSection(model: model) { isAddingWhatIf = true }
				if !forecast.baseline.goalEtas.isEmpty {
					GoalEtaSection(model: model)
				}
				ForecastLists(workspace: workspace, model: model, forecast: forecast)
			}
		}
		.dimsWhileReloading(model.isLoading && model.forecast != nil)
		.loads(model.forecast == nil, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if model.failure == nil, model.forecast != nil, !hasHistory {
				EmptyState(ForecastWords.noHistory, symbol: "chart.line.uptrend.xyaxis", message: ForecastWords.noHistoryMessage) {}
					.containerIdentifier("forecast.noHistory")
			}
		}
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.pageSwallowsArrows()
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Picker("Horizon", selection: $model.horizon) {
					ForEach(ForecastModel.horizons, id: \.self) { Text("\($0) months").tag($0) }
				}
				.segmentedChoice()
				.accessibilityIdentifier("forecast.horizon")
			}
		}
		.takeover(isPresented: $isAddingWhatIf, size: .medium) {
			NewWhatIfSheet(model: whatIfs)
		}
		.task(id: ReloadKey(changeCount: workspace.changeCount, compared: workspace.comparedScenarios)) {
			await model.load()
		}
		.task { await whatIfs.load() }
		.containerIdentifier("screen.forecast")
	}
}

private struct ReloadKey: Hashable {
	let changeCount: Int
	let compared: [String]
}

/// Net worth at the horizon and its likely range. What the range is and what it
/// leaves out wait in Details; what the forecast can't count is said beside the figure.
private struct ForecastSummary: View {
	let model: ForecastModel
	let forecast: Forecast

	private var words: ForecastWords { ForecastWords(format: model.format) }

	private var context: (text: String, warns: Bool)? {
		if let month = model.belowZero { return (ForecastWords.belowZero(month), true) }
		return (forecast.notForecastNote ?? model.lowest.map(words.lowest)).map { ($0, false) }
	}

	private var notes: [String] {
		[forecast.bandLabel]
			+ [context?.text == forecast.notForecastNote ? nil : forecast.notForecastNote, forecast.assetPurchaseNote, model.assetValueNote].compactMap(\.self)
			+ ForecastWords.limits(forecast.bandMethod, valuedAccounts: model.assetValueNote != nil)
	}

	var body: some View {
		if let point = model.selected {
			PageSummary(Screen.forecast.title, .lead(
				SummaryFigure(
					id: "forecast.hero", label: ForecastWords.netWorth(in: point.month), value: .figure(model.format.currency(point.netWorth)),
					color: point.netWorth < 0 ? .moneyOverspent : .textPrimary
				),
				supporting: words.band(point).map { [SummaryFigure(id: "forecast.band", label: ForecastWords.rangeLabel(model.forecast?.bandMethod ?? .residuals), value: .figure($0, lines: words.bandLines(point)))] } ?? [],
				context: context?.text, warns: context?.warns ?? false
			)) {
				Details(.forecast, identifier: "forecast.method") {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						ForEach(notes, id: \.self) { note in
							Text(note)
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
					.frame(maxWidth: 620, alignment: .leading)
					.padding(.top, Spacing.s2)
					.containerIdentifier("forecast.method.notes")
				}
			}
		}
	}
}

// MARK: Compare

private struct CompareSection: View {
	let model: ForecastModel
	let addWhatIf: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline) {
				SectionTitle("Compare at \(model.horizon) months").fixedSize()
				WhatsThis("What-if", "A what-if changes one thing, like a purchase or a raise, and shows what it does to the line.")
				Spacer()
				Button(ForecastWords.addWhatIf, action: addWhatIf)
					.buttonStyle(.ghost)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("forecast.addWhatIf")
			}
			GroupedRows {
				ForEach(Array(model.projections.enumerated()), id: \.offset) { index, projection in
					if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
					CompareRow(model: model, projection: projection, series: index)
				}
				ForEach(model.notCompared, id: \.id) { scenario in
					Divider().overlay(Color.separator).padding(.leading, Spacing.s4)
					HStack(spacing: Spacing.s3) {
						Color.clear.frame(width: 22, height: 6)
						Text(scenario.name).foregroundStyle(.textSecondary)
						Spacer()
						Button(ForecastWords.compare) { model.setCompared(scenario.id, true) }
							.buttonStyle(.ghost)
							.disabled(!model.canCompareMore)
							.help(model.canCompareMore ? "" : "You can compare up to \(ForecastModel.maxCompared) what-ifs at once.")
							.accessibilityIdentifier("forecast.compare.add.\(scenario.id)")
					}
					.padding(.horizontal, Spacing.s4)
					.frame(minHeight: 44)
				}
			}
		}
	}
}

private struct CompareRow: View {
	let model: ForecastModel
	let projection: ForecastProjection
	let series: Int

	private var name: String { projection.scenarioId == nil ? "As things are" : projection.name }

	private var inThePast: String? {
		projection.eventsInThePast.isEmpty ? nil : ForecastWords.inThePast(projection.eventsInThePast.count)
	}

	var body: some View {
		let point = model.point(projection)
		HStack(spacing: Spacing.s3) {
			// Only the row's text combines, so Remove stays a button of its own.
			HStack(spacing: Spacing.s3) {
				SeriesSwatch(series: series)
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(name).font(.text(.body, weight: .medium))
					if let inThePast {
						Text(inThePast).font(.text(.caption)).foregroundStyle(.textSecondary)
					}
				}
				Spacer(minLength: Spacing.s4)
				if let difference = point?.netWorthDifference {
					Text(ForecastWords(format: model.format).difference(difference))
						.font(.figures(.body))
						.foregroundStyle(.textSecondary)
				}
				if let point {
					Text(model.format.currency(point.netWorth))
						.font(.figures(.body, weight: .semibold))
						.fixedSize()
						.frame(minWidth: 96, alignment: .trailing)
				}
			}
			.accessibilityElement(children: .combine)
			.accessibilityIdentifier("forecast.compare.\(projection.scenarioId ?? "baseline")")
			if let id = projection.scenarioId {
				Button { model.setCompared(id, false) } label: { Image(systemName: "xmark") }
					.buttonStyle(.icon)
					.controlSize(.small)
					.help("Remove from the comparison")
					.accessibilityLabel("Remove from Comparison")
					.accessibilityIdentifier("forecast.compare.remove.\(id)")
			}
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: 48)
	}
}

// MARK: Accounts

private struct AccountsSection: View {
	let model: ForecastModel
	let forecast: Forecast

	/// Each compared what-if's accounts at the horizon, with its series for the swatch.
	private var whatIfs: [(series: Int, name: String, accounts: [ForecastAccount])] {
		model.projections.enumerated().dropFirst().map { index, projection in
			(index, projection.name, model.point(projection)?.accounts ?? [])
		}
	}

	var body: some View {
		if let point = model.selected {
			CollapsedLane(title: "Accounts", count: forecast.accountsToday.count, identifier: "forecast.accountsDisclosure") {
				Grid(alignment: .trailing, horizontalSpacing: Spacing.s5, verticalSpacing: 0) {
					GridRow {
						Text("").gridColumnAlignment(.leading)
						Text("Today")
						Text(ReportPeriod.monthYear(point.month))
						ForEach(whatIfs, id: \.series) { whatIf in
							HStack(spacing: Spacing.s2) {
								SeriesSwatch(series: whatIf.series)
								Text(whatIf.name).lineLimit(1)
							}
							.frame(maxWidth: 140, alignment: .trailing)
						}
					}
					.font(.text(.caption, weight: .medium))
					.foregroundStyle(.textSecondary)
					.frame(minHeight: 28)
					ForEach(forecast.accountsToday, id: \.accountId) { account in
						Divider().overlay(Color.separator).gridCellUnsizedAxes(.horizontal)
						GridRow {
							Text(account.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
							ReportAmount(amount: account.balance, format: model.format)
							if let later = point.accounts.first(where: { $0.accountId == account.accountId }) {
								ReportAmount(amount: later.balance, format: model.format)
							} else {
								Text("")
							}
							ForEach(whatIfs, id: \.series) { whatIf in
								let difference = whatIf.accounts.first { $0.accountId == account.accountId }?.difference
								Text(difference.map(ForecastWords(format: model.format).difference) ?? "")
									.font(.figures(.body))
									.foregroundStyle(.textSecondary)
							}
						}
						.frame(minHeight: 34)
					}
				}
				.padding(.horizontal, Spacing.s4)
				.padding(.vertical, Spacing.s1)
				.cardSurface()
				.containerIdentifier("forecast.accounts")
			}
		}
	}
}

// MARK: Goals

private struct GoalEtaSection: View {
	let model: ForecastModel

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionTitle("Goals")
			GroupedRows {
				ForEach(Array(model.goalRows.enumerated()), id: \.element.id) { index, row in
					if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
					VStack(alignment: .leading, spacing: Spacing.s1) {
						HStack(alignment: .firstTextBaseline) {
							Text(row.name).font(.text(.body, weight: .medium))
							Spacer(minLength: Spacing.s4)
							if row.onTrack == false {
								Image(systemName: VeritasDesign.MoneyTone.low.symbol ?? "arrow.down.circle")
									.imageScale(.small)
									.foregroundStyle(.moneyLow)
									.accessibilityLabel("Not on track")
							}
							Text(row.text)
								.foregroundStyle(row.onTrack == false ? Color.moneyLow : Color.textSecondary)
						}
						ForEach(row.whatIfs, id: \.index) { whatIf in
							HStack(spacing: Spacing.s2) {
								Spacer()
								SeriesSwatch(series: whatIf.index + 1)
								Text("\(whatIf.name): \(whatIf.text)").foregroundStyle(.textSecondary)
							}
							.font(.text(.caption))
						}
					}
					.padding(.horizontal, Spacing.s4)
					.padding(.vertical, Spacing.s2)
					.frame(minHeight: 40)
					.accessibilityElement(children: .combine)
					.accessibilityIdentifier("forecast.goal.\(row.id)")
				}
			}
		}
	}
}

// MARK: Lists

private struct ForecastLists: View {
	let workspace: WorkspaceModel
	let model: ForecastModel
	let forecast: Forecast

	private var words: ForecastWords { ForecastWords(format: model.format) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s6) {
			if !forecast.shortfalls.isEmpty {
				ListSection(title: "Payments short of interest and escrow", id: "forecast.shortfalls") {
					ForEach(Array(forecast.shortfalls.enumerated()), id: \.offset) { index, item in
						if index > 0 { Divider().overlay(Color.separator) }
						ProblemNote(text: words.shortfall(item))
							.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
							.padding(.horizontal, Spacing.s4)
					}
				}
			}
			if !forecast.unforecast.isEmpty {
				ListSection(title: "Not forecast", id: "forecast.unforecast") {
					ForEach(Array(forecast.unforecast.enumerated()), id: \.offset) { index, item in
						if index > 0 { Divider().overlay(Color.separator) }
						Text("\(item.name): \(item.reason)")
							.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
							.padding(.horizontal, Spacing.s4)
					}
				}
			}
			if !forecast.possibleDoubleCounts.isEmpty || !forecast.loansCountedTwice.isEmpty {
				DoubleCountsSection(envelopes: forecast.possibleDoubleCounts, loans: forecast.loansCountedTwice) { id in
					Task { await workspace.openBill(id) }
				}
			}
			if !forecast.loans.isEmpty {
				ListSection(title: "Loans", id: "forecast.loans") {
					ForEach(Array(forecast.loans.enumerated()), id: \.element.accountId) { index, loan in
						if index > 0 { Divider().overlay(Color.separator) }
						VStack(alignment: .leading, spacing: Spacing.s0) {
							Text(loan.name).font(.text(.body, weight: .medium))
							ForEach(loan.notes, id: \.self) { note in
								Text(note).font(.text(.caption)).foregroundStyle(.textSecondary)
							}
						}
						.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
						.padding(.horizontal, Spacing.s4)
						.padding(.vertical, Spacing.s2)
					}
				}
			}
			AccountsSection(model: model, forecast: forecast)
			CollapsedLane(title: "Bills and payments ahead", count: forecast.knownFlows.count, identifier: "forecast.flows") {
				GroupedRows {
					ForEach(Array(forecast.knownFlows.enumerated()), id: \.offset) { index, flow in
						if index > 0 { Divider().overlay(Color.separator) }
						FlowRow(flow: flow, route: words.route(flow, accounts: forecast.accountsToday), format: model.format)
					}
				}
			}
			CollapsedLane(title: "Each envelope's typical month", count: forecast.baselines.count, identifier: "forecast.baselines") {
				GroupedRows {
					ForEach(Array(forecast.baselines.enumerated()), id: \.element.categoryId) { index, baseline in
						if index > 0 { Divider().overlay(Color.separator) }
						HStack(spacing: Spacing.s3) {
							Text(baseline.name).lineLimit(1)
							Spacer(minLength: Spacing.s4)
							Text(baseline.seasonal ? "\(baseline.label), seasonal" : baseline.label)
								.foregroundStyle(.textSecondary)
							ReportAmount(amount: baseline.level, format: model.format)
								.frame(minWidth: 90, alignment: .trailing)
						}
						.padding(.horizontal, Spacing.s4)
						.frame(minHeight: 34)
						.accessibilityElement(children: .combine)
					}
				}
			}
		}
	}
}

struct DoubleCountsSection: View {
	let envelopes: [ForecastCategory]
	let loans: [LoanCountedTwice]
	let openBill: (String) -> Void

	var body: some View {
		ListSection(title: ForecastWords.doubleCounts, id: "forecast.doubleCounts") {
			ForEach(Array(envelopes.enumerated()), id: \.element.categoryId) { index, category in
				if index > 0 { Divider().overlay(Color.separator) }
				VStack(alignment: .leading, spacing: Spacing.s0) {
					Text(category.name).font(.text(.body, weight: .medium))
					Text(ForecastWords.envelopeCountedTwiceCaption).font(.text(.caption)).foregroundStyle(.textSecondary)
				}
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
				.padding(.horizontal, Spacing.s4)
				.padding(.vertical, Spacing.s2)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(ForecastWords.envelopeCountedTwiceSpoken(category.name))
				.accessibilityIdentifier("forecast.countedTwice.\(category.categoryId)")
			}
			ForEach(Array(loans.enumerated()), id: \.offset) { index, twice in
				if index > 0 || !envelopes.isEmpty { Divider().overlay(Color.separator) }
				HStack(spacing: Spacing.s4) {
					VStack(alignment: .leading, spacing: Spacing.s0) {
						Text(ForecastWords.countedTwice(twice)).font(.text(.body, weight: .medium))
						Text(ForecastWords.countedTwiceCaption(twice)).font(.text(.caption)).foregroundStyle(.textSecondary)
					}
					.fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: .infinity, alignment: .leading)
					.accessibilityElement(children: .ignore)
					.accessibilityLabel(ForecastWords.countedTwiceSpoken(twice))
					.accessibilityIdentifier("forecast.countedTwice.\(twice.loanAccountId).\(twice.billId)")
					Button(BillWords.open(twice.filing)) { openBill(twice.billId) }
						.buttonStyle(.accentLink)
						.fixedSize()
						.accessibilityLabel(ForecastWords.openBillSpoken(twice))
						.accessibilityIdentifier("forecast.countedTwice.\(twice.loanAccountId).\(twice.billId).open")
				}
				.frame(minHeight: 36)
				.padding(.horizontal, Spacing.s4)
				.padding(.vertical, Spacing.s2)
			}
		}
	}
}

private struct ListSection<Content: View>: View {
	let title: String
	let id: String
	@ViewBuilder let content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionTitle(title)
			GroupedRows { content }
				.containerIdentifier(id)
		}
	}
}

private struct FlowRow: View {
	let flow: ForecastFlow
	let route: String
	let format: MoneyFormat

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text(ForecastWords.shortDay(flow.date))
				.font(.figures(.body, weight: .regular))
				.foregroundStyle(.textSecondary)
				.frame(width: 96, alignment: .leading)
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(flow.name).lineLimit(1)
				Text(route).font(.text(.caption)).foregroundStyle(.textSecondary).lineLimit(1)
			}
			Spacer(minLength: Spacing.s4)
			if flow.dueNow {
				Text("Due now").font(.text(.caption)).foregroundStyle(.moneyLow)
			}
			if flow.certainty == .estimated {
				Text("Estimated").font(.text(.caption)).foregroundStyle(.textSecondary)
			}
			ReportAmount(amount: flow.amount, format: format)
				.frame(minWidth: 90, alignment: .trailing)
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: 40)
		.accessibilityElement(children: .combine)
	}
}
