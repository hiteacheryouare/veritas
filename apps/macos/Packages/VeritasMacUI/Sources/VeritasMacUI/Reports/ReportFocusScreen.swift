import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A standard or custom report opened full size, from a row on Reports or a
/// pin in the sidebar.
struct ReportFocusScreen: View {
	@Bindable var workspace: WorkspaceModel
	let report: ReportRef
	@State private var model: CustomReportsModel
	@State private var drilldown: DrilldownModel?
	@State private var isChoosingRange = false

	init(workspace: WorkspaceModel, report: ReportRef) {
		self.workspace = workspace
		self.report = report
		let choice: ReportChoice = switch report {
		case .standard(let standard): .standard(standard)
		case .custom(let id): .custom(id: id)
		case .netProfit, .sankey, .card: .standard(.netWorth)
		}
		_model = State(initialValue: CustomReportsModel(workspace: workspace, choice: choice))
	}

	private var title: String {
		switch model.choice {
		case .standard(let kind): kind.title
		case .custom(let id): model.items.first { $0.id == id }?.name ?? Screen.reports.title
		}
	}

	var body: some View {
		CustomReportPane(model: model) { drilldown = $0 }
			.background(.surfaceWindow)
			.navigationTitle(title)
			.toolbar {
				ToolbarItem(placement: .navigation) { ReportBackButton(workspace: workspace) }
				ReportChoiceToolbar(model: model, isChoosingRange: $isChoosingRange)
				ToolbarItem(placement: .primaryAction) {
					MoreMenu(identifier: "report.more") {
						if case .custom = model.choice { CustomReportEditButton(model: model) }
						PinMenuButton(model: workspace, pin: .report(report))
					}
				}
			}
			.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
			.reportEditor(model)
			.task(id: workspace.changeCount) { await model.load() }
			.outerContainerIdentifier("screen.reportFocus")
	}
}

/// A standard report's period controls. A custom report keeps its own dates.
struct ReportChoiceToolbar: ToolbarContent {
	let model: CustomReportsModel
	@Binding var isChoosingRange: Bool

	var body: some ToolbarContent {
		if case .standard = model.choice {
			let standard = model.standard
			ToolbarItem(placement: .navigation) {
				PeriodStepper(standard.period.title, canGoForward: standard.canGoForward, previous: { Task { await standard.previous() } }, next: { Task { await standard.next() } }, id: "standard")
			}
			ToolbarItem(placement: .primaryAction) {
				SpanPicker(selection: standard.span, choices: MonthSpan.allCases, title: \.title, id: "standard.range") { span in
					if span == .custom {
						isChoosingRange = true
					} else {
						Task { await standard.choose(span) }
					}
				}
				.veritasPopover(isPresented: $isChoosingRange, arrowEdge: .bottom) {
					MonthRangePicker(period: standard.period, thisMonth: standard.thisMonth) { first, last in
						isChoosingRange = false
						Task { await standard.setCustom(first: first, last: last) }
					}
				}
			}
		}
	}
}

/// Back to the Reports page from a report opened full size.
struct ReportBackButton: View {
	let workspace: WorkspaceModel

	var body: some View {
		Button {
			workspace.go(to: .screen(.reports))
		} label: {
			Label(Screen.reports.title, systemImage: "chevron.left")
		}
		.labelStyle(.titleAndIcon)
		.help("Back to Reports")
		.accessibilityIdentifier("report.back")
	}
}
