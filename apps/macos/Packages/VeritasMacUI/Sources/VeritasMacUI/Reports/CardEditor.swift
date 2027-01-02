import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The one editor for cards and reports (design/layouts.md §17): settings on the
/// left, the real thing on the right, and nothing saved until Save.
struct EditorShell<Controls: View, Preview: View>: View {
	let title: String
	let saveTitle: String
	let isNew: Bool
	let hasChanges: Bool
	/// Something else on screen has to be put right first.
	var isStopped = false
	/// What a press of Save asks for before anything can be saved.
	var missing: String?
	let canReset: Bool
	let reset: () -> Void
	/// `true` once there's nothing left to save.
	let save: () async -> Bool
	@ViewBuilder let controls: Controls
	@ViewBuilder let preview: Preview
	@State private var isAsking = false
	@State private var isSaving = false
	@State private var asksForMissing = false
	@State private var amounts = AmountSlots()
	@Environment(\.dismissTakeover) private var dismiss

	static var controlsWidth: CGFloat { 344 }

	var body: some View {
		TakeoverDialog(title, scrolls: false, onClose: close) {
			HStack(spacing: 0) {
				ScrollViewReader { scroller in
					ScrollView {
						VStack(alignment: .leading, spacing: Spacing.s4) { controls }
							.frame(width: Self.controlsWidth - 2 * Spacing.s5, alignment: .topLeading)
							.padding(.vertical, Spacing.s5)
							.padding(.leading, Spacing.s5)
							.frame(maxWidth: .infinity, alignment: .topLeading)
					}
					.environment(\.editorReveal) { id in Motion.perform(.fast) { scroller.scrollTo(id) } }
					.scrollBounceBehavior(.basedOnSize)
				}
				.frame(width: Self.controlsWidth)
				Divider()
				preview
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.background(Color.tone(.neutral, .wash))
					.clipped()
			}
			.overlay(alignment: .top) { Divider() }
			.overlay(alignment: .bottom) { Divider() }
			.padding(-Spacing.s5)
		} footer: {
			Button(ReportCardWords.reset) {
				reset()
				amounts.reopen()
			}
				.buttonStyle(.ghost)
				.disabled(!canReset)
				.accessibilityIdentifier("editor.reset")
			Spacer()
			Button(ReportCardWords.cancel, role: .cancel, action: close)
				.buttonStyle(.secondary)
				.accessibilityIdentifier("editor.cancel")
			BusyButton(saveTitle, isBusy: isSaving) {
				guard !isSaving else { return }
				asksForMissing = missing != nil
				if let missing { return SelectionSpeech.say(missing) }
				isSaving = true
				Task {
					if await amounts.commitAll(), await save() { return dismiss() }
					isSaving = false
					SelectionSpeech.say(amounts.problem)
				}
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(isStopped || !(isNew || hasEdits))
			.accessibilityIdentifier("editor.save")
		}
		.environment(\.amountSlots, amounts)
		.environment(\.takeoverNote, note)
		.onChange(of: missing) { asksForMissing = false }
		.takeoverHasUnsavedEdits(hasEdits)
		.takeoverConfirm(ReportCardWords.discardTitle, isPresented: $isAsking, cancelTitle: ReportCardWords.keepEditing) {
			ConfirmButton(ReportCardWords.discard, role: .destructive) { dismiss() }
		}
	}

	private var note: AnyView? {
		if asksForMissing, let missing { return AnyView(ProblemNote(text: missing).accessibilityIdentifier("editor.missing")) }
		return amounts.problem.map { AnyView(ProblemNote(text: $0).accessibilityIdentifier("editor.amountProblem")) }
	}

	private var hasEdits: Bool { hasChanges || amounts.isTyped }

	private func close() {
		if hasEdits { isAsking = true } else { dismiss() }
	}
}

/// A setting with its name above it and its control across the pane, so
/// neither has to shorten for the other.
struct EditorField<Control: View>: View {
	let title: String
	var note: String?
	@ViewBuilder let control: Control

