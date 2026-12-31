import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Reports screens on the stub budget, light and dark, into target/screenshots/reports.
@MainActor
@Suite(.processGlobals)
struct ReportScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/reports")
		.standardizedFileURL
	static let november = Month(year: 2026, month: 11)

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	@Test func netProfit() async throws {
		let workspace = await workspace()
		let model = NetProfitModel(workspace: workspace, thisMonth: Self.november)
		await model.load()
		try render(NetProfitScreen(workspace: workspace, model: model), named: "net-profit", size: CGSize(width: 1100, height: 760))
		model.toggle(.expenses)
		try render(NetProfitScreen(workspace: workspace, model: model), named: "net-profit-categories", size: CGSize(width: 1100, height: 1100))
	}

	@Test func sankey() async throws {
		let workspace = await workspace()
		let model = SankeyModel(workspace: workspace, thisMonth: Self.november)
		await model.choose(.month)
		await model.previous()
		try render(SankeyScreen(workspace: workspace, model: model), named: "sankey", size: CGSize(width: 1100, height: 680))
	}

	@Test func dashboard() async throws {
		let workspace = await workspace()
		let model = DashboardModel(workspace: workspace)
		await model.load()
		for (index, page) in model.sheets.enumerated() {
			model.pageID = page.id
			for width in [1000, 1440] as [CGFloat] {
				try render(DashboardScreen(workspace: workspace, model: model), named: "dashboard-\(index)-\(Int(width))", size: CGSize(width: width, height: 1800))
			}
		}
		model.pageID = model.sheets.first?.id
		model.isEditing = true
		try render(DashboardScreen(workspace: workspace, model: model), named: "dashboard-editing", size: CGSize(width: 1200, height: 860))
	}

	@Test func cardEditorAndGallery() async throws {
		let workspace = await workspace()
		let model = DashboardModel(workspace: workspace)
		await model.load()
		let salary = try #require(model.sheet?.cards.first { $0.id == "salary" })
		let spending = try #require(model.sheet?.cards.first { $0.id == "spending" })
		let went = try #require(model.sheet?.cards.first { $0.kind == .moneyWent })
		for (card, name) in [(salary, "summary"), (spending, "spending"), (went, "money-went")] {
			let editor = CardEditorModel(workspace: workspace, card: card, kind: try #require(card.kind))
			await editor.load()
			try render(CardEditor(model: editor, reports: []) { _ in true }, named: "card-editor-\(name)", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
		}
		let sheet = try #require(model.sheet)
		let gallery = CardGalleryModel(workspace: workspace, sheet: sheet, reports: await model.customReports())
		for choice in gallery.choices { await gallery.draw(choice) }
		try render(CardGallery(model: gallery, add: { _ in }, customize: { _ in }), named: "card-gallery", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
		for group in [CardGroup.suggested, .inAndOut, .lookingAhead, .notesAndNumbers] {
			gallery.group = group
			for choice in gallery.choices { await gallery.draw(choice) }
			try render(CardGallery(model: gallery, add: { _ in }, customize: { _ in }), named: "card-gallery-\(group)", size: CGSize(width: Size.dialogLarge, height: 1700))
		}
	}

	/// The cards of a budget with no transactions, at their smallest and at five columns wide.
	@Test func cardsOfAnEmptyBudget() async throws {
		let workspace = await workspace()
		let model = DashboardModel(workspace: workspace)
		await model.load()
		let format = workspace.format
		func empty(_ content: WidgetView, _ kind: WidgetKind) -> DashboardCard {
			DashboardCard(id: "e", kind: kind, rawKind: "", x: 0, y: 0, width: 5, height: 3, config: .empty, content: content)
		}
		var cards: [DashboardCard] = []
		for card in model.sheet?.cards ?? [] {
			switch card.content {
			case .moneyWent(var went):
				(went.empty, went.noTransactions) = (true, true)
				cards.append(empty(.moneyWent(card: went), .moneyWent))
			case .netProfit(var profit):
				(profit.empty, profit.noTransactions) = (true, true)
				cards.append(empty(.netProfit(card: profit), .netProfit))
			default: break
			}
		}
		#expect(cards.count == 2)
		try render(VStack(alignment: .leading, spacing: Spacing.s4) {
			ForEach(cards, id: \.kind) { card in
				HStack(alignment: .top, spacing: Spacing.s4) {
					ForEach([card.minimumSize.width, 5], id: \.self) { width in
						let size = (width: width, height: card.minimumSize.height)
						let frame = CardPreview.frame(size)
						CardPreview(card: card, format: format, size: size).frame(width: frame.width, height: frame.height)
					}
				}
			}
		}.padding(Spacing.s5), named: "cards-empty-budget")
	}

	@Test func standardReports() async throws {
		let workspace = await workspace()
		for kind in StandardReport.allCases {
			let model = CustomReportsModel(workspace: workspace, thisMonth: Self.november)
			await model.load()
			await model.show(.standard(kind))
			try render(CustomReportPane(model: model) { _ in }, named: "standard-\(kind.rawValue)", size: CGSize(width: 1200, height: 820))
		}
	}

	@Test func customReport() async throws {
		let workspace = await workspace()
		let model = CustomReportsModel(workspace: workspace, thisMonth: Self.november)
		await model.load()
		await model.show(.custom(id: "spending"))
		try render(CustomReportPane(model: model) { _ in }, named: "custom-report", size: CGSize(width: 1200, height: 820))
		await model.edit()
		model.draft?.settings.totalMode = false
		model.draft?.settings.graphType = "StackedBarGraph"
		model.draft?.conditions = [RuleCondition(field: .category, op: .isNot, value: .id(id: "rent")), RuleCondition(field: .amount, op: .gt, value: .amount(amount: 2_000))]
		await model.refreshPreview()
		try render(ReportEditor(model: model), named: "custom-report-editing", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
		model.cancelEditing()
		await model.startNew()
		try render(ReportEditor(model: model), named: "custom-report-new", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
	}

	@Test func reportsAcrossTwoYears() async throws {
		let workspace = await workspace()
		for kind in [StandardReport.netWorth, .incomeVsExpense] {
			let model = CustomReportsModel(workspace: workspace, thisMonth: Self.november)
			await model.show(.standard(kind))
			await model.standard.setCustom(first: Month(year: 2025, month: 11), last: Self.november)
			try render(CustomReportPane(model: model) { _ in }, named: "standard-years-\(kind.rawValue)", size: CGSize(width: 1000, height: 700))
		}
	}

	@Test func drilldown() async throws {
		let workspace = await workspace()
		let model = DrilldownModel(workspace: workspace, title: "Expenses, August 2026", drill: .netProfit(first: "2026-08-01", last: "2026-08-31", line: .expenses, category: nil))
		await model.load()
		try render(DrilldownSheet(model: model), named: "drilldown", size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight))
	}

	func render(_ view: some View, named name: String, size: CGSize? = nil, settle: TimeInterval = 0.4) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = size ?? host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(settle))
			if size == nil { host.frame.size = host.fittingSize }
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
