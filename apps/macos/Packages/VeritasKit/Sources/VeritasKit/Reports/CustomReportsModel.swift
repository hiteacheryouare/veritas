import Foundation
import Observation
import VeritasCore

/// What the Custom reports page shows: one of the standard reports, or a
/// report saved in Actual.
public enum ReportChoice: Hashable, Sendable {
	case standard(StandardReport)
	case custom(id: String)
}

/// Actual's graph types, as its report editor names them.
public enum ReportGraph: String, CaseIterable, Sendable {
	case table = "TableGraph"
	case bar = "BarGraph"
	case stackedBar = "StackedBarGraph"
	case line = "LineGraph"
	case area = "AreaGraph"
	case donut = "DonutGraph"

	public var title: String {
		switch self {
		case .table: "Table"
		case .bar: "Bar"
		case .stackedBar: "Stacked bar"
		case .line: "Line"
		case .area: "Area"
		case .donut: "Donut"
		}
	}

	/// Actual offers these graphs for a total report; the others draw intervals.
	public var drawsTotals: Bool {
		switch self {
		case .table, .bar, .donut: true
		case .stackedBar, .line, .area: false
		}
	}

	public init(_ stored: String?) {
		self = stored.flatMap(ReportGraph.init(rawValue:)) ?? .bar
	}
}

/// The live date ranges Actual's report editor offers (`ReportOptions.dateRange`).
public enum ReportDateRanges {
	public static let names = [
		"This week", "Last week", "This month", "Last month", "Last 3 months", "Last 6 months",
		"Last 12 months", "Year to date", "Last year", "Prior year to date", "All time"
	]

	/// The names are Actual's stored keys, so a different title is for the screen only.
	public static func title(_ name: String) -> String {
		name == "Prior year to date" ? "Last year to date" : name
	}
}

public extension ReportGrouping {
	var title: String {
		switch self {
		case .category: "Envelope"
		case .group: "Group"
		case .categoryGroup: "Envelope group"
		case .payee: "Payee"
		case .account: "Account"
		case .tag: "Tag"
		case .interval: "Interval"
		}
	}
}

public extension ReportBalanceKind {
	var title: String {
		switch self {
		case .payment: "Payment"
		case .deposit: "Deposit"
		case .net: "Net"
		case .netPayment: "Net payment"
		case .netDeposit: "Net deposit"
		case .budgeted: "Budgeted"
		}
	}
}

public extension ReportIntervalUnit {
	var title: String {
		switch self {
		case .daily: "Daily"
		case .weekly: "Weekly"
		case .monthly: "Monthly"
		case .quarterly: "Quarterly"
		case .yearly: "Yearly"
		}
	}
}

public extension ReportSortOrder {
	var title: String {
		switch self {
		case .ascending: "Ascending"
		case .descending: "Descending"
		case .name: "Name"
		case .budget: "Budget"
		}
	}
}

/// The custom report viewer and editor (R-REP-4). Edits preview live and
/// save back in Actual's format, filters included (contract v14).
@MainActor
@Observable
public final class CustomReportsModel: Identifiable {
	public private(set) var items: [CustomReportItem] = []
	/// MIG-3.4's "Show hidden reports": reports a native dashboard card
	/// stands in for are listed only with this on.
	public var showsHiddenReports = false
	public private(set) var choice: ReportChoice = .standard(.netWorth)
	public private(set) var view: CustomReportView?
	/// The report being edited, filters included, with its live preview.
	public var draft: ReportDraft?
	/// True while the draft is a new report that isn't saved yet.
	public private(set) var isCreating = false
	public private(set) var preview: CustomReportView?
	/// The core's error when the draft can't be previewed, shown in place of the preview.
	public private(set) var previewProblem: String?
	/// Why the report on show couldn't be read.
	public private(set) var failure: LoadFailure?
	/// The failure of whichever report is on show, standard or custom.
	public var shownFailure: LoadFailure? {
		if case .standard = choice { standard.failure } else { failure }
	}