	init(_ title: String, note: String? = nil, @ViewBuilder control: () -> Control) {
		self.title = title
		self.note = note
		self.control = control()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(title)
				.font(.text(.body, weight: .medium))
				.accessibilityHidden(true)
			control
				.labelsHidden()
				.buttonSizing(.flexible)
			if let note {
				Text(note)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

/// A switch with its name beside it.
struct EditorToggle: View {
	let title: String
	let identifier: String
	@Binding var isOn: Bool

	init(_ title: String, identifier: String = "", isOn: Binding<Bool>) {
		self.title = title
		self.identifier = identifier
		_isOn = isOn
	}

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text(title)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityHidden(true)
			Spacer(minLength: 0)
			Toggle(title, isOn: $isOn)
				.labelsHidden()
				.accessibilityIdentifier(identifier)
		}
	}
}

struct EditorMonth: View {
	let title: String
	@Binding var month: Month
	let through: Month
	var identifier: String?

	private var choices: [Month] {
		let last = max(through, month)
		return ReportPeriod(first: min(Month(year: through.year - 10, month: 1), month), last: last).months.reversed()
	}

	var body: some View {
		EditorField(title) {
			Picker(title, selection: $month) {
				ForEach(choices, id: \.self) { Text(ReportPeriod.monthYear($0)).tag($0) }
			}
			.accessibilityIdentifier(identifier ?? "")
		}
	}
}

/// The settings of one card, Veritas's or Actual's, with the card itself beside them.
struct CardEditor: View {
	@Bindable var model: CardEditorModel
	let reports: [CustomReportItem]
	/// Puts a card the gallery chose on the page.
	let add: (WidgetConfig) async -> Bool
	@State private var showsMore: Bool
	/// View-only identities for the forecast lines, since a line added here
	/// has no id until the core gives it one on save.
	@State private var lineRows: RowIdentities
	@State private var spoken: String?

	init(model: CardEditorModel, reports: [CustomReportItem], add: @escaping (WidgetConfig) async -> Bool) {
		self.model = model
		self.reports = reports
		self.add = add
		_showsMore = State(initialValue: !model.config.conditions.isEmpty || model.config.forecastLines?.isEmpty == false)
		_lineRows = State(initialValue: RowIdentities(count: model.config.forecastLines?.count ?? 0))
	}

	private var kind: WidgetKind { model.kind }
	private var thisMonth: Month { Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1) }

	var body: some View {
		EditorShell(
			title: model.isNew ? ReportCardWords.adding(model.savedName) : ReportCardWords.editing(model.savedName),
			saveTitle: model.isNew ? ReportCardWords.addCard : ReportCardWords.save,
			isNew: model.isNew,
			hasChanges: model.hasChanges,
			isStopped: model.problem != nil,
			canReset: model.canReset,
			reset: { model.reset(); lineRows = RowIdentities(count: 0) },
			save: { model.isNew ? await add(model.config) : model.hasChanges ? await model.save() : true }
		) {
			controls
		} preview: {
			preview
		}
		.task { await model.load() }
		.task(id: model.config) {
			try? await Task.sleep(for: .milliseconds(150))
			guard !Task.isCancelled else { return }
			await model.refresh()
			announce()
		}
		.containerIdentifier("sheet.cardEditor")
	}

	/// Polite, and only once the preview says something new.
	private func announce() {
		guard let now = model.preview?.spoken(format: model.format) else { return }
		defer { spoken = now }
		guard let spoken, spoken != now else { return }
		AccessibilityNotification.Announcement(now).post()
	}

