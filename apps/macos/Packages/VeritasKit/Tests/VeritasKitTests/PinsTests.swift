import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct PinsTests {
	@Test func aReportKnowsWhereItOpens() {
		#expect(ReportRef.netProfit.destination == .screen(.netProfit))
		#expect(ReportRef.sankey.destination == .screen(.sankey))
		#expect(ReportRef.custom(id: "r").destination == .report(.custom(id: "r")))
		#expect(Pin.account(id: "a").destination == .account(id: "a"))
		#expect(Pin.goal(id: "g").destination == .goal(id: "g"))
	}

	@Test func pinsSurviveEncoding() throws {
		let pins: [Pin] = [.report(.netProfit), .report(.standard(.netWorth)), .report(.custom(id: "r")), .report(.card(id: "w")), .account(id: "a"), .goal(id: "g")]
		let decoded = try JSONDecoder().decode([Pin].self, from: JSONEncoder().encode(pins))
		#expect(decoded == pins)
		#expect(pins.map(\.rawValue).map(Pin.init(rawValue:)) == pins)
		#expect(Pin(rawValue: "goal:") == nil && Pin(rawValue: "report:nothing") == nil && Pin(rawValue: "envelope:e") == nil)
	}

	@Test func aNewPinGoesLastAndTogglingAgainUnpinsIt() async {
		let model = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		model.togglePin(.account(id: "checking"))
		model.togglePin(.goal(id: "laptop"))
		#expect(model.pins == [.account(id: "checking"), .goal(id: "laptop")])
		#expect(model.isPinned(.goal(id: "laptop")))
		model.togglePin(.account(id: "checking"))
		#expect(model.pins == [.goal(id: "laptop")])
		#expect(!model.isPinned(.account(id: "checking")))
	}

	@Test func reorderingKeepsPinsThatCantBeShown() async {
		let model = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		for pin in [Pin.goal(id: "a"), .goal(id: "gone"), .goal(id: "b")] { model.togglePin(pin) }
		model.reorderPins([.goal(id: "b"), .goal(id: "a")])
		#expect(model.pins == [.goal(id: "b"), .goal(id: "a"), .goal(id: "gone")])
	}

	@Test func movingAPinSwapsItWithItsShownNeighbourAndStopsAtTheEnds() async {
		let model = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		for pin in [Pin.goal(id: "a"), .goal(id: "gone"), .goal(id: "b"), .goal(id: "c")] { model.togglePin(pin) }
		let shown: [Pin] = [.goal(id: "a"), .goal(id: "b"), .goal(id: "c")]
		model.movePin(.goal(id: "b"), by: -1, among: shown)
		#expect(model.pins == [.goal(id: "b"), .goal(id: "a"), .goal(id: "c"), .goal(id: "gone")])
		model.movePin(.goal(id: "c"), by: 1, among: [.goal(id: "b"), .goal(id: "a"), .goal(id: "c")])
		#expect(model.pins == [.goal(id: "b"), .goal(id: "a"), .goal(id: "c"), .goal(id: "gone")], "the last pin can't move down")
		model.movePin(.goal(id: "b"), by: -1, among: [.goal(id: "b"), .goal(id: "a"), .goal(id: "c")])
		#expect(model.pins == [.goal(id: "b"), .goal(id: "a"), .goal(id: "c"), .goal(id: "gone")], "the first pin can't move up")
	}

	@Test func pinsAreKeptPerBudgetAndComeBackWithIt() async {
		let settings = InMemoryBudgetSettings()
		let library = SwitchingLibrary()
		let a = URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory)
		let b = URL(filePath: "/tmp/budgets/b", directoryHint: .isDirectory)
		let model = WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: a)
		model.togglePin(.report(.sankey))
		await model.closeBudget()
		#expect(model.pins.isEmpty, "a closed window shows no pins")
		await model.reopen(document: b)
		#expect(model.pins.isEmpty, "another budget starts with none")
		model.togglePin(.goal(id: "x"))
		await model.reopen(document: a)
		#expect(model.pins == [.report(.sankey)], "the first budget's pins are its own")
		_ = await model.keptWrite?.value
		let later = WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await later.reopen(document: b)
		#expect(later.pins == [.goal(id: "x")])
	}

	@Test func theSidebarListsOnlyPinsThatStillExistWithTheirCurrentNames() async {
		let model = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		model.togglePin(.report(.netProfit))
		model.togglePin(.account(id: "missing"))
		model.togglePin(.report(.standard(.cashFlow)))
		let items = await model.pinnedItems()
		#expect(items.map(\.title) == ["Net profit", "Cash flow"])
	}

	private static func sheet(_ cards: [(String, String)]) -> DashboardSheet {
		DashboardSheet(id: "p", name: "Main", cards: cards.map { id, name in
			var config = WidgetConfig.empty
			config.name = name
			return DashboardCard(id: id, kind: .summary, rawKind: "summary-card", x: 0, y: 0, width: 4, height: 2, config: config, content: .missingReport)
		})
	}

	@Test func aPinnedCardFollowsItsRenameAndRemoval() async {
		let model = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		model.togglePin(.report(.card(id: "w")))
		model.noteCardTitles([Self.sheet([("w", "Old name")])])
		#expect(await model.pinnedItems().map(\.title) == ["Old name"])

		let beforeRename = model.cardTitlesRevision
		model.noteCardTitles([Self.sheet([("w", "New name")])])
		#expect(model.cardTitlesRevision != beforeRename, "the sidebar is told to name it again")
		#expect(await model.pinnedItems().map(\.title) == ["New name"])

		let beforeRemoval = model.cardTitlesRevision
		model.noteCardTitles([Self.sheet([])])
		#expect(model.cardTitlesRevision != beforeRemoval)
		#expect(await model.pinnedItems().isEmpty, "a removed card leaves the sidebar")
		#expect(model.pins == [.report(.card(id: "w"))], "and stays pinned in case it comes back")
	}

	@Test func undoRedoAndOutsideChangesMakeTheSidebarNameCardsAgain() async {
		let library = SwitchingLibrary()
		library.opensWithUndo = true
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory))
		model.noteCardTitles([Self.sheet([("w", "Name")])])
		#expect(model.cardTitlesLoaded)

		var revision = model.cardTitlesRevision
		await model.undo()
		#expect(model.cardTitlesRevision != revision)
		#expect(!model.cardTitlesLoaded, "an undo may have renamed or removed a card")

		model.noteCardTitles([Self.sheet([("w", "Name")])])
		revision = model.cardTitlesRevision
		await model.redo()
		#expect(model.cardTitlesRevision != revision)
		#expect(!model.cardTitlesLoaded)

		model.noteCardTitles([Self.sheet([("w", "Name")])])
		revision = model.cardTitlesRevision
		library.sessions.last?.announceChange()
		while model.cardTitlesRevision == revision { await Task.yield() }
		#expect(!model.cardTitlesLoaded, "so does a change another process made")
	}

	@Test func deletingABudgetForgetsItsPins() async {
		let settings = InMemoryBudgetSettings()
		let a = URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory)
		let model = WorkspaceModel(library: SwitchingLibrary(), localSettings: settings, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: a)
		model.togglePin(.report(.sankey))
		settings.setPins([.goal(id: "g")], for: a)
		model.askToDelete(name: "a", document: a)
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(settings.pins(for: a).isEmpty)
	}
}