	/// Payees, accounts and categories, for the filter editor's pickers.
	public private(set) var names = BudgetNames.empty

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored public let standard: StandardReportModel

	public init(workspace: WorkspaceModel, thisMonth: Month? = nil, choice: ReportChoice = .standard(.netWorth)) {
		self.workspace = workspace
		self.choice = choice
		standard = StandardReportModel(workspace: workspace, thisMonth: thisMonth)
	}

	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var isEditing: Bool { draft != nil }

	public var listed: [CustomReportItem] {
		items.filter { showsHiddenReports || !$0.hidden }
	}

	public var hasHiddenReports: Bool { items.contains(where: \.hidden) }

	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		if let items = await workspace.report({ try await $0.customReports() }) {
			self.items = items
		}
		names = await workspace.budgetNames()
		await show(choice)
	}

	public func show(_ choice: ReportChoice) async {
		if self.choice != choice {
			draft = nil
			view = nil
			failure = nil
		}
		self.choice = choice
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		switch choice {
		case .standard(let kind):
			view = nil
			failure = nil
			await standard.show(kind)
		case .custom(let id):
			let today = WorkspaceModel.today()
			let answer = await workspace.attempt { try await $0.customReport(id, today: today) }
			guard self.choice == choice, let answer else { return }
			switch answer {
			case .success(let read):
				view = read
				failure = nil
			case .failure(let error):
				view = nil
				failure = LoadFailure(error, loading: .report, after: failure)
			}
		}
	}

	public var canEditFilters: Bool { workspace.canEditDashboards }
	public var canCreate: Bool { !isReadOnly && workspace.canEditDashboards }

	public func edit() async {
		guard case .custom(let id) = choice else { return }
		guard let draft = await workspace.report({ try await $0.reportDraft(id) }) else { return }
		isCreating = false
		self.draft = draft
		preview = view
		previewProblem = nil
	}

	/// A new report with Actual's defaults: spending by category over the last six months.
	public static let blank = ReportDraft(settings: CustomReportSettings(
		id: "", name: "New report", startDate: "", endDate: "", dateStatic: false, dateRange: "Last 6 months",
		totalMode: true, groupBy: .category, balanceType: .payment, sortBy: .descending, interval: .monthly,
		graphType: ReportGraph.bar.rawValue, showEmpty: false, showOffBudget: false, showHidden: false,
		showUncategorized: false, includeCurrent: false, trimIntervals: false, conditions: [], conditionsOr: false
	))

	/// Nothing is written until Save.
	public func startNew() async {
		names = await workspace.budgetNames()
		isCreating = true
		draft = Self.blank
		preview = nil
		previewProblem = nil
		await refreshPreview()
	}

	public func setFixedRange(first: Month, last: Month) {
		draft?.setFixedRange(first: first, last: last)
	}

	public func setLiveRange(_ name: String) {
		draft?.setLiveRange(name)
	}

	public func cancelEditing() {
		draft = nil
		preview = nil
		previewProblem = nil
		isCreating = false
	}

	public func refreshPreview() async {
		guard let draft else { return }
		let today = WorkspaceModel.today()
		guard let result = await workspace.attempt({ try await $0.previewReport(draft, today: today) }), self.draft == draft else { return }
		switch result {
		case .success(let preview):
			self.preview = preview
			previewProblem = nil
		case .failure(let error):
			preview = nil
			previewProblem = ErrorPresentation.coreMessage(error)
		}
	}

	@discardableResult
	public func save() async -> Bool {
		guard let draft else { return false }
		if isCreating {
			guard let id = await workspace.change({ try await $0.createReport(draft) }) else { return false }
			choice = .custom(id: id)
		} else {
			guard await workspace.change({ try await $0.saveReport(draft) }) != nil else { return false }
		}
		self.draft = nil
		preview = nil
		previewProblem = nil
		isCreating = false
		await load()
		return true
	}

	/// What the page draws: the preview while editing, else the saved report.
	public var shown: CustomReportView? { draft == nil ? view : preview }
}