	@ViewBuilder private var preview: some View {
		let frame = CardPreview.frame(model.size)
		VStack(spacing: Spacing.s4) {
			Group {
				if let failure = model.failure {
					LoadFailureView(failure: failure, place: .card, identifier: "cardEditor.failure") { await model.refresh() }
				} else if let problem = model.problem {
					ProblemNote(text: problem)
						.padding(Spacing.s4)
						.accessibilityIdentifier("cardEditor.problem")
				} else if let card = model.preview {
					CardPreview(card: card, format: model.format, size: model.size)
						.id(card.content)
						.motionTransition(.fade)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel(card.spoken(format: model.format))
						.accessibilityIdentifier("cardEditor.preview")
				}
			}
			.frame(width: min(frame.width, 408), height: min(frame.height, 372))
			.motion(.fast, value: model.preview?.content)
			if let refusal = model.refusal {
				ProblemNote(text: refusal)
					.padding(.horizontal, Spacing.s4)
					.accessibilityIdentifier("cardEditor.refusal")
			}
		}
	}

	// MARK: Settings

	@ViewBuilder private var controls: some View {
		EditorField(ReportCardWords.name) {
			TextField(ReportCardWords.name, text: Binding(get: { model.config.name ?? "" }, set: { model.config.name = $0.isEmpty ? nil : $0 }), prompt: Text(kind.title))
				.veritasField()
				.accessibilityIdentifier("cardEditor.name")
		}
		if kind.hasPeriod { period }
		if !kind.modes.isEmpty {
			EditorField(ReportCardWords.show) {
				Picker(ReportCardWords.show, selection: Binding(get: { model.config.mode ?? kind.modes[0].id }, set: { model.config.mode = $0 })) {
					ForEach(kind.modes, id: \.id) { Text($0.title).tag($0.id) }
				}
				.accessibilityIdentifier("cardEditor.mode")
			}
		}
		if kind == .spending { spendingMonths }
		if kind == .summary {
			EditorField(ReportCardWords.figure) {
				Picker(ReportCardWords.figure, selection: $model.config.summaryKind) {
					ForEach(SummaryKind.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.accessibilityIdentifier("cardEditor.summary")
			}
		}
		if kind == .formula {
			EditorField(ReportCardWords.formula) {
				TextField(ReportCardWords.formula, text: Binding(get: { model.config.formula ?? "" }, set: { model.config.formula = $0 }), prompt: Text("=1-(SPENT/INCOME)"))
					.veritasField()
					.font(.mono(.body))
					.accessibilityIdentifier("cardEditor.formula")
			}
		}
		if kind == .customReport {
			EditorField(ReportCardWords.report) {
				Picker(ReportCardWords.report, selection: Binding(get: { model.config.reportId ?? "" }, set: { model.config.reportId = $0 })) {
					ForEach(reports) { Text($0.name).tag($0.id) }
				}
				.accessibilityIdentifier("cardEditor.report")
			}
		}
		if kind == .markdown { text }
		if model.controls?.range == true { range }
		if kind == .budgetAnalysis {
			EditorToggle(ReportCardWords.showBalance, identifier: "cardEditor.showBalance", isOn: Binding(get: { model.config.showBalance ?? true }, set: { model.config.showBalance = $0 }))
		}
		if kind == .monteCarlo, let settings = model.config.monteCarlo {
			LumpSumsEditor(settings: Binding(get: { model.config.monteCarlo ?? settings }, set: { model.config.monteCarlo = $0 }), style: model.numberStyle)
		}
		if let filters = model.controls?.filters, filters != .none {
			MoreOptions(identifier: "cardEditor.more", isExpanded: $showsMore) {
				VStack(alignment: .leading, spacing: Spacing.s3) {
					if comparesLines { linesSection } else { conditions(filters) }
				}
			}
		}
		if let kept = ReportCardWords.kept(model.controls?.kept ?? []) {
			Text(kept)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("cardEditor.kept")
		}
	}

	@ViewBuilder private var period: some View {
		let period = model.config.period ?? .thisMonth
		EditorField(ReportCardWords.period, note: model.dates.map(ReportCardWords.comparedWith) ?? " ") {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Picker(ReportCardWords.period, selection: Binding(get: { PeriodForm(period) }, set: { model.config.period = .starting($0, thisMonth: thisMonth) })) {
					ForEach(PeriodForm.allCases, id: \.self) { Text(ReportCardWords.period($0)).tag($0) }
				}
				.accessibilityIdentifier("cardEditor.period")
				switch period {
				case .month(let month):
					Picker(ReportCardWords.month, selection: Binding(get: { month }, set: { model.config.period = .month(month: $0) })) {
						ForEach(ReportPeriod(first: min(Month(year: thisMonth.year - 10, month: 1), month), last: max(thisMonth.adding(months: -1), month)).months.reversed(), id: \.self) {
							Text(ReportPeriod.monthYear($0)).tag($0)
						}
					}
					.accessibilityIdentifier("cardEditor.period.month")
				case .lastMonths(let count):
					Stepper(value: Binding(get: { Int(count) }, set: { model.config.period = .lastMonths(count: UInt32($0)) }), in: 1...60) {
						Text(ReportCardWords.months(Int(count)))
					}
					.accessibilityIdentifier("cardEditor.period.count")
				case .year(let year):
					Picker(ReportCardWords.year, selection: Binding(get: { year }, set: { model.config.period = .year(year: $0) })) {
						let latest = DatePreferences.lastFullYear(in: thisMonth)
						ForEach((min(latest - 9, year)...max(latest, year)).reversed(), id: \.self) { Text(DatePreferences.yearName($0)).tag($0) }
					}
					.accessibilityIdentifier("cardEditor.period.year")
				case .thisMonth, .thisYear:
					EmptyView()
				}
			}
		}
	}

	// MARK: Monthly spending

	private var spending: SpendingSettings {
		model.config.spending ?? SpendingSettings(live: true, compare: nil, compareTo: nil, average: .lastMonths(count: 3))
	}

	/// The two months the card draws now, which a card that stops following the month starts from.
	private var drawnMonths: (compare: Month, compareTo: Month) {
		if case .spending(_, let compare, let compareTo, _, _, _, _, _)? = model.preview?.content { return (compare, compareTo) }
		return (thisMonth, thisMonth.adding(months: -1))
	}

	private func setSpending(_ change: (inout SpendingSettings) -> Void) {
		var settings = spending
		change(&settings)
		model.config.spending = settings
	}

	@ViewBuilder private var spendingMonths: some View {
		let settings = spending
		let mode = model.config.mode ?? kind.modes[0].id
		EditorToggle(ReportCardWords.followsMonth, identifier: "cardEditor.live", isOn: Binding(get: { settings.live }, set: { live in
			let drawn = drawnMonths
			setSpending {
				$0.live = live
				if !live {
					$0.compare = $0.compare ?? drawn.compare
					$0.compareTo = $0.compareTo ?? drawn.compareTo
				}
			}
		}))
		if !settings.live {
			EditorMonth(title: ReportCardWords.month, month: Binding(get: { settings.compare ?? drawnMonths.compare }, set: { month in setSpending { $0.compare = month } }), through: thisMonth, identifier: "cardEditor.month")
			if mode == kind.modes[0].id {
				EditorMonth(title: ReportCardWords.comparedMonth, month: Binding(get: { settings.compareTo ?? drawnMonths.compareTo }, set: { month in setSpending { $0.compareTo = month } }), through: thisMonth, identifier: "cardEditor.compareTo")
			}
		}
		if mode == "average" {
			let usual: [SpendingAverage] = [.lastMonths(count: 3), .lastMonths(count: 6), .lastMonths(count: 12), .yearToDate, .allTime]
			EditorField(ReportCardWords.averageOver) {
				Picker(ReportCardWords.averageOver, selection: Binding(get: { settings.average }, set: { average in setSpending { $0.average = average } })) {
					ForEach(usual.contains(settings.average) ? usual : [settings.average] + usual, id: \.self) { Text(ReportCardWords.average($0)).tag($0) }
				}
				.accessibilityIdentifier("cardEditor.average")
			}
		}
	}

	// MARK: Text

	@ViewBuilder private var text: some View {
		EditorField(ReportCardWords.text) {
			TextEditor(text: Binding(get: { model.config.content ?? "" }, set: { model.config.content = $0 }))
				.font(.mono(.body))
				.scrollContentBackground(.hidden)
				.padding(Spacing.s2)
				.frame(height: 180)
				.background(.surfaceField, in: .rect(cornerRadius: Radius.field))
				.overlay { RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.edgeControl) }
				.accessibilityLabel(ReportCardWords.text)
				.accessibilityIdentifier("cardEditor.text")
		}
		EditorField(ReportCardWords.align) {
			Picker(ReportCardWords.align, selection: Binding(get: { model.config.textAlign ?? "left" }, set: { model.config.textAlign = $0 })) {
				Text("Left").tag("left")
				Text("Center").tag("center")
				Text("Right").tag("right")
			}
			.segmentedChoice()
		}
	}

