import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// What an import can set up, on the stub budget: onboarding's page and the Budget menu's dialog, light and
/// dark, into target/screenshots/upgrade.
@MainActor
@Suite(.processGlobals)
struct UpgradeScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/upgrade")
		.standardizedFileURL

	private func loaded(longNames: Bool = false) async -> (WorkspaceModel, UpgradeModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil, hasLongNames: longNames), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = UpgradeModel(workspace: workspace, today: "2026-11-22")
		await model.load()
		return (workspace, model)
	}

	private func page(longNames: Bool = false) async throws -> OnboardingFlow {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil, hasLongNames: longNames), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.importActualZip(StubLaunch.zip, skippingUpgrade: false)
		let flow = try #require(workspace.onboarding)
		try #require(flow.step == .upgrade)
		return flow
	}

	private func shoot(_ flow: OnboardingFlow, named name: String) throws {
		for size in [CGSize(width: 1280, height: 800), CGSize(width: 927, height: 560)] {
			try render(OnboardingView(flow: flow, chooseZip: {}).frame(width: size.width, height: size.height), named: "\(name)-\(Int(size.width))", size: size)
		}
	}

	@Test func thePage() async throws {
		let flow = try await page()
		try shoot(flow, named: "page")
		let model = try #require(flow.upgrade)
		model.opened = ["goal:vacation"]
		try shoot(flow, named: "page-goal")
	}

	@Test func eachRowOpened() async throws {
		let (workspace, model) = await loaded()
		let list = UpgradeList(model: model, format: workspace.format).frame(width: 424).padding(24)
		for row in ["goal:vacation", "kind:carloan", UpgradeModel.accountsRow, UpgradeModel.billsRow, "report:networth"] {
			model.opened = [row]
			try render(list, named: "row-\(row.replacingOccurrences(of: ":", with: "-"))")
		}
	}

	@Test func longNamesAndLargeAmounts() async throws {
		let flow = try await page(longNames: true)
		try shoot(flow, named: "long-page")
		try #require(flow.upgrade).opened = ["goal:vacation"]
		try shoot(flow, named: "long-page-goal")
		let (workspace, model) = await loaded(longNames: true)
		let list = UpgradeList(model: model, format: workspace.format).frame(width: 424).padding(24)
		for row in ["kind:carloan", UpgradeModel.accountsRow, UpgradeModel.billsRow] {
			model.opened = [row]
			try render(list, named: "long-row-\(row.replacingOccurrences(of: ":", with: "-"))")
		}
	}

	@Test func theDialog() async throws {
		let (workspace, model) = await loaded()
		try render(UpgradeDialog(model: model, format: workspace.format), named: "dialog", size: CGSize(width: 560, height: 760))
		await model.setDismissed(try #require(model.visible.first { $0.key == "goal:home" }), true)
		model.showsDismissed = true
		#expect(await model.setUp())
		await model.load()
		try render(UpgradeDialog(model: model, format: workspace.format), named: "dialog-set-up", size: CGSize(width: 560, height: 760))
		#expect(model.applied.map(UpgradeWords.label) == ["Goal", "Debt paydown", "Paycheck name and icon", "Bill name and icon"])
	}

	/// MIG-2.4 and MIG-5.4: every change to a figure is there with nothing opened, and what's unsure waits behind a line.
	@Test func theClosedListSaysEveryChangeToAFigure() async throws {
		let (workspace, model) = await loaded()
		let texts = try DrawnText.texts(in: UpgradeList(model: model, format: workspace.format), size: CGSize(width: 560, height: 1000))
		let all = texts.joined(separator: " ")
		#expect(all.contains("Envelopes that aren't in Goals yet move into it, which changes reports by group, in past months too."), "\(all)")
		#expect(all.contains("12 past moves ($3,000.00) will count as debt paydown instead of spending, in past reports too."), "\(all)")
		#expect(all.contains("1 more to check") && !all.contains("Home repairs"), "\(all)")
		#expect(all.contains("1 bill and 1 paycheck get an icon or a clearer name"), "\(all)")
		#expect(all.contains("Net worth 2026"), "Reports has only an unsure one, so it's listed: \(all)")
		#expect(texts.filter { ["Goals", "Debt and savings", "Bills and paychecks", "Reports"].contains($0) } == ["Goals", "Debt and savings", "Bills and paychecks", "Reports"])
	}

	@Test func aGoalThatNeedsATargetOpensWhereItIs() async throws {
		let (workspace, model) = await loaded()
		model.check(try #require(model.visible.first { $0.key == "goal:home" }), true)
		#expect(await model.setUp() == false)
		try render(UpgradeList(model: model, format: workspace.format).frame(width: 424).padding(24), named: "missing-target")
		let all = try DrawnText.texts(in: UpgradeList(model: model, format: workspace.format), size: CGSize(width: 560, height: 1200)).joined(separator: " ")
		#expect(all.contains("Home repairs") && all.contains("Needs a target") && all.contains("Give it a target, or uncheck it."), "\(all)")
	}

	@Test func everyOpenAccountIsListedWithItsTypeOnceAndClosedOnesArent() async throws {
		let (workspace, model) = await loaded()
		#expect(model.accountRows.map(\.chosen.name) == ["Checking", "Savings", "Credit card", "Brokerage", "Car loan"])
		let carLoan = try #require(model.accountRows.first { $0.detected.accountId == "carloan" })
		let vehicle = try #require(carLoan.chosen.choices.first { $0.code == "vehicle" })
		await model.choose(vehicle, for: carLoan)
		#expect(model.pending == [PendingAccountType(accountId: "carloan", label: "vehicle")])
		model.opened = [UpgradeModel.accountsRow]
		let texts = try DrawnText.texts(in: UpgradeList(model: model, format: workspace.format), size: CGSize(width: 560, height: 1200))
		#expect(texts.contains("5 accounts"))
		for row in model.accountRows { #expect(texts.contains { $0.hasPrefix(row.chosen.name) }, "\(texts)") }
		#expect(await model.setUp())
	}

	@Test func setUpThenRevertTheKindAsksFirst() async throws {
		let (_, model) = await loaded()
		#expect(await model.setUp())
		await model.load()
		#expect(model.applied.map(\.key).sorted() == ["bill:gym", "bill:paycheck", "goal:vacation", "kind:carloan"])
		await model.revert("kind:carloan")
		#expect(model.question?.id == "kind:carloan")
		await model.revert("kind:carloan", confirmed: true)
		#expect(!model.applied.map(\.key).contains("kind:carloan"))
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
