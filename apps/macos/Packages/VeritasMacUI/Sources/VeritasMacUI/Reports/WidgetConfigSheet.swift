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
	@State private var showsMore = false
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
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.s4) {
					ConfigSection {
						LabeledRow("Name") {
							TextField("Name", text: Binding(get: { config.name ?? "" }, set: { config.name = $0.isEmpty ? nil : $0 }), prompt: Text(kind.title))
								.veritasField()
								.labelsHidden()
								.frame(width: 240)
								.accessibilityIdentifier("widgetConfig.name")
						}
						if !kind.modes.isEmpty {
							ConfigDivider()
							LabeledRow("Show") {
								Picker("Show", selection: Binding(get: { config.mode ?? kind.modes[0].id }, set: { config.mode = $0 })) {
									ForEach(kind.modes, id: \.id) { Text($0.title).tag($0.id) }
								}
								.labelsHidden()
								.fixedSize()
							}
						}
						if kind == .summary {
							ConfigDivider()
							LabeledRow("Figure") {
								Picker("Figure", selection: $config.summaryKind) {
									ForEach(SummaryKind.allCases, id: \.self) { Text($0.title).tag($0) }
								}
								.labelsHidden()
								.fixedSize()
								.accessibilityIdentifier("widgetConfig.summary")
							}
						}
						if kind == .formula {
							ConfigDivider()
							LabeledRow("Formula") {
								TextField("Formula", text: Binding(get: { config.formula ?? "" }, set: { config.formula = $0 }), prompt: Text("=1-(SPENT/INCOME)"))
									.veritasField()
									.labelsHidden()
									.font(.mono(.body))
									.frame(width: 240)
							}
						}
						if kind == .budgetAnalysis {
							ConfigDivider()
							LabeledRow("Show balance") {
								Toggle("Show balance", isOn: Binding(get: { config.showBalance ?? true }, set: { config.showBalance = $0 }))
									.labelsHidden()
									.accessibilityIdentifier("widgetConfig.showBalance")
							}
						}
						if kind == .customReport {
							ConfigDivider()
							LabeledRow("Report") {
								Picker("Report", selection: Binding(get: { config.reportId ?? "" }, set: { config.reportId = $0 })) {
									ForEach(reports) { Text($0.name).tag($0.id) }
								}
								.labelsHidden()
								.fixedSize()
							}
						}
					}
					if kind == .monteCarlo, let settings = config.monteCarlo {
						LumpSumsEditor(settings: Binding(get: { config.monteCarlo ?? settings }, set: { config.monteCarlo = $0 }), style: style)
					}
					if kind == .markdown {
						SectionHeader("Text")
						TextEditor(text: Binding(get: { config.content ?? "" }, set: { config.content = $0 }))
							.font(.mono(.body))
							.frame(minHeight: 140)
							.card()
							.accessibilityIdentifier("widgetConfig.text")
						ConfigSection {
							LabeledRow("Align") {
								Picker("Align", selection: Binding(get: { config.textAlign ?? "left" }, set: { config.textAlign = $0 })) {
									Text("Left").tag("left")
									Text("Center").tag("center")
									Text("Right").tag("right")
								}
								.segmentedChoice()
							}
						}
					}
					if kind.hasTimeFrame {
						ConfigSection("Range") {
							LabeledRow("Range") {
								Picker("Range", selection: Binding(get: { config.timeFrame?.frameMode ?? .slidingWindow }, set: setMode)) {
									ForEach(TimeFrameMode.allCases, id: \.self) { Text($0.title).tag($0) }
								}
								.labelsHidden()
								.fixedSize()
								.accessibilityIdentifier("widgetConfig.range")
							}
							switch config.timeFrame?.frameMode ?? .slidingWindow {
							case .slidingWindow:
								ConfigDivider()
								LabeledRow("Length") {
									Stepper(value: $months, in: 1...60) { Text(months == 1 ? "1 month" : "\(months) months") }
										.onChange(of: months) { setMode(.slidingWindow) }
								}
							case .fixed, .full:
								ConfigDivider()
								MonthChoice(title: "From", month: Binding(get: { config.timeFrame?.startMonth ?? thisMonth }, set: { config.timeFrame?.start = String($0.firstDay.prefix(7)) }), thisMonth: thisMonth)
								if config.timeFrame?.frameMode == .fixed {
									ConfigDivider()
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
						SectionHeader("Filters")
						VStack(alignment: .leading, spacing: Spacing.s2) {
							ConditionsEditor(conditions: $config.conditions, matchAny: $config.conditionsOr, names: names, style: style)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.card()
						if canCompareLines {
							MoreOptions(identifier: "widgetConfig.more", isExpanded: $showsMore) {
								Button(CardWords.compareLines, action: compareLines)
									.buttonStyle(.secondary)
									.accessibilityIdentifier("widgetConfig.compareLines")
							}
						}
					}
				}
				.padding(Spacing.s5)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
				Button("Save") {
					save(config)
					dismiss()
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("widgetConfig.save")
			}
			.padding(Spacing.s5)
		}
		.frame(width: 520, height: 600)
		.containerIdentifier("sheet.widgetConfig")
	}

	/// Lines are on the schedules source only; the tracking source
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
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SectionHeader(CardWords.linesSection)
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
						.veritasField()
						.labelsHidden()
						.accessibilityLabel("\(CardWords.line(index + 1)) name")
						Button(CardWords.removeLine) {
							config.forecastLines?.remove(at: index)
							lineRows.remove(at: index)
						}
						.buttonStyle(.ghost)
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
							.buttonStyle(.ghost)
						}
					}
					if shown.conditions.isEmpty {
						Text(CardWords.noTransactionFilters)
							.foregroundStyle(.textSecondary)
					}
					ConditionsEditor(conditions: line(index).conditions, matchAny: line(index).conditionsOr, names: names, style: style)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.card()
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
				.buttonStyle(.secondary)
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
		LabeledRow(title) {
			Picker(title, selection: $month) {
				ForEach(ReportPeriod(first: Month(year: thisMonth.year - 10, month: 1), last: thisMonth).months.reversed(), id: \.self) {
					Text(ReportPeriod.monthYear($0)).tag($0)
				}
			}
			.labelsHidden()
			.fixedSize()
		}
	}
}

/// A titled card of rows for the sheets that edit a card's settings.
struct ConfigSection<Content: View>: View {
	let title: String?
	@ViewBuilder let content: Content

	init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
		self.title = title
		self.content = content()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			if let title { SectionHeader(title) }
			GroupedRows { content }
		}
	}
}

struct ConfigDivider: View {
	var body: some View {
		Divider().overlay(Color.separator).padding(.leading, Spacing.s4)
	}
}
