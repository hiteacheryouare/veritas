import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Bills screen on the stub budget, light and dark, into target/screenshots/bills.
@MainActor
struct BillsScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/bills")
		.standardizedFileURL
	static let size = CGSize(width: 1280, height: 900)
	static let narrowest = CGSize(width: PageMinimumWidthTests.available, height: 1_400)

	private func loaded() async -> (WorkspaceModel, BillsModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = BillsModel(workspace: workspace)
		await model.load()
		return (workspace, model)
	}

	@Test func screen() async throws {
		let (workspace, model) = await loaded()
		let overview = try #require(model.overview)
		#expect(overview.needsYou.map(\.billId) == ["car", "electric"], "a missed bill, then one due today")
		#expect(overview.comingUp.map(\.billId) == ["music", "paycheck", "rent", "phone", "internet", "insurance"])
		#expect(overview.paidCards.map(\.billId) == ["rent", "phone", "internet", "paycheck"])
		try render(BillsScreen(workspace: workspace, model: model), named: "bills", size: CGSize(width: Self.size.width, height: 1_200))
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-narrowest", size: Self.narrowest)
	}

	@Test func showingAccounts() async throws {
		let (workspace, model) = await loaded()
		AppPreferences.store.set(true, forKey: BudgetPreferences.billsShowDetailsKey)
		defer { AppPreferences.store.removeObject(forKey: BudgetPreferences.billsShowDetailsKey) }
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-accounts", size: CGSize(width: Self.size.width, height: 1_200))
	}

	@Test func payPopover() async throws {
		let (_, model) = await loaded()
		let overview = try #require(model.overview)
		let cards = overview.needsYou + overview.comingUp
		let car = try #require(cards.first { $0.billId == "car" })
		let paycheck = try #require(cards.first { $0.billId == "paycheck" })
		try render(BillPayPopover(card: car, model: model) {}.background(.surfaceRaised), named: "bills-pay", size: CGSize(width: BillPayPopover.width, height: 220))
		try render(BillPayPopover(card: paycheck, model: model) {}.background(.surfaceRaised), named: "bills-receive", size: CGSize(width: BillPayPopover.width, height: 220))
	}

	@Test func timeline() async throws {
		let (workspace, model) = await loaded()
		#expect(model.timelineMonths.map(\.month) == ["2026-11", "2026-12"])
		try render(BillsScreen(workspace: workspace, model: model, showsTimeline: true), named: "bills-timeline", size: Self.size)
		try render(BillsScreen(workspace: workspace, model: model, showsTimeline: true), named: "bills-timeline-narrowest", size: Self.narrowest)
	}

	/// The route column takes only what its widest route needs, so at 927 with the
	/// sidebar open a bill's name isn't cut short beside an empty stretch of route.
	@Test func theTimelinesRoutesGiveTheirSpareRoomToTheNames() async throws {
		let (_, model) = await loaded()
		let routes = model.timeline.compactMap { model.bill($0.billId).map(model.route) }
		try #require(!routes.isEmpty)
		let width = BillTimeline.routeWidth(routes)
		let font = NSFont.systemFont(ofSize: TextSize.body.rawValue)
		for route in routes {
			#expect(NSAttributedString(string: route, attributes: [.font: font]).size().width <= width, "\(route) fits its column of \(width)")
		}
		#expect(width < BillTimeline.widestRoute, "the stub's routes are short, so the column gives room back: \(width)")
		#expect(BillTimeline.routeWidth([String(repeating: "Checking → Groceries ", count: 4)]) == BillTimeline.widestRoute, "a long route stops at the widest the column goes")
	}

	/// The column is measured with AppKit but drawn by SwiftUI, so a route that
	/// draws even a point wider than it measured would end in an ellipsis. Every
	/// route here is under `widestRoute`, where cutting short is the design.
	@Test func everyRouteDrawsWholeInTheColumnMeasuredForIt() async throws {
		let (_, model) = await loaded()
		let stub = model.timeline.compactMap { model.bill($0.billId).map(model.route) }
		let worst = ["Joint Checking → 🛒 Groceries", "Crédit Agricole → Épargne", "Visa ••4417 → Utilities", "WWWWWWW → MMMMMM", "Checking → Car Loan"]
		for routes in [stub, worst, [worst[0]], [worst[3]]] {
			let width = BillTimeline.routeWidth(routes)
			for route in routes {
				let drawn = NSHostingView(rootView: Text(route).font(.text(.body)).fixedSize()).fittingSize.width
				#expect(drawn <= width, "\(route) draws \(drawn) wide in a column of \(width)")
			}
		}
	}

	@Test func monthlyEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("internet")))
		let editing = try #require(model.editing)
		#expect(editing.rule?.patterns.count == 2)
		try render(BillEditor(model: model, editing: editing), named: "editor-monthly", size: CGSize(width: 580, height: 760))
	}

	/// BL-5 rule 13: every active income bill says a hand-typed deposit is
	/// counted twice; expense, paused and ended bills don't, and Dismiss lasts the session.
	@Test func anIncomeBillWarnsThatATypedDepositCountsTwice() async throws {
		let (_, model) = await loaded()
		#expect(model.bills.filter(BillsModel.warnsOfDoubleCount).map(\.id) == ["paycheck"])
		await model.edit(try #require(model.bill("paycheck")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-income-counted-twice", size: CGSize(width: 580, height: 820))
		model.dismissedCountedTwice.insert("paycheck")
		try render(BillEditor(model: model, editing: editing), named: "editor-income-dismissed", size: CGSize(width: 580, height: 820))
	}

	@Test func estimateEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("electric")))
		var editing = try #require(model.editing)
		editing.draft.autoPost = true
		try render(BillEditor(model: model, editing: editing), named: "editor-estimate", size: CGSize(width: 580, height: 760))
	}

	@Test func extraSettingsEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("phone")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-extra-settings", size: CGSize(width: 580, height: 760))
	}

	@Test func customRuleEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("rent")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-custom-rule", size: CGSize(width: 580, height: 760))
	}

	func render(_ view: some View, named name: String, size: CGSize, settle: TimeInterval = 0.4) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		AccentSelection.shared.choice = .default
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accent).background(.surfaceWindow))
			host.frame.size = size
			let window = KeyWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(settle))
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
