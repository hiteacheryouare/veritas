import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Statements (R-REP-7, design/mockups/statement.html): one statement at a
/// time, shown as the page it prints as.
struct StatementsScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: StatementsModel
	@State private var isChoosingPeriod = false
	@State private var packet: StatementPacketModel?
	@State private var drilldown: DrilldownModel?
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: StatementsModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? StatementsModel(workspace: workspace))
	}

	var body: some View {
		ScrollView([.vertical, .horizontal]) {
			Group {
				if let document = model.document {
					StatementPaper(document: document, format: model.format, drillable: model.drillableLines) { line in
						drilldown = model.drilldown(line)
					}
				} else {
					ScreenState(kind: .loading).frame(minHeight: 200)
				}
			}
			.motion(.fast, value: model.document == nil)
			.padding(.top, Spacing.s2)
			.padding(.horizontal, Spacing.s5)
			.padding(.bottom, Spacing.s6)
			.containerRelativeFrame(.horizontal) { width, _ in max(width, PaperMetrics.width + 2 * Spacing.s5) }
		}
		.background(.surfaceWindow)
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
			ToolbarItem(placement: .navigation) {
				PeriodStepper(canGoForward: model.canGoForward, previous: { Task { await model.previous() } }, next: { Task { await model.next() } }, id: "statements") {
					Button { isChoosingPeriod = true } label: {
						HStack(spacing: Spacing.s1) {
							Text(model.periodLabel).monospacedDigit()
							Image(systemName: "chevron.up.chevron.down").imageScale(.small)
						}
					}
					.buttonStyle(.plain)
					.accessibilityIdentifier("statements.period")
					.popover(isPresented: $isChoosingPeriod, arrowEdge: .bottom) {
						PeriodChooser(model: model) { isChoosingPeriod = false }
					}
				}
			}
			ToolbarItem(placement: .principal) {
				// A pop-up rather than segments: beside the Insights switcher, four segments push Export PDF into the toolbar's overflow.
				Picker("Statement", selection: Binding(get: { model.kind }, set: { kind in Task { await model.show(kind) } })) {
					ForEach(StatementKind.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.pickerStyle(.menu)
				.fixedSize()
				.accessibilityIdentifier("statements.kind")
			}
			ToolbarItem(placement: .primaryAction) {
				Menu {
					Button("\(model.kind.documentTitle)…") {
						guard let document = model.document else { return }
						Task { await StatementExport.run(document, period: model.periodFileName, year: model.statementYear, format: model.format, workspace: workspace) }
					}
					.accessibilityIdentifier("statements.export.current")
					Button("All four statements…") {
						Task { await StatementExport.runSet(model, workspace: workspace) }
					}
					.accessibilityIdentifier("statements.export.all")
					Button("Statement packet…") {
						packet = StatementPacketModel(workspace: workspace, year: model.packetYear, first: model.setFirstDay, last: model.effectiveEnd, periodTitle: model.setPeriodTitle)
					}
					.accessibilityIdentifier("statements.export.packet")
				} label: {
					Label("Export PDF", systemImage: "square.and.arrow.up")
						.labelStyle(.titleAndIcon)
				}
				.disabled(model.document == nil)
				.accessibilityIdentifier("statements.export")
			}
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