/// Actual's dashboards, every widget type drawn natively (R-REP-4, D73).
/// Every change is a partial write through the core: a frame, a config, a
/// widget or a page.
@MainActor
@Observable
public final class DashboardModel {
	nonisolated public static let columns = DashboardSheet.columns

	public private(set) var sheets: [DashboardSheet] = []
	/// False until the first load has finished, so the screen can show it's loading.
	public private(set) var hasLoaded = false
	/// Why the pages couldn't be read, in place of the pages.
	public private(set) var failure: LoadFailure?
	/// A card just added, for the page to scroll to and mark.
	public var landed: String?
	/// Loads started and not yet finished, an overtaken one included.
	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }
	public var pageID: String?
	public var isEditing = false
	/// Payees, accounts and categories, for the widget filter editor's pickers.
	public private(set) var names = BudgetNames.empty

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var canEdit: Bool { !isReadOnly && workspace.canEditDashboards }
	public var canPlace: Bool { !isReadOnly }

	public var sheet: DashboardSheet? {
		sheets.first { $0.id == pageID } ?? sheets.first
	}

	/// The screen reloads on every change while a move or resize reloads too, so
	/// only the latest load lands: an older one never puts a card back.
	@ObservationIgnored private var loadGeneration = 0

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		loadGeneration += 1
		let generation = loadGeneration
		let today = WorkspaceModel.today()
		let loaded = await workspace.attempt { try await $0.dashboardSheets(today: today) }
		guard generation == loadGeneration, let loaded else { return }
		switch loaded {
		case .failure(let error):
			failure = LoadFailure(error, loading: .dashboard, after: failure)
			return
		case .success(let sheets):
			failure = nil
			hasLoaded = true
			self.sheets = sheets
		}
		workspace.noteCardTitles(sheets)
		if pageID == nil || !sheets.contains(where: { $0.id == pageID }) { pageID = sheets.first?.id }
		let names = await workspace.budgetNames()
		guard generation == loadGeneration else { return }
		self.names = names
	}

	/// Clamped as Actual's grid clamps it; the core clamps again.
	public func place(_ card: DashboardCard, x: Int64, y: Int64, width: Int64, height: Int64) async {
		let minimum = card.minimumSize
		let width = min(max(width, minimum.width), Self.columns)
		let height = max(height, minimum.height)
		let x = min(max(x, 0), Self.columns - width)
		// A card can go above the page's first row, but no further than right on top of it.
		let top = sheet?.cards.filter { $0.id != card.id }.map(\.y).min() ?? 0
		let y = max(y, min(top - height, card.y))
		guard (x, y, width, height) != (card.x, card.y, card.width, card.height) else { return }
		if await workspace.perform(.placeWidget(widgetId: card.id, x: x, y: y, width: width, height: height)) {
			await load()
		}
	}

	public func move(_ card: DashboardCard, columns: Int64 = 0, rows: Int64 = 0) async {
		await place(card, x: card.x + columns, y: card.y + rows, width: card.width, height: card.height)
	}

	/// Move ▸ Down or Up, as the compacted grid settles it (`DashboardSheet.placementDown`).
	public func move(_ card: DashboardCard, down: Bool) async {
		guard let sheet, let placement = down ? sheet.placementDown(card) : sheet.placementUp(card),
			let moved = sheet.cards.first(where: { $0.id == placement.id })
		else { return }
		await place(moved, x: moved.x, y: placement.y, width: moved.width, height: moved.height)
	}

	public func resize(_ card: DashboardCard, columns: Int64 = 0, rows: Int64 = 0) async {
		await resize(card, trailing: columns, bottom: rows)
	}

	/// Resizing from an edge or corner: `leading` and `top` edges move the
	/// origin as the size changes, so the opposite edge stays put. The width
	/// stops at the grid's edge, as react-grid-layout clamps it in Actual.
	public func resize(_ card: DashboardCard, leading: Int64 = 0, top: Int64 = 0, trailing: Int64 = 0, bottom: Int64 = 0) async {
		let minimum = card.minimumSize
		let room = leading == 0 ? Self.columns - card.x : card.x + card.width
		let width = max(min(card.width - leading + trailing, room), minimum.width)
		let height = max(card.height - top + bottom, minimum.height)
		let x = leading == 0 ? card.x : card.x + card.width - width
		let y = top == 0 ? card.y : card.y + card.height - height
		await place(card, x: x, y: y, width: width, height: height)
	}

	/// A new card at its default size, in the first gap that holds it.
	@discardableResult
	public func add(_ kind: WidgetKind, config: WidgetConfig = .empty) async -> Bool {
		guard let sheet else { return false }
		let size = kind.defaultSize
		let place = sheet.firstGap(width: size.width, height: size.height, own: kind.isOwn)
		let page = sheet.id
		var config = config
		if kind == .markdown, config.content == nil { config.content = "## Notes" }
		let settings = config
		let id = await workspace.change { try await $0.addWidget(page: page, kind: kind, x: place.x, y: place.y, width: size.width, height: size.height, config: settings) }
		await load()
		landed = id
		return id != nil
	}

	/// What the editor opens on for a card that isn't on the page yet.
	public func editor(adding choice: CardChoice) async -> CardEditorModel? {
		let kind = choice.kind
		let config = choice.config
		let today = WorkspaceModel.today()
		guard let card = await workspace.report({ try await $0.widgetPreview(nil, kind: kind, config: config, today: today) }) else { return nil }
		return CardEditorModel(workspace: workspace, card: card, kind: kind, target: .new)
	}

	public func remove(_ card: DashboardCard) async -> Bool {
		let id = card.id
		let isDone = await workspace.change { try await $0.removeWidget(id) } != nil
		await load()
		return isDone
	}

	public func duplicate(_ card: DashboardCard) async {
		let id = card.id
		let copy = await workspace.change { try await $0.duplicateWidget(id) }
		await load()
		landed = copy
	}

	public func move(_ card: DashboardCard, toPage page: String) async {
		let id = card.id
		await workspace.change { try await $0.moveWidget(id, toPage: page) }
		await load()
	}

	/// Every page but the one on show, for Move to Page.
	public var otherPages: [DashboardSheet] {
		sheets.filter { $0.id != sheet?.id }
	}

	/// MIG-3.7: the report returns to its slot and the report list.
	public func revertUpgrade(_ card: DashboardCard) async {
		let key = "report:\(card.id)"
		let today = WorkspaceModel.today()
		await workspace.change { try await $0.revertMigration(key: key, groupID: nil, confirmed: false, today: today) }
		await load()
	}

	public func createDashboard(named name: String) async {
		let name = name.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty else { return }
		if let id = await workspace.change({ try await $0.createDashboard(named: name) }) {
			await load()
			pageID = id
		}
	}

	public func renameDashboard(to name: String) async {
		guard let id = sheet?.id else { return }
		let name = name.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty else { return }
		await workspace.change { try await $0.renameDashboard(id, to: name) }
		await load()
	}

	/// Move Up and Move Down in the page menu, the keyboard and menu way to
	/// reorder that Actual does by dragging in its page selector.
	public func moveDashboard(by step: Int) async {
		guard let id = sheet?.id, canMoveDashboard(by: step), let index = sheets.firstIndex(where: { $0.id == id }) else { return }
		let after = index + step + (step > 0 ? 1 : 0)
		let before = sheets.indices.contains(after) ? sheets[after].id : nil
		await workspace.change { try await $0.moveDashboard(id, before: before) }
		pageID = id
		await load()
	}

	public func canMoveDashboard(by step: Int) -> Bool {
		guard let id = sheet?.id, let index = sheets.firstIndex(where: { $0.id == id }) else { return false }
		return sheets.indices.contains(index + step)
	}

	public func deleteDashboard() async -> Bool {
		guard let id = sheet?.id, await workspace.change({ try await $0.deleteDashboard(id) }) != nil else { return false }
		pageID = nil
		await load()
		return true
	}

	/// Saved custom reports, for adding one as a widget.
	public func customReports() async -> [CustomReportItem] {
		await workspace.report { try await $0.customReports() } ?? []
	}
}
