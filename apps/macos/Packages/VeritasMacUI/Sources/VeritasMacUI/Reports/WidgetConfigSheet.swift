import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A widget's settings: what Actual keeps in its meta, per type.
struct WidgetConfigSheet: View {
	let card: DashboardCard
	let reports: [CustomReportItem]
	let names: BudgetNames
	let style: NumberStyle
	let save: (WidgetConfig) -> Void
	@State private var config: WidgetConfig
	@State private var months: Int
	/// View-only identities for the forecast lines, since a line added here
	/// has no id until the core gives it one on save.
	@State private var lineRows: RowIdentities
	@Environment(\.dismiss) private var dismiss

	init(card: DashboardCard, reports: [CustomReportItem], names: BudgetNames, style: NumberStyle, save: @escaping (WidgetConfig) -> Void) {
		self.card = card
		self.reports = reports
		self.names = names
		self.style = style
		self.save = save
		_config = State(initialValue: card.config)
		_lineRows = State(initialValue: RowIdentities(count: card.config.forecastLines?.count ?? 0))
		let frame = card.config.timeFrame
		_months = State(initialValue: frame.flatMap { frame in frame.startMonth.flatMap { start in frame.endMonth.map { start.months(through: $0) + 1 } } } ?? 6)
	}

	private var kind: WidgetKind { card.kind ?? .markdown }
	private var thisMonth: Month { Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1) }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(card.title.map { "Configure \($0)" } ?? "Configure \(kind.title.lowercased())")
				.font(.text(.title, weight: .semibold))
				.padding([.horizontal, .top], Spacing.s5)
			Form {
				Section {
					TextField("Name", text: Binding(get: { config.name ?? "" }, set: { config.name = $0.isEmpty ? nil : $0 }), prompt: Text(kind.title))
						.accessibilityIdentifier("widgetConfig.name")
					if !kind.modes.isEmpty {
						Picker("Show", selection: Binding(get: { config.mode ?? kind.modes[0].id }, set: { config.mode = $0 })) {
							ForEach(kind.modes, id: \.id) { Text($0.title).tag($0.id) }
						}
					}
					if kind == .summary {
						Picker("Figure", selection: $config.summaryKind) {
							ForEach(SummaryKind.allCases, id: \.self) { Text($0.title).tag($0) }
						}
						.accessibilityIdentifier("widgetConfig.summary")
					}
					if kind == .formula {
						TextField("Formula", text: Binding(get: { config.formula ?? "" }, set: { config.formula = $0 }), prompt: Text("=1-(SPENT/INCOME)"))
							.font(.mono(.body))
					}
					if kind == .budgetAnalysis {
						Toggle("Show balance", isOn: Binding(get: { config.showBalance ?? true }, set: { config.showBalance = $0 }))
							.accessibilityIdentifier("widgetConfig.showBalance")
					}
					if kind == .customReport {
						Picker("Report", selection: Binding(get: { config.reportId ?? "" }, set: { config.reportId = $0 })) {
							ForEach(reports) { Text($0.name).tag($0.id) }
						}
					}
				}
				if kind == .monteCarlo, let settings = config.monteCarlo {
					LumpSumsEditor(settings: Binding(get: { config.monteCarlo ?? settings }, set: { config.monteCarlo = $0 }), style: style)
				}
				if kind == .markdown {
					Section("Text") {
						TextEditor(text: Binding(get: { config.content ?? "" }, set: { config.content = $0 }))
							.font(.mono(.body))
							.frame(minHeight: 140)
							.accessibilityIdentifier("widgetConfig.text")
						Picker("Align", selection: Binding(get: { config.textAlign ?? "left" }, set: { config.textAlign = $0 })) {
							Text("Left").tag("left")
							Text("Center").tag("center")
							Text("Right").tag("right")
						}
						.pickerStyle(.segmented)
					}
				}
				if kind.hasTimeFrame {
					Section("Range") {
						Picker("Range", selection: Binding(get: { config.timeFrame?.frameMode ?? .slidingWindow }, set: setMode)) {
							ForEach(TimeFrameMode.allCases, id: \.self) { Text($0.title).tag($0) }
						}
						.accessibilityIdentifier("widgetConfig.range")
						switch config.timeFrame?.frameMode ?? .slidingWindow {
						case .slidingWindow:
							Stepper(months == 1 ? "1 month" : "\(months) months", value: $months, in: 1...60)
								.onChange(of: months) { setMode(.slidingWindow) }
						case .fixed, .full:
							MonthChoice(title: "From", month: Binding(get: { config.timeFrame?.startMonth ?? thisMonth }, set: { config.timeFrame?.start = String($0.firstDay.prefix(7)) }), thisMonth: thisMonth)
							if config.timeFrame?.frameMode == .fixed {
								MonthChoice(title: "To", month: Binding(get: { config.timeFrame?.endMonth ?? thisMonth }, set: { config.timeFrame?.end = String($0.firstDay.prefix(7)) }), thisMonth: thisMonth)
							}
						default:
							EmptyView()
						}
					}
				}
				if comparesLines {
					linesSection
				} else if kind.hasFilters {
					Section("Filters") {
						ConditionsEditor(conditions: $config.conditions, matchAny: $config.conditionsOr, names: names, style: style)
						if canCompareLines {
							Button(CardWords.compareLines, action: compareLines)
								.accessibilityIdentifier("widgetConfig.compareLines")
						}
					}
				}
			}
			.formStyle(.grouped)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Save") {
					save(config)
					dismiss()
				}
				.buttonStyle(.borderedProminent)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("widgetConfig.save")
			}
			.padding(Spacing.s5)
		}
		.frame(width: 520, height: 600)
		.containerIdentifier("sheet.widgetConfig")
	}

	/// Actual has lines on the schedules source only; the tracking source
	/// keeps its own settings whatever `series` holds.
	private var canCompareLines: Bool {
		guard kind == .balanceForecast else { return false }
		if case .balanceForecast(_, .trackingBudget, _, _, _, _, _, _, _, _, _, _, _) = card.content { return false }
		return true
	}

	/// The line editor replaces the card's own filters only on a schedules
	/// card that has lines.
	private var comparesLines: Bool {
		canCompareLines && config.forecastLines?.isEmpty == false
	}

	private var lines: [ForecastLineConfig] { config.forecastLines ?? [] }

	/// "Compare lines" (`BalanceForecast.tsx:474-483`): line 1 starts as the
	/// card's own accounts and the filters the sheet holds. The core gives it
	/// an id when it is saved.
	private func compareLines() {
		config.forecastLines = [
			ForecastLineConfig(
				id: "", name: CardWords.line(1), accounts: config.forecastAccounts, accountNames: config.forecastAccountNames,
				conditions: config.conditions, conditionsOr: config.conditionsOr
			)
		]
		lineRows = RowIdentities(count: 1)
	}

	private func line(_ index: Int) -> Binding<ForecastLineConfig> {
		Binding(
			get: { lines[safe: index] ?? ForecastLineConfig(id: "", name: "", accounts: nil, accountNames: [], conditions: [], conditionsOr: false) },
			set: { line in
				guard lines.indices.contains(index) else { return }
				config.forecastLines?[index] = line
			}
		)
	}

	/// `ForecastSeriesEditor.tsx`: a name, filters and their operator per
	/// line. Saved accounts show read only and can only be cleared.
	private var linesSection: some View {
		Section(CardWords.linesSection) {
			ForEach(Array(lines.indices), id: \.self) { index in
				let shown = lines[index]
				VStack(alignment: .leading, spacing: Spacing.s2) {
					HStack(spacing: Spacing.s2) {
						ForecastLineKey(index: index)
						Text(CardWords.line(index + 1))
							.foregroundStyle(.textSecondary)
						TextField(
							CardWords.line(index + 1),
							text: Binding(get: { shown.name }, set: { line(index).wrappedValue.name = String($0.prefix(80)) })
						)
						.labelsHidden()
						.accessibilityLabel("\(CardWords.line(index + 1)) name")
						Button(CardWords.removeLine) {
							config.forecastLines?.remove(at: index)
							lineRows.remove(at: index)
						}
							.buttonStyle(.borderless)
							.disabled(lines.count == 1)
							.accessibilityLabel("Remove \(CardWords.line(index + 1).lowercased())")
					}
					if shown.accounts != nil {
						HStack(spacing: Spacing.s2) {
							Text(CardWords.savedAccounts(shown.accountNames))
								.foregroundStyle(.textSecondary)
							Button(CardWords.clearAccountLimit) {
								line(index).wrappedValue.accounts = nil
								line(index).wrappedValue.accountNames = []
							}
							.buttonStyle(.borderless)
						}
					}
					if shown.conditions.isEmpty {
						Text(CardWords.noTransactionFilters)
							.foregroundStyle(.textSecondary)
					}
					ConditionsEditor(conditions: line(index).conditions, matchAny: line(index).conditionsOr, names: names, style: style)
				}
				.accessibilityElement(children: .contain)
				.accessibilityIdentifier("widgetConfig.line.\(index)")
				.id(lineRows.id(at: index))
			}
			HStack(spacing: Spacing.s3) {
				Button(CardWords.addLine) {
					config.forecastLines?.append(
						ForecastLineConfig(id: "", name: CardWords.line(lines.count + 1), accounts: nil, accountNames: [], conditions: [], conditionsOr: false)
					)
					lineRows.append()
				}
				.disabled(lines.count >= Int(config.forecastMaxLines))
				.accessibilityIdentifier("widgetConfig.addLine")
				.onChange(of: lines.count) { lineRows.match(count: lines.count) }
				Text(CardWords.linesHint)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	private func setMode(_ mode: TimeFrameMode) {
		let end = mode == .fixed ? (config.timeFrame?.endMonth ?? thisMonth) : thisMonth
		let start = mode == .slidingWindow ? thisMonth.adding(months: -(months - 1)) : (config.timeFrame?.startMonth ?? thisMonth.adding(months: -5))
		config.timeFrame = WidgetTimeFrame(mode: mode, start: start, end: end)
	}
}

private struct MonthChoice: View {
	let title: String
	@Binding var month: Month
	let thisMonth: Month

	var body: some View {
		Picker(title, selection: $month) {
			ForEach(ReportPeriod(first: Month(year: thisMonth.year - 10, month: 1), last: thisMonth).months.reversed(), id: \.self) {
				Text(ReportPeriod.monthYear($0)).tag($0)
			}
		}
	}
}