	// MARK: Range

	private var months: Int {
		guard let frame = model.config.timeFrame, let start = frame.startMonth, let end = frame.endMonth else { return 6 }
		return max(start.months(through: end) + 1, 1)
	}

	@ViewBuilder private var range: some View {
		let mode = model.config.timeFrame?.frameMode ?? .slidingWindow
		EditorField(ReportCardWords.dateRange) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Picker(ReportCardWords.dateRange, selection: Binding(get: { mode }, set: { setRange($0, months: months) })) {
					ForEach(TimeFrameMode.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.accessibilityIdentifier("cardEditor.range")
				if mode == .slidingWindow {
					Stepper(value: Binding(get: { months }, set: { setRange(.slidingWindow, months: $0) }), in: 1...60) { Text(ReportCardWords.months(months)) }
						.accessibilityIdentifier("cardEditor.range.months")
				}
			}
		}
		if mode == .fixed || mode == .full {
			EditorMonth(title: ReportCardWords.from, month: Binding(get: { model.config.timeFrame?.startMonth ?? thisMonth }, set: { model.config.timeFrame?.start = String($0.firstDay.prefix(7)) }), through: thisMonth)
		}
		if mode == .fixed {
			EditorMonth(title: ReportCardWords.to, month: Binding(get: { model.config.timeFrame?.endMonth ?? thisMonth }, set: { model.config.timeFrame?.end = String($0.firstDay.prefix(7)) }), through: thisMonth)
		}
	}

