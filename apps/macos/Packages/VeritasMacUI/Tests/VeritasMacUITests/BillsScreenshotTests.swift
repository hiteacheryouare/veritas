import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Bills screen on the stub budget, light and dark, into target/screenshots/bills.
@MainActor
@Suite(.processGlobals)
struct BillsScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/bills")
		.standardizedFileURL
	static let size = CGSize(width: 1280, height: 900)
	static let narrowest = CGSize(width: PageMinimumWidthTests.available, height: 1_400)

	/// `VERITAS_SCREENSHOT_DAY=2026-11-15` draws the stub on its own day. It
	/// pins the whole process, so run this suite alone with it.
	init() {
		if let day = ProcessInfo.processInfo.environment["VERITAS_SCREENSHOT_DAY"] { AppClock.pin(day: day) }
	}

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
		#expect(overview.comingUp.map(\.billId) == ["music", "rent", "phone", "internet", "insurance"])
		#expect(overview.paychecks.map(\.billId) == ["paycheck"])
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
		let cards = model.cards
		let car = try #require(cards.first { $0.billId == "car" })
		let paycheck = try #require(cards.first { $0.billId == "paycheck" })
		try render(BillPayPopover(card: car, model: model) {}.background(.surfaceRaised), named: "bills-pay", size: CGSize(width: BillPayPopover.width, height: 220))
		try render(BillPayPopover(card: paycheck, model: model) {}.background(.surfaceRaised), named: "bills-receive", size: CGSize(width: BillPayPopover.width, height: 220))
	}

	@Test func calendar() async throws {
		let (workspace, model) = await loaded()
		let calendar = BillCalendarModel(workspace: workspace)
		await calendar.load()
		for (name, size) in [("bills-calendar", Self.size), ("bills-calendar-wide", CGSize(width: 1_440 - Size.sidebar - 1, height: 1_000)), ("bills-calendar-narrowest", Self.narrowest)] {
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: name, size: size)
		}
	}

	/// Six bills on one day: rows say how many more there are, and tiles wrap.
	@Test func crowdedDay() async throws {
		let (workspace, model) = await loaded()
		let electric = try #require(model.bill("electric")?.draft)
		for name in ["Water", "Gas", "Trash", "Renters insurance", "Dance class"] {
			var bill = electric
			bill.name = name
			bill.date = .repeat(repeat: BillRepeat(start: "2026-11-15", interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never))
			#expect(await workspace.perform(.createBill(billId: nil, bill: bill)))
		}
		await model.load()
		let calendar = BillCalendarModel(workspace: workspace)
		await calendar.select("2026-11-15")
		await calendar.load()
		try #require(calendar.day("2026-11-15")?.entries.count == 6)
		for (name, size) in [("bills-calendar-crowded", Self.size), ("bills-calendar-crowded-narrowest", Self.narrowest)] {
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: name, size: size)
		}
	}

	@Test func automations() async throws {
		let (workspace, _) = await loaded()
		let model = BillsModel(workspace: workspace, page: .automations)
		await model.load()
		let overview = try #require(model.automations)
		#expect(overview.needsYou.map(\.billId) == ["savings-move"], "a repeating move filed as scheduled")
		#expect(overview.comingUp.map(\.billId) == ["tires"])
		#expect(overview.finished.map(\.id) == ["gym-fee", "amazon-order"])
		try render(AutomationsScreen(workspace: workspace, model: model), named: "automations", size: Self.size)
		try render(AutomationsScreen(workspace: workspace, model: model), named: "automations-narrowest", size: Self.narrowest)
	}

	@Test func iconPicker() async throws {
		let picture = try Self.picture()
		for (tab, icon) in [("symbol", IconChoice.icon("house")), ("emoji", .icon("🎧")), ("picture", .image(picture))] {
			try render(IconPicker(name: "Rent", icon: icon) { _ in nil }, named: "icon-picker-\(tab)", size: CGSize(width: TakeoverSize.medium.width, height: 640))
		}
	}

	/// A flat square, as someone's uploaded picture.
	static func picture(side: Int = 256) throws -> Data {
		let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
		NSGraphicsContext.saveGraphicsState()
		defer { NSGraphicsContext.restoreGraphicsState() }
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
		NSColor.systemTeal.setFill()
		NSRect(x: 0, y: 0, width: side, height: side).fill()
		NSColor.white.setFill()
		NSBezierPath(ovalIn: NSRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2)).fill()
		return try #require(bitmap.representation(using: .png, properties: [:]))
	}

	/// A budget whose every name is long, through the real core.
	@Test func longNames() async throws {
		try await ClippedTextTests.withLongNames { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			try render(BillsScreen(workspace: workspace, model: model), named: "bills-long-names", size: Self.narrowest)
			let calendar = BillCalendarModel(workspace: workspace)
			await calendar.load()
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: "bills-calendar-long-names", size: Self.narrowest)
			let automations = BillsModel(workspace: workspace, page: .automations)
			await automations.load()
			try render(AutomationsScreen(workspace: workspace, model: automations), named: "automations-long-names", size: Self.narrowest)
			let bill = try #require(model.bills.first { $0.draft?.payeeId != nil && $0.draft?.accountId != nil && $0.draft?.categoryId != nil } ?? model.bills.first { $0.draft != nil })
			await model.edit(bill)
			let editing = try #require(model.editing)
			try render(BillEditor(model: model, editing: editing), named: "editor-long-names", size: CGSize(width: TakeoverSize.medium.width, height: 900))
		}
	}

	@Test func monthlyEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("internet")))
		let editing = try #require(model.editing)
		#expect(editing.rule?.patterns.count == 2)
		try render(BillEditor(model: model, editing: editing), named: "editor-monthly", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	/// BL-5 rule 13: every active income bill says a hand-typed deposit is
	/// counted twice; expense, paused and ended bills don't, and Dismiss lasts the session.
	@Test func anIncomeBillWarnsThatATypedDepositCountsTwice() async throws {
		let (_, model) = await loaded()
		#expect(model.bills.filter(BillsModel.warnsOfDoubleCount).map(\.id) == ["paycheck"])
		await model.edit(try #require(model.bill("paycheck")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-income-counted-twice", size: CGSize(width: TakeoverSize.medium.width, height: 820))
		model.dismissedCountedTwice.insert("paycheck")
		try render(BillEditor(model: model, editing: editing), named: "editor-income-dismissed", size: CGSize(width: TakeoverSize.medium.width, height: 820))
	}

	@Test func estimateEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("electric")))
		var editing = try #require(model.editing)
		editing.draft.autoPost = true
		try render(BillEditor(model: model, editing: editing), named: "editor-estimate", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	@Test func extraSettingsEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("phone")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-extra-settings", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	@Test func customRuleEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("rent")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-custom-rule", size: CGSize(width: TakeoverSize.medium.width, height: 760))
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
