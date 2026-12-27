import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Statements (R-REP-7, design/mockups/statement.html): one statement at a
/// time, shown as the page it prints as.
struct StatementsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State fileprivate var model: StatementsModel
	@State fileprivate var isChoosingPeriod = false
	@State private var packet: StatementPacketModel?
	@State fileprivate var drilldown: DrilldownModel?
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: StatementsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? StatementsModel(workspace: workspace))
	}

	var body: some View {
		PageScaffold {
			EmptyView()
		} sections: {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				header
				VStack {
					if model.failure == nil, let document = model.document { paper(document) }
				}
				.frame(maxWidth: .infinity, minHeight: 420, alignment: .top)
				.loads(model.document == nil, failure: model.failure, in: workspace) { await model.load() }
			}
		}
		.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.focusedSceneValue(\.budgetMonths, BudgetMonthActions(
			canGoBack: true,
			canGoForward: model.canGoForward,
			previous: { Task { await model.previous() } },
			next: { Task { await model.next() } }
		))
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Menu {
					Button(model.kind.exportTitle) {
						guard let document = model.document else { return }
						Task { await StatementExport.run(document, period: model.periodFileName, year: model.statementYear, format: model.format, workspace: workspace) }
					}
					.accessibilityIdentifier("statements.export.current")
					Button("All Four Statements…") {
						Task { await StatementExport.runSet(model, workspace: workspace) }
					}
					.accessibilityIdentifier("statements.export.all")
					Button("Statement Packet…") {
						packet = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
					}
					.accessibilityIdentifier("statements.export.packet")
				} label: {
					Label("Export PDF", systemImage: "square.and.arrow.up")
						.labelStyle(.titleAndIcon)
				}
				.menuStyle(.button)
				.buttonStyle(.primary)
				.disabled(model.document == nil || model.failure != nil)
				.accessibilityIdentifier("statements.export")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.takeover(isPresented: Binding(get: { packet != nil }, set: { if !$0 { packet = nil } }), size: .large) {
			if let packet {
				StatementPacketSheet(model: packet) {
					self.packet = nil
					Task { await StatementExport.runPacket(model, packet: packet, workspace: workspace) }
				}
			}
		}
		.task(id: workspace.changeCount) { await model.load() }
		.onFiscalYearChange { await model.fiscalYearChanged() }
		.containerIdentifier("screen.statements")
	}
}

private extension StatementsScreen {
	func paper(_ document: StatementDocument) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			StatementPaper(document: document, format: model.format, drillable: model.drillableLines) { line in
				drilldown = model.drilldown(line)
			}
			Details(.statement, identifier: "statements.details") {
				Text(StatementWords.covers(model.kind))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.top, Spacing.s2)
			}
		}
		.frame(width: PaperMetrics.width)
		.frame(minWidth: 0, maxWidth: .infinity)
	}

	/// The four statements with their dates beside them, or under them when the page is narrow.
	var header: some View {
		ViewThatFits(in: .horizontal) {
			HStack(spacing: Spacing.s4) {
				kinds
				Spacer(minLength: 0)
				period
			}
			VStack(alignment: .leading, spacing: Spacing.s3) {
				kinds
				period
			}
		}
	}

	var kinds: some View {
		HStack(spacing: Spacing.s1) {
			Picker("Statement", selection: Binding(get: { model.kind }, set: { kind in Task { await model.show(kind) } })) {
				ForEach(StatementKind.allCases, id: \.self) { Text($0.title).tag($0) }
			}
			.segmentedChoice()
			.accessibilityIdentifier("statements.kind")
			WhatsThis(model.kind.title, StatementWords.what(model.kind))
		}
	}

	var period: some View {
		PeriodStepper(canGoForward: model.canGoForward, previous: { Task { await model.previous() } }, next: { Task { await model.next() } }, id: "statements") {
			Button { isChoosingPeriod = true } label: {
				HStack(spacing: Spacing.s1) {
					Text(model.periodLabel).monospacedDigit()
					Image(systemName: "chevron.up.chevron.down").imageScale(.small)
				}
			}
			.buttonStyle(.plain)
			.accessibilityIdentifier("statements.period")
			.veritasPopover(isPresented: $isChoosingPeriod, arrowEdge: .bottom) {
				PeriodChooser(model: model) { isChoosingPeriod = false }
			}
		}
	}
}

/// The balance sheet's date, or the other statements' months.
private struct PeriodChooser: View {
	let model: StatementsModel
	@State private var date: Date
	@State private var isCustom: Bool
	let close: () -> Void

	init(model: StatementsModel, close: @escaping () -> Void) {
		self.model = model
		self.close = close
		_date = State(initialValue: Self.date(model.asOf) ?? AppClock.shared.now)
		_isCustom = State(initialValue: model.span == .custom)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			if model.kind.isDated {
				DatePicker("As of", selection: $date, in: ...(Self.date(model.today) ?? AppClock.shared.now), displayedComponents: .date)
					.veritasDatePicker()
					.datePickerStyle(.graphical)
					.labelsHidden()
					.accessibilityIdentifier("statements.asOf")
					.onChange(of: date) { _, chosen in
						Task { await model.setAsOf(WorkspaceModel.today(chosen)) }
					}
					.padding(Spacing.s3)
			} else {
				SpanPicker(selection: isCustom ? .custom : model.span, choices: SankeySpan.allCases, title: \.title, id: "statements.range", showsAllChoices: true) { span in
					if span == .custom {
						isCustom = true
					} else {
						Task { await model.choose(span) }
						close()
					}
				}
				.padding([.top, .horizontal], Spacing.s4)
				if isCustom {
					MonthRangePicker(period: model.period, thisMonth: model.thisMonth) { first, last in
						Task { await model.setCustom(first: first, last: last) }
					}
				} else {
					Spacer().frame(height: Spacing.s1)
				}
			}
		}
	}

	static func date(_ text: String) -> Date? {
		CivilDate.date(text)
	}
}
