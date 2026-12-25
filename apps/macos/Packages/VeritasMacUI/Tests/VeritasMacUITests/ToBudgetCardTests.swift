import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The To Budget hero card and its quick actions on the stub budget
/// (docs/finance/to-budget.md TB-1), light and dark, into
/// target/screenshots/to-budget, and Assign to underfunded run end to end
/// against the stub with its result line and Undo (TB-2.4).
@MainActor
@Suite(.serialized, .processGlobals)
struct ToBudgetCardTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/to-budget")
		.standardizedFileURL

	private func openBudget() async -> (WorkspaceModel, BudgetScreenModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		return (workspace, screen)
	}

	@Test func tb_1_2_thePopoverSaysWhatEachRowWouldDo() async throws {
		let (_, screen) = await openBudget()
		let actions = try #require(screen.toBudgetActions)
		#expect(actions.state == .positive)
		#expect(actions.assign.block == nil, "the stub has an overspent envelope")
		#expect(actions.assign.fills.map(\.name).contains("Dining out"))
		#expect(actions.fundGoals.block == .noGoalNeedsFunding)
		try render(ToBudgetActionsPopover(screen: screen, close: {}, moveToCategory: {}), named: "popover")
		try render(
			ToBudgetCard(sheet: try #require(screen.sheet), dense: false, screen: screen, moveToCategory: {}).frame(width: 900),
			named: "card"
		)
	}

	@Test func tb_2_4_assignToUnderfundedSaysWhatItDidAndUndoes() async throws {
		let (_, screen) = await openBudget()
		let before = try #require(screen.toBudgetActions)
		let toBudget = try #require(screen.sheet).toBudget
		let dining = try #require(screen.envelope("dining"))
		#expect(dining.available < 0)
		await screen.assignToUnderfunded()
		let covered = try #require(screen.envelope("dining"))
		#expect(covered.available >= 0, "TB-3.2: the overspending is covered")
		let assigned = toBudget - (try #require(screen.sheet).toBudget)
		#expect(assigned == before.assign.total, "TB-2.2: To Budget falls by what the popover offered")
		#expect(screen.quickResult == ToBudgetWords.result(assigned: assigned, count: Int(before.assign.envelopes), counting: .envelopes, format: screen.format))
		try render(
			ToBudgetCard(sheet: try #require(screen.sheet), dense: false, screen: screen, moveToCategory: {}).frame(width: 900),
			named: "card-after-assign"
		)
		screen.dismissQuickResult()
		#expect(screen.quickResult == nil)
	}

	@Test func tb_1_1_voiceOverReadsWhatsHeldForNextMonth() async throws {
		let (_, screen) = await openBudget()
		var sheet = try #require(screen.sheet)
		sheet.forNextMonth = 0
		let plain = ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).accessibilityText
		#expect(!plain.contains("held"), "nothing held, nothing said")
		sheet.forNextMonth = 20_000
		let held = ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).accessibilityText
		#expect(held == plain + ", " + screen.format.amount(20_000) + " held for next month", "the line the card shows")
	}

	/// The card takes the person's accent, so each choice is drawn once.
	@Test func tb_1_1_theCardTakesTheChosenAccent() async throws {
		let (_, screen) = await openBudget()
		let sheet = try #require(screen.sheet)
		defer { AccentSelection.shared.choice = .default }
		for choice in AccentChoice.samples {
			AccentSelection.shared.choice = choice
			try render(ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).frame(width: 900), named: "card-accent-\(choice.id)")
		}
	}

	/// At $0 the figure gives way to a check and "All assigned"; VoiceOver still hears the amount.
	@Test func tb_1_1_atZeroTheCardSaysAllAssigned() async throws {
		let (_, screen) = await openBudget()
		let held = try #require(screen.sheet).toBudget
		#expect(await screen.holdForNextMonth(held + (try #require(screen.sheet).forNextMonth)))
		let sheet = try #require(screen.sheet)
		#expect(sheet.toBudget == 0)
		let card = ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {})
		#expect(screen.toBudgetActions?.state == .zero)
		#expect(card.accessibilityText.hasPrefix(ToBudgetWords.allAssigned + ", "))
		#expect(card.accessibilityText.contains(screen.format.currency(0)))
		try render(card.frame(width: 900), named: "card-zero")
		try render(ToBudgetCard(sheet: sheet, dense: true, screen: screen, moveToCategory: {}).frame(width: 900), named: "card-zero-dense")
	}

	/// TB-11: the stats and the bar beside the figure show the core's fields as sent.
	@Test func tb_11_theHeroShowsTheCoresFigures() async throws {
		let (_, screen) = await openBudget()
		let sheet = try #require(screen.sheet)
		let hero = ToBudgetHero(sheet: sheet, format: screen.format)
		#expect(hero.stats.first?.id == "availableFunds")
		#expect(hero.stats.first?.value == screen.format.currency(sheet.availableFunds))
		#expect(hero.stats.first { $0.id == "budgeted" }?.value == screen.format.currency(sheet.budgetedTotal))
		#expect(hero.entries.map(\.weight) == sheet.allocation.map(\.weight))
		let card = ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {})
		#expect(card.accessibilityText.contains(screen.format.currency(sheet.toBudget)), "the card's own sentence still carries To Budget")
		try render(card.frame(width: 900), named: "hero")
		try render(ToBudgetCard(sheet: sheet, dense: true, screen: screen, moveToCategory: {}).frame(width: 900), named: "hero-dense")
		try render(card.frame(width: 560), named: "hero-narrow")
	}

	@Test func tb_11_anOverbudgetedMonthEndsTheLegendWithTheAmountOver() async throws {
		let (_, screen) = await openBudget()
		var sheet = try #require(screen.sheet)
		sheet.toBudget = -15_000
		sheet.forNextMonth = 0
		sheet.allocation = StubBudget.allocation(sheet.groups, held: 0, toBudget: sheet.toBudget, money: sheet.availableFunds)
		let hero = ToBudgetHero(sheet: sheet, format: screen.format)
		#expect(hero.entries.last?.kind == .over)
		#expect(hero.entries.last?.amount == screen.format.currency(15_000))
		#expect(hero.barEntries.allSatisfy { $0.kind != .over }, "the amount over has no width")
		#expect(hero.barEntries.map(\.weight).reduce(0, +) <= sheet.availableFunds, "nothing is drawn wider than the money there is")
		#expect(hero.stats.first { $0.id == "availableFunds" }?.help != nil)
		try render(ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).frame(width: 900), named: "hero-over")
	}

	@Test func tb_11_manyGroupsWrapTheLegendInsteadOfClipping() async throws {
		let (_, screen) = await openBudget()
		var sheet = try #require(screen.sheet)
		sheet.allocation = (1...14).map { AllocationSegment(kind: .group, groupId: "g\($0)", label: "Group number \($0)", amount: Int64($0) * 10_000, weight: Int64($0) * 10_000) }
			+ [AllocationSegment(kind: .toBudget, groupId: nil, label: "To Budget", amount: sheet.toBudget, weight: sheet.toBudget)]
		try render(ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).frame(width: 900), named: "hero-many")
	}

	/// TB-1.1: $0 with nothing budgeted or held is an empty month, not an assigned one.
	@Test func tb_1_1_anEmptyMonthAtZeroIsNotAllAssigned() async throws {
		let (_, screen) = await openBudget()
		var sheet = try #require(screen.sheet)
		sheet.toBudget = 0
		sheet.forNextMonth = 0
		sheet.budgetedTotal = 0
		sheet.allocation = []
		sheet.allAssigned = false
		let card = ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {})
		#expect(!card.accessibilityText.contains(ToBudgetWords.allAssigned))
		#expect(card.accessibilityText.hasPrefix("To Budget"))
		try render(card.frame(width: 900), named: "card-empty-month")
		sheet.allAssigned = true
		#expect(ToBudgetCard(sheet: sheet, dense: false, screen: screen, moveToCategory: {}).accessibilityText.hasPrefix(ToBudgetWords.allAssigned + ", "))
	}

	@Test func tb_1_1_aDenseScreenKeepsTheCardSmaller() async throws {
		let (_, screen) = await openBudget()
		try render(
			ToBudgetCard(sheet: try #require(screen.sheet), dense: true, screen: screen, moveToCategory: {}).frame(width: 900),
			named: "card-dense"
		)
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.3))
			host.frame.size = host.fittingSize
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
