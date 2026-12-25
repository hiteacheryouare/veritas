import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A standard or custom report opened full size, from a tile on Reports or a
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
				ToolbarItem(placement: .primaryAction) { ReportPinButton(workspace: workspace, report: report) }
			}
			.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
			.task(id: workspace.changeCount) { await model.load() }
			.containerIdentifier("screen.reportFocus")
	}
}

/// What a report page's toolbar holds for the report on show: a standard
/// report's period controls, or a custom report's editor.
struct ReportChoiceToolbar: ToolbarContent {
	let model: CustomReportsModel
	@Binding var isChoosingRange: Bool

	var body: some ToolbarContent {
		switch model.choice {
		case .standard:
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
		case .custom:
			ToolbarItem(placement: .primaryAction) { CustomReportEditButton(model: model) }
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

/// The obvious way to pin the report on show.
struct ReportPinButton: View {
	let workspace: WorkspaceModel
	let report: ReportRef

	var body: some View {
		let pin = Pin.report(report)
		let isPinned = workspace.isPinned(pin)
		Button {
			workspace.togglePin(pin)
		} label: {
			Label(isPinned ? "Unpin" : "Pin to Sidebar", systemImage: isPinned ? "pin.slash" : "pin")
		}
		.help(isPinned ? "Unpin from the sidebar" : "Pin to the sidebar")
		.accessibilityIdentifier("report.pin")
	}
}

/// Every report that isn't a widget on the page: the built-in ones, then
/// Statements, Tax and Wrapped, then the custom reports saved in Actual.
/// A tile opens its report full size.
struct ReportTiles: View {
	let workspace: WorkspaceModel
	let reports: [CustomReportItem]
	/// Custom reports already drawn as cards on the page.
	let onPage: Set<String>

	private var tiles: [Tile] {
		[Tile(.netProfit, Screen.netProfit.title), Tile(.sankey, Screen.sankey.title)]
			+ StandardReport.allCases.map { Tile(.standard($0), $0.title) }
			+ [Screen.statements, .tax, .wrapped].map(Tile.init)
			+ reports.filter { !$0.hidden && !onPage.contains($0.id) }.map { Tile(.custom(id: $0.id), $0.name) }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionTitle("More reports")
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Spacing.s3)], spacing: Spacing.s3) {
				ForEach(tiles) { tile in
					Button {
						workspace.go(to: tile.destination, arrival: .drill)
					} label: {
						Label(tile.title, systemImage: "chart.bar")
							.lineLimit(1)
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(.horizontal, Spacing.s4)
							.frame(height: 56)
							.cardSurface()
							.contentShape(.rect(cornerRadius: Radius.section))
					}
					.buttonStyle(.plain)
					.contextMenu {
						if let report = tile.report { PinMenuButton(model: workspace, pin: .report(report)) }
					}
					.accessibilityIdentifier("reportTile.\(tile.id)")
				}
			}
		}
		.containerIdentifier("reports.tiles")
	}

	private struct Tile: Identifiable {
		let destination: Destination
		/// The report a pin keeps. Statements, Tax and Wrapped are pages, not pinnable reports.
		let report: ReportRef?
		let title: String
		let id: String

		init(_ report: ReportRef, _ title: String) {
			destination = report.destination
			self.report = report
			self.title = title
			id = report.rawValue
		}

		init(_ screen: Screen) {
			destination = .screen(screen)
			report = nil
			title = screen.title
			id = screen.rawValue
		}
	}
}