	private func setRange(_ mode: TimeFrameMode, months: Int) {
		let frame = model.config.timeFrame
		let end = mode == .fixed ? (frame?.endMonth ?? thisMonth) : thisMonth
		let start = mode == .slidingWindow ? thisMonth.adding(months: -(months - 1)) : (frame?.startMonth ?? thisMonth.adding(months: -5))
		model.config.timeFrame = WidgetTimeFrame(mode: mode, start: start, end: end)
	}

	// MARK: Filters

	@ViewBuilder private func conditions(_ filters: CardFilters) -> some View {
		SectionHeader(filters == .envelopes ? ReportCardWords.envelopes : ReportCardWords.filters)
		ConditionsEditor(
			conditions: $model.config.conditions, matchAny: $model.config.conditionsOr, names: model.names, style: model.numberStyle,
			fields: filters == .envelopes ? [.category, .categoryGroup] : nil
		)
		if canCompareLines {
			Button(CardWords.compareLines, action: compareLines)
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardEditor.compareLines")
		}
	}

	/// Lines are on the schedules source only; the tracking source
	/// keeps its own settings whatever `series` holds.
	private var canCompareLines: Bool {
		guard kind == .balanceForecast else { return false }
		if case .balanceForecast(_, .trackingBudget, _, _, _, _, _, _, _, _, _, _, _)? = model.preview?.content { return false }
		return true
	}

