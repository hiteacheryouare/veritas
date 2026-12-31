import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

extension View {
	/// Edit… on a report opens this over the page the report is on.
	func reportEditor(_ model: CustomReportsModel) -> some View {
		takeover(isPresented: Binding(get: { model.draft != nil }, set: { if !$0 { model.cancelEditing() } }), size: .large) {
			ReportEditor(model: model)
		}
	}
}

/// Actual's report settings in the card editor's two panes, saved back in Actual's format.
struct ReportEditor: View {
	let model: CustomReportsModel
	@State private var draft: ReportDraft
	@State private var opened: ReportDraft
	@State private var fixedFirst: Month
	@State private var fixedLast: Month
	@State private var showsMore: Bool

	init(model: CustomReportsModel) {
		self.model = model
		let draft = model.draft ?? CustomReportsModel.blank
		let thisMonth = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		_draft = State(initialValue: draft)
		_opened = State(initialValue: draft)
		_fixedFirst = State(initialValue: Month(date: draft.settings.startDate) ?? thisMonth.adding(months: -5))
		_fixedLast = State(initialValue: Month(date: draft.settings.endDate) ?? thisMonth)
		_showsMore = State(initialValue: !draft.conditions.isEmpty)
	}

	private var thisMonth: Month { Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1) }

	var body: some View {
		EditorShell(
			title: model.isCreating ? ReportCardWords.newReportTitle : ReportCardWords.editing(opened.settings.name),
			saveTitle: model.isCreating ? ReportCardWords.createReport : ReportCardWords.save,
			isNew: model.isCreating,
			hasChanges: draft != opened,
			missing: draft.settings.name.trimmingCharacters(in: .whitespaces).isEmpty ? ReportCardWords.enterReportName : nil,
			canReset: draft != opened,
			reset: startAgain,
			save: {
				if !model.isCreating, draft == opened { return true }
				model.draft = draft
				return await model.save()
			}
		) {
			controls
		} preview: {
			preview
		}
		.task(id: draft) {
			try? await Task.sleep(for: .milliseconds(150))
			guard !Task.isCancelled, model.draft != nil else { return }
			model.draft = draft
			await model.refreshPreview()
		}
		.containerIdentifier("sheet.reportEditor")
	}

	@ViewBuilder private var preview: some View {
		Group {
			if let problem = model.previewProblem {
				ProblemNote(text: problem)
					.padding(Spacing.s4)
					.accessibilityIdentifier("reportEditor.problem")
			} else if let view = model.preview {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(draft.settings.name)
						.font(.text(.heading, weight: .semibold))
						.lineLimit(1)
					CustomReportCard(view: view, format: model.format)
						.frame(maxHeight: .infinity)
				}
				.padding(Spacing.s4)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
				.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
				.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
				.allowsHitTesting(false)
			} else {
				ScreenState(kind: .loading)
			}
		}
		.frame(width: 408, height: 324)
		.motion(.fast, value: model.preview)
		.accessibilityIdentifier("reportEditor.preview")
	}

	@ViewBuilder private var controls: some View {
		EditorField(ReportCardWords.name) {
			TextField(ReportCardWords.name, text: $draft.settings.name)
				.veritasField()
				.accessibilityIdentifier("customReport.name")
		}
		EditorField(ReportCardWords.show) {
			Picker(ReportCardWords.show, selection: Binding(get: { draft.settings.totalMode }, set: setTotals)) {
				Text(ReportCardWords.totals).tag(true)
				Text(ReportCardWords.overTime).tag(false)
			}
			.segmentedChoice()
			.accessibilityIdentifier("customReport.mode")
		}
		EditorField(ReportCardWords.dateRange) {
			Picker(ReportCardWords.dateRange, selection: Binding(get: { draft.settings.dateStatic ? "" : (draft.settings.dateRange ?? "") }, set: setRange)) {
				ForEach(ReportDateRanges.names, id: \.self) { Text(ReportDateRanges.title($0)).tag($0) }
				Text(ReportCardWords.fixedDates).tag("")
			}
			.accessibilityIdentifier("customReport.range")
		}
		if draft.settings.dateStatic {
			EditorMonth(title: ReportCardWords.from, month: Binding(get: { fixedFirst }, set: { fixedFirst = $0; applyFixed() }), through: thisMonth)
			EditorMonth(title: ReportCardWords.to, month: Binding(get: { fixedLast }, set: { fixedLast = $0; applyFixed() }), through: thisMonth)
		}
		EditorField(ReportCardWords.groupBy) {
			Picker(ReportCardWords.groupBy, selection: $draft.settings.groupBy) {
				ForEach([ReportGrouping.category, .group, .payee, .account, .interval], id: \.self) { Text($0.title).tag($0) }
			}
			.accessibilityIdentifier("customReport.groupBy")
		}
		EditorField(ReportCardWords.balance) {
			Picker(ReportCardWords.balance, selection: $draft.settings.balanceType) {
				ForEach([ReportBalanceKind.payment, .deposit, .net, .netPayment, .netDeposit], id: \.self) { Text($0.title).tag($0) }
			}
			.accessibilityIdentifier("customReport.balance")
		}
		MoreOptions(identifier: "customReport.more", isExpanded: $showsMore) {
			VStack(alignment: .leading, spacing: Spacing.s4) { more }
		}
	}

	@ViewBuilder private var more: some View {
		EditorField(ReportCardWords.chart) {
			Picker(ReportCardWords.chart, selection: Binding(get: { ReportGraph(draft.settings.graphType) }, set: { draft.settings.graphType = $0.rawValue })) {
				ForEach(ReportGraph.allCases.filter { draft.settings.totalMode ? $0.drawsTotals : true }, id: \.self) { Text($0.title).tag($0) }
			}
			.accessibilityIdentifier("customReport.graph")
		}
		if !draft.settings.totalMode || draft.settings.groupBy == .interval {
			EditorField(ReportCardWords.interval) {
				Picker(ReportCardWords.interval, selection: $draft.settings.interval) {
					ForEach([ReportIntervalUnit.daily, .weekly, .monthly, .quarterly, .yearly], id: \.self) { Text($0.title).tag($0) }
				}
			}
		}
		EditorField(ReportCardWords.sortBy) {
			Picker(ReportCardWords.sortBy, selection: $draft.settings.sortBy) {
				ForEach([ReportSortOrder.descending, .ascending, .name, .budget], id: \.self) { Text($0.title).tag($0) }
			}
		}
		VStack(alignment: .leading, spacing: Spacing.s3) {
			EditorToggle(ReportCardWords.showEmpty, isOn: $draft.settings.showEmpty)
			EditorToggle(ReportCardWords.showOffBudget, isOn: $draft.settings.showOffBudget)
			EditorToggle(ReportCardWords.showHiddenEnvelopes, isOn: $draft.settings.showHidden)
			EditorToggle(ReportCardWords.showNoEnvelope, isOn: $draft.settings.showUncategorized)
			if !draft.settings.dateStatic {
				EditorToggle(ReportCardWords.includeCurrent, isOn: $draft.settings.includeCurrent)
			}
			if !draft.settings.totalMode {
				EditorToggle(ReportCardWords.trimIntervals, isOn: $draft.settings.trimIntervals)
			}
		}
		SectionHeader(ReportCardWords.filters)
		if model.canEditFilters {
			ConditionsEditor(conditions: $draft.conditions, matchAny: $draft.conditionsOr, names: model.names, style: model.numberStyle)
		} else {
			Text(ReportCardWords.filterCount(draft.settings.conditions.count)).foregroundStyle(.textSecondary)
		}
	}

	/// Actual's totals can't draw a line or an area, so switching to them picks bars.
	private func setTotals(_ totals: Bool) {
		draft.settings.totalMode = totals
		if totals, !ReportGraph(draft.settings.graphType).drawsTotals { draft.settings.graphType = ReportGraph.bar.rawValue }
	}

	private func setRange(_ name: String) {
		if name.isEmpty { applyFixed() } else { draft.setLiveRange(name) }
	}

	private func startAgain() {
		draft = opened
		fixedFirst = Month(date: opened.settings.startDate) ?? thisMonth.adding(months: -5)
		fixedLast = Month(date: opened.settings.endDate) ?? thisMonth
	}

	private func applyFixed() {
		draft.setFixedRange(first: fixedFirst, last: fixedLast)
	}
}