	/// The line editor replaces the card's own filters only on a schedules
	/// card that has lines.
	private var comparesLines: Bool {
		canCompareLines && model.config.forecastLines?.isEmpty == false
	}

	private var lines: [ForecastLineConfig] { model.config.forecastLines ?? [] }

	/// "Compare lines" (`BalanceForecast.tsx:474-483`): line 1 starts as the
	/// card's own accounts and the filters the editor holds. The core gives it
	/// an id when it is saved.
	private func compareLines() {
		let config = model.config
		model.config.forecastLines = [
			ForecastLineConfig(
				id: "", name: CardWords.line(1), accounts: config.forecastAccounts, accountNames: config.forecastAccountNames,
				conditions: config.conditions, conditionsOr: config.conditionsOr
			)
		]
		lineRows = RowIdentities(count: 1)
	}

	private func line(_ id: UUID) -> Binding<ForecastLineConfig> {
		Binding(
			get: { lineRows.index(of: id).flatMap { lines[safe: $0] } ?? ForecastLineConfig(id: "", name: "", accounts: nil, accountNames: [], conditions: [], conditionsOr: false) },
			set: { line in
				guard let index = lineRows.index(of: id), lines.indices.contains(index) else { return }
				model.config.forecastLines?[index] = line
			}
		)
	}

	/// `ForecastSeriesEditor.tsx`: a name, filters and their operator per
	/// line. Saved accounts show read only and can only be cleared.
	@ViewBuilder private var linesSection: some View {
		SectionHeader(CardWords.linesSection)
		ForEach(lineRows.rows.filter { lines.indices.contains($0.index) }) { row in
			let index = row.index, shown = lines[index], line = line(row.id)
			VStack(alignment: .leading, spacing: Spacing.s2) {
				HStack(spacing: Spacing.s2) {
					ForecastLineKey(index: index)
					TextField(
						CardWords.line(index + 1),
						text: Binding(get: { shown.name }, set: { line.wrappedValue.name = String($0.prefix(80)) })
					)
					.veritasField()
					.labelsHidden()
					.accessibilityLabel("\(CardWords.line(index + 1)) name")
					Button {
						guard !NSEvent.isRepeatClick() else { return }
						model.config.forecastLines?.remove(at: index)
						lineRows.remove(at: index)
					} label: {
						Image(systemName: "minus.circle")
					}
					.buttonStyle(.icon)
					.disabled(lines.count == 1)
					.help(CardWords.removeLine)
					.accessibilityLabel("Remove \(CardWords.line(index + 1).lowercased())")
				}
				if shown.accounts != nil {
					Text(CardWords.savedAccounts(shown.accountNames))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
					Button(CardWords.clearAccountLimit) {
						line.wrappedValue.accounts = nil
						line.wrappedValue.accountNames = []
					}
					.buttonStyle(.ghost)
				}
				if shown.conditions.isEmpty {
					Text(CardWords.noTransactionFilters)
						.foregroundStyle(.textSecondary)
				}
				ConditionsEditor(conditions: line.conditions, matchAny: line.conditionsOr, names: model.names, style: model.numberStyle)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.containerIdentifier("cardEditor.line.\(index)")
			Divider().overlay(Color.separator)
		}
		Button(CardWords.addLine) {
			model.config.forecastLines?.append(
				ForecastLineConfig(id: "", name: CardWords.line(lines.count + 1), accounts: nil, accountNames: [], conditions: [], conditionsOr: false)
			)
			lineRows.append()
		}
		.buttonStyle(.secondary)
		.disabled(lines.count >= Int(model.config.forecastMaxLines))
		.accessibilityIdentifier("cardEditor.addLine")
		.onChange(of: lines.count) { lineRows.match(count: lines.count) }
		Text(CardWords.linesHint)
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}
}
