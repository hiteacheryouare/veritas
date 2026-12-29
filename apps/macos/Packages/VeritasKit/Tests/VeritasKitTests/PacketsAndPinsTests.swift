import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Statement packets and pins live in the budget, and move there from a Mac
/// that kept them itself.
@MainActor
struct PacketsAndPinsTests {
	static let a = URL(filePath: "/tmp/budgets/a", directoryHint: .isDirectory)
	static let b = URL(filePath: "/tmp/budgets/b", directoryHint: .isDirectory)

	private static func model(_ library: SwitchingLibrary, _ settings: InMemoryBudgetSettings = InMemoryBudgetSettings()) -> WorkspaceModel {
		WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
	}

	private static func packet(preface: String? = nil, page: String? = nil, note: String? = nil) -> StatementPacket {
		var packet = StatementPacket.standard()
		if let preface { packet.pages.insert(PacketPage(content: .preface(text: preface)), at: 0) }
		if let page { packet.pages.append(PacketPage(content: .custom(title: "Page", text: page))) }
		if let note { packet.setNote(note, for: .balanceSheet) }
		return packet
	}

	private static func texts(_ packet: StatementPacket) -> [String] { packet.pages.compactMap(\.text) }

	@Test func whatThisMacKeptMovesIntoTheBudgetInOneStepWhenItOpens() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		let packet = Self.packet(preface: "To the lender")
		settings.setStatementPacket(packet, for: Self.a, year: 2025)
		settings.setPins([.goal(id: "g"), .report(.sankey)], for: Self.a)
		settings.setCollapsedGroups(["housing"], for: Self.a)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)

		#expect(library.kept["a"] == PacketsAndPins(packets: [2025: packet], pins: [.goal(id: "g"), .report(.sankey)]))
		#expect(library.commands.count == 1, "one command is one undo step")
		#expect(model.statementPacket(year: 2025) == packet && model.pins == [.goal(id: "g"), .report(.sankey)])
		#expect(settings.packetsAndPins(for: Self.a).isEmpty && settings.collapsedGroups(for: Self.a) == ["housing"])

		await model.closeBudget()
		await model.reopen(document: Self.a)
		#expect(library.commands.count == 1, "it only happens once")
		#expect(model.pins == [.goal(id: "g"), .report(.sankey)])
	}

	@Test func aMoveThatFailsLeavesEverythingOnThisMacForNextTime() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		settings.setStatementPacket(Self.packet(note: "The car is ours."), for: Self.a, year: 2025)
		library.refusesPacketsAndPins = true
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		#expect(model.alert != nil && model.phase == .open)
		#expect(settings.statementPackets(for: Self.a)[2025]?.note(.balanceSheet) == "The car is ours.")
		#expect(model.statementPacket(year: 2025)?.note(.balanceSheet) == "The car is ours.", "what this Mac kept still shows")

		await model.closeBudget()
		library.refusesPacketsAndPins = false
		await model.reopen(document: Self.a)
		#expect(library.kept["a"]?.packets[2025]?.note(.balanceSheet) == "The car is ours.")
		#expect(settings.packetsAndPins(for: Self.a).isEmpty)
	}

	@Test func aReadOnlyBudgetShowsWhatThisMacKeepsAndChangesNothing() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		library.opensReadOnly = .openElsewhere
		library.kept["a"] = PacketsAndPins(pins: [.goal(id: "inFile")])
		settings.setPins([.goal(id: "here")], for: Self.a)
		settings.setStatementPacket(Self.packet(note: "Kept here"), for: Self.a, year: 2025)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		#expect(model.pins == [.goal(id: "inFile"), .goal(id: "here")])
		#expect(model.statementPacket(year: 2025)?.note(.balanceSheet) == "Kept here")

		model.togglePin(.report(.sankey))
		model.reorderPins([.goal(id: "here")])
		let sheet = StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		#expect(sheet.isReadOnly)
		#expect(model.pins == [.goal(id: "inFile"), .goal(id: "here")] && library.commands.isEmpty)
		#expect(settings.pins(for: Self.a) == [.goal(id: "here")])
	}

	@Test func aSecondMacAddsItsPagesAndNotesToTheFirstMacs() async throws {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		let first = Self.packet(preface: "First preface", page: "Both wrote this", note: "First note")
		library.kept["a"] = PacketsAndPins(packets: [2025: first], pins: [.goal(id: "g")])
		var second = Self.packet(preface: "Second preface", page: "Both wrote this", note: "Second note")
		second.add(chart: .sankey)
		second.setNote("Only here", for: .cashFlow)
		settings.setStatementPacket(second, for: Self.a, year: 2025)
		settings.setPins([.report(.sankey), .goal(id: "g")], for: Self.a)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)

		let packet = try #require(library.kept["a"]?.packets[2025])
		#expect(Self.texts(packet) == ["First preface", "Both wrote this", "Second preface"])
		#expect(packet.pages.starts(with: first.pages), "the first Mac's layout stays as it was")
		#expect(packet.pages.contains { $0.content == .chart(.sankey) })
		#expect(packet.statements.count == 4)
		#expect(packet.note(.balanceSheet) == "First note\n\nSecond note" && packet.note(.cashFlow) == "Only here")
		#expect(model.pins == [.goal(id: "g"), .report(.sankey)])
		#expect(packet.adding(second) == packet, "moving the same packet twice adds nothing")
	}

	@Test func quickPinsAreAllKeptAndAFailureShowsWhatTheBudgetReallyHas() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		for id in ["1", "2", "3"] {
			model.togglePin(.goal(id: id))
			await Task.yield()
		}
		#expect(model.pins.count == 3)
		_ = await model.keptWrite?.value
		#expect(model.pins == ["1", "2", "3"].map { .goal(id: $0) } && library.kept["a"]?.pins == model.pins)

		library.refusesPacketsAndPins = true
		model.togglePin(.goal(id: "4"))
		_ = await model.keptWrite?.value
		#expect(model.alert != nil && model.pins.count == 3)
	}

	@Test func aPacketIsSavedOnAPauseAndTheRestOfTheVisitJoinsIt() async throws {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		sheet.packet.setNote("One", for: .balanceSheet)
		sheet.packet.setNote("One tw", for: .balanceSheet)
		#expect(library.commands.isEmpty, "not on every letter")
		while library.commands.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
		sheet.packet.setNote("One two", for: .balanceSheet)
		await sheet.finish()
		let saves = library.commands.compactMap { if case .setStatementPacket(_, _, let continues) = $0 { continues } else { nil } }
		#expect(saves == [false, true])
		#expect(library.kept["a"]?.packets[2025]?.note(.balanceSheet) == "One two")

		await sheet.finish()
		#expect(library.commands.count == 2, "closing again has nothing to save")
		let next = StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		#expect(next.packet == sheet.packet)
		next.packet.setNote("Three", for: .balanceSheet)
		await next.finish()
		guard case .setStatementPacket(_, _, false)? = library.commands.last else {
			Issue.record("the next visit is a step of its own")
			return
		}
	}

	@Test func closingTheBudgetSavesWhatsStillBeingTyped() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		sheet.packet.setNote("The last words", for: .cashFlow)
		await model.closeBudget()
		#expect(library.kept["a"]?.packets[2025]?.note(.cashFlow) == "The last words")
		#expect(model.statementPacket(year: 2025) == nil)
	}

	@Test func aPacketNeverLandsInTheBudgetOpenedAfterIt() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
		sheet.packet.setNote("For a", for: .cashFlow)
		await model.reopen(document: Self.b)
		#expect(library.kept["a"]?.packets[2025]?.note(.cashFlow) == "For a", "opening another budget saves it first")
		sheet.packet.setNote("Too late", for: .cashFlow)
		await sheet.finish()
		#expect(library.kept["b"] == nil)
	}

	private static func sheet(_ model: WorkspaceModel) -> StatementPacketModel {
		StatementPacketModel(workspace: model, year: 2025, first: "2025-01-01", last: "2025-12-31", periodTitle: "2025")
	}

	private static func note(_ library: SwitchingLibrary) -> String? { library.kept["a"]?.packets[2025]?.note(.balanceSheet) }

	@Test func aRetriedMoveFinishesTheMove() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		settings.setStatementPacket(Self.packet(note: "The car is ours."), for: Self.a, year: 2025)
		library.refusesPacketsAndPins = true
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		library.refusesPacketsAndPins = false
		await model.retryFailedAction()
		#expect(Self.note(library) == "The car is ours.")
		#expect(settings.packetsAndPins(for: Self.a).isEmpty)
	}

	@Test func aPacketStillSavesAfterItsFileIsRenamed() async throws {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		sheet.packet.setNote("Before", for: .balanceSheet)
		await sheet.finish()
		try #require(library.sessions.first).directory = URL(filePath: "/tmp/budgets/renamed", directoryHint: .isDirectory)
		await model.refresh()
		sheet.packet.setNote("Before and after", for: .balanceSheet)
		await sheet.finish()
		#expect(Self.note(library) == "Before and after")
	}

	@Test func aPacketThatCouldntBeSavedKeepsItsTextAndTryAgainWritesTheNewest() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.refusesPacketsAndPins = true
		sheet.packet.setNote("One", for: .balanceSheet)
		await sheet.finish()
		#expect(model.alert != nil && model.statementPacket(year: 2025)?.note(.balanceSheet) == "One")
		sheet.packet.setNote("One two", for: .balanceSheet)
		library.refusesPacketsAndPins = false
		await model.retryFailedAction()
		#expect(Self.note(library) == "One two")
		await sheet.finish()
		#expect(library.commands.count == 1, "nothing is left to save")
	}

	@Test func aPacketThatCantBeSavedAsTheBudgetClosesWaitsOnThisMac() async throws {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		sheet.addPreface()
		let page = try #require(sheet.selection)
		sheet.packet.setText("Dear", ofPage: page)
		sheet.packet.setNote("One", for: .balanceSheet)
		await sheet.finish()
		library.refusesPacketsAndPins = true
		sheet.packet.setText("Dear lender", ofPage: page)
		sheet.packet.setNote("One two", for: .balanceSheet)
		model.togglePin(.goal(id: "g"))
		await model.switchTo(RecentBudgets.Entry(name: "b", document: Self.b))
		#expect(model.overview?.name == "b" && model.alert == nil, "nothing about a shows over b")
		#expect(settings.packetsAndPins(for: Self.b).isEmpty)

		library.refusesPacketsAndPins = false
		await model.reopen(document: Self.a)
		let packet = try #require(library.kept["a"]?.packets[2025])
		#expect(Self.texts(packet) == ["Dear lender"] && packet.note(.balanceSheet) == "One two", "the longer text takes the shorter one's place")
		#expect(model.pins == [.goal(id: "g")] && settings.packetsAndPins(for: Self.a).isEmpty)
	}

	@Test(.timeLimit(.minutes(5))) func aPinSavedAsTheFileChangesElsewhereDoesntWaitForItself() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		library.changedElsewhere = true
		model.togglePin(.goal(id: "g"))
		await model.keptWrite?.value
		await model.reloadSettled()
		#expect(library.sessions.count == 2 && model.phase == .open)
		#expect(library.kept["a"]?.pins == [.goal(id: "g")] && model.pins == [.goal(id: "g")])
	}

	@Test(.timeLimit(.minutes(5))) func aWriteCutShortByAReloadGoesToTheReloadedBudget() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		library.holdsWrite = true
		model.togglePin(.goal(id: "g"))
		while !library.isHoldingWrite { await Task.yield() }
		library.kept["a"] = PacketsAndPins(pins: [.goal(id: "theirs")])
		library.changedElsewhere = true
		await model.refresh()
		#expect(library.sessions.count == 2)
		#expect(model.isPinned(.goal(id: "g")), "the pin stays while it waits")
		library.releaseWrite()
		await model.keptWrite?.value
		#expect(model.alert == nil && library.kept["a"]?.pins == [.goal(id: "g"), .goal(id: "theirs")], "the other Mac's pin stays too")
	}

	@Test(.timeLimit(.minutes(5))) func aPacketTriedAgainAfterAReloadKeepsWhatTheOtherMacWrote() async throws {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.refusesPacketsAndPins = true
		sheet.packet.setNote("Mine", for: .balanceSheet)
		await sheet.finish()
		library.kept["a"] = PacketsAndPins(packets: [2025: Self.packet(note: "Theirs")])
		library.changedElsewhere = true
		await model.refresh()
		#expect(library.sessions.count == 2 && model.statementPacket(year: 2025)?.note(.balanceSheet) == "Theirs\n\nMine")
		library.refusesPacketsAndPins = false
		await model.retryFailedAction()
		#expect(Self.note(library) == "Theirs\n\nMine")
	}

	@Test(.timeLimit(.minutes(5))) func aSheetOpenedAgainAfterThatShowsBothAndKeepsBoth() async throws {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.refusesPacketsAndPins = true
		sheet.packet.setNote("Mine", for: .balanceSheet)
		await sheet.finish()
		library.kept["a"] = PacketsAndPins(packets: [2025: Self.packet(page: "Theirs")])
		library.changedElsewhere = true
		await model.refresh()
		library.refusesPacketsAndPins = false
		let again = Self.sheet(model)
		for text in ["Mine, longer", "Reworded"] {
			again.packet.setNote(text, for: .balanceSheet)
			await again.finish()
			let packet = try #require(library.kept["a"]?.packets[2025])
			#expect(packet.note(.balanceSheet) == text && Self.texts(packet) == ["Theirs"])
		}
	}

	@Test(.timeLimit(.minutes(5))) func aPinTriedAgainAfterAReloadKeepsTheOtherMacsPin() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		library.refusesPacketsAndPins = true
		model.togglePin(.goal(id: "mine"))
		await model.keptWrite?.value
		library.kept["a"] = PacketsAndPins(pins: [.goal(id: "theirs")])
		library.changedElsewhere = true
		await model.refresh()
		#expect(model.pins == [.goal(id: "theirs")])
		library.refusesPacketsAndPins = false
		await model.retryFailedAction()
		#expect(Set(library.kept["a"]?.pins ?? []) == [.goal(id: "mine"), .goal(id: "theirs")])
	}

	@Test(.timeLimit(.minutes(5))) func textThatMeetsAPacketFromANewerVersionWaitsOnThisMac() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.refusesPacketsAndPins = true
		sheet.packet.setNote("Mine", for: .balanceSheet)
		await sheet.finish()
		let newer = PacketsAndPins(packets: [StatementPacketText(year: 2025, content: #"{"hologram":{}}"#)], pins: [])
		library.kept["a"] = newer
		library.changedElsewhere = true
		await model.refresh()
		library.refusesPacketsAndPins = false
		await model.retryFailedAction()
		await model.closeBudget()
		#expect(library.commands.isEmpty && library.kept["a"] == newer)
		#expect(settings.statementPackets(for: Self.a)[2025]?.note(.balanceSheet) == "Mine")
	}

	@Test func addingTheSamePacketAlwaysGivesTheSamePages() {
		let first = Self.packet(preface: "First", page: "One")
		var second = first
		second.setText("Second", ofPage: second.pages[0].id)
		second.setText("Two", ofPage: second.pages[5].id)
		let both = first.adding(second)
		#expect(both == first.adding(second) && Set(both.pages.map(\.id)).count == both.pages.count)
		#expect(Set(Self.texts(both)) == ["First", "Second", "One", "Two"])
	}

	@Test func aPinTakenBackAtOnceStaysOff() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		model.togglePin(.goal(id: "g"))
		model.togglePin(.goal(id: "g"))
		await model.keptWrite?.value
		#expect(model.pins.isEmpty && library.kept["a"]?.pins == [])
		for wait in [0, 1, 2, 3, 5, 8] {
			model.togglePin(.goal(id: "g"))
			for _ in 0..<wait { await Task.yield() }
			model.togglePin(.goal(id: "g"))
			await model.keptWrite?.value
			#expect(model.pins.isEmpty && library.kept["a"]?.pins == [], "after \(wait) turns")
		}
	}

	@Test(.timeLimit(.minutes(5))) func textRewordedDuringASaveReplacesIt() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.holdsWrite = true
		sheet.packet.setNote("First words", for: .balanceSheet)
		let saving = Task { await sheet.finish() }
		while !library.isHoldingWrite { await Task.yield() }
		sheet.packet.setNote("Other words", for: .balanceSheet)
		let closing = Task { await sheet.finish() }
		await Task.yield()
		library.releaseWrite()
		await saving.value
		await closing.value
		#expect(Self.note(library) == "Other words" && model.statementPacket(year: 2025)?.note(.balanceSheet) == "Other words")
	}

	@Test(.timeLimit(.minutes(5))) func closingAsAReloadFinishesStillSavesAndForgetsTheBudget() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		library.changedElsewhere = true
		library.holdsMaintain = true
		let reload = Task { await model.refresh() }
		while !library.isHoldingMaintain { await Task.yield() }
		#expect(model.phase == .open)
		model.togglePin(.goal(id: "g"))
		library.refusesPacketsAndPins = true
		let switching = Task { await model.switchTo(RecentBudgets.Entry(name: "b", document: Self.b)) }
		await Task.yield()
		library.releaseMaintain()
		await switching.value
		await reload.value
		#expect(model.overview?.name == "b" && model.pins.isEmpty && library.kept["b"] == nil)
		#expect(settings.pins(for: Self.a) == [.goal(id: "g")] || library.kept["a"]?.pins == [.goal(id: "g")])
	}

	@Test(.timeLimit(.minutes(5))) func aReloadWaitsForThePacketSheet() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		sheet.sheetOpened()
		sheet.packet.setNote("Typed", for: .balanceSheet)
		#expect(model.holdsReload)
		await sheet.sheetClosed()
		#expect(!model.holdsReload && Self.note(library) == "Typed")
		library.changedElsewhere = true
		await model.refresh()
		#expect(library.sessions.count == 2)
	}

	@Test(.timeLimit(.minutes(5))) func textTypedDuringASaveNeverGoesBack() async {
		let library = SwitchingLibrary()
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let sheet = Self.sheet(model)
		library.holdsWrite = true
		sheet.packet.setNote("One", for: .balanceSheet)
		let saving = Task { await sheet.finish() }
		while !library.isHoldingWrite { await Task.yield() }
		sheet.packet.setNote("One two", for: .balanceSheet)
		await model.refresh()
		#expect(model.statementPacket(year: 2025)?.note(.balanceSheet) == "One two")
		library.releaseWrite()
		await saving.value
		#expect(Self.note(library) == "One")
		#expect(model.statementPacket(year: 2025)?.note(.balanceSheet) == "One two")
		await sheet.finish()
		#expect(Self.note(library) == "One two")

		library.kept["a"]?.packets[2024] = Self.packet(note: "From elsewhere")
		sheet.packet.setNote("One two three", for: .balanceSheet)
		await sheet.finish()
		#expect(model.statementPacket(year: 2024) != nil, "a save shows what else is in the budget now")
	}

	@Test func whatANewerVersionWroteStaysAsItIs() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		library.kept["a"] = PacketsAndPins(
			packets: [StatementPacketText(year: 2025, content: #"{"notes":{},"pages":[{"id":"1","content":{"hologram":{}}}]}"#)],
			pins: ["goal:g", "envelope:e"]
		)
		settings.setStatementPacket(Self.packet(note: "Kept here"), for: Self.a, year: 2025)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		#expect(library.commands.isEmpty && settings.statementPackets(for: Self.a)[2025] != nil)

		let sheet = Self.sheet(model)
		#expect(sheet.isUnread)
		sheet.packet.setNote("Over it", for: .balanceSheet)
		await sheet.finish()
		#expect(library.commands.isEmpty)
		model.togglePin(.goal(id: "h"))
		await model.keptWrite?.value
		#expect(library.commands == [.setPins(pins: ["goal:g", "goal:h", "envelope:e"])])
	}

	private static let theMove = "Move Statement Packets into the File"

	/// A budget that has just moved in what this Mac kept, and what it moved.
	private static func withAMove(_ body: (WorkspaceModel, URL, StatementPacket) async throws -> Void) async throws {
		try await RealBudget.with { budget in
			let (model, document) = (budget.workspace, try budget.document)
			let packet = Self.packet(preface: "To the lender", page: "Two boats", note: "The car isn't counted.")
			await model.closeBudget()
			model.localSettings.setStatementPacket(packet, for: document, year: 2025)
			await model.reopen(document: document)
			try #require(model.overview?.undoName == theMove)
			try await body(model, document, packet)
		}
	}

	/// In the budget or on this Mac as it closed, and shown once when it opens again.
	private static func expectKept(_ packet: StatementPacket, in model: WorkspaceModel, at document: URL, _ what: String) async {
		await model.closeBudget()
		await model.reopen(document: document)
		#expect(model.statementPacket(year: 2025) == packet, "\(what)")
		#expect(model.localSettings.packetsAndPins(for: document).isEmpty, "\(what): the budget has it")
	}

	@Test(.timeLimit(.minutes(10)), arguments: [
		["undo", "window", "quit"],
		["undo", "quit"],
		["edit", "undo", "undo", "window", "quit"],
		["undo", "redo", "window", "quit"],
		["undone", "redo", "window", "quit"],
		["undone", "redo", "undo", "quit", "quit"],
		["window", "undo", "quit"],
	])
	func closingWhileTheMoveIsUndoneNeverLosesTheText(order: [String]) async throws {
		try await Self.withAMove { model, document, packet in
			for wait in 0 ..< 6 {
				if model.overview?.undoName != Self.theMove {
					try await model.session?.perform(.setStatementPacket(year: 2025, content: nil, isContinuing: false))
					await model.closeBudget()
					model.localSettings.setStatementPacket(packet, for: document, year: 2025)
					await model.reopen(document: document)
					try #require(model.overview?.undoName == Self.theMove)
				}
				var steps: [Task<Void, Never>] = []
				for step in order {
					switch step {
					case "edit":
						let sheet = Self.sheet(model)
						sheet.packet.setNote("Quickly", for: .cashFlow)
						await sheet.finish()
					case "undone": await model.undo()
					case "undo": steps.append(Task { await model.undo() })
					case "redo": steps.append(Task { await model.redo() })
					case "window": steps.append(Task { await model.closeWindow() })
					default: steps.append(Task { await model.closeBudget() })
					}
					for _ in 0 ..< wait { await Task.yield() }
				}
				for step in steps { await step.value }
				await Self.expectKept(packet, in: model, at: document, "\(order), \(wait)")
			}
		}
	}

	/// The app stopped with the text both in the budget and here, as it is for a moment on either side of the step.
	@Test func anUndoOrRedoCutShortShowsTheTextOnce() async throws {
		try await Self.withAMove { model, document, packet in
			await model.closeBudget()
			model.localSettings.setStatementPacket(packet, for: document, year: 2025)
			await model.reopen(document: document)
			#expect(model.statementPacket(year: 2025) == packet)
			#expect(model.localSettings.packetsAndPins(for: document).isEmpty)
			await Self.expectKept(packet, in: model, at: document, "cut short")
		}
	}

	@Test(arguments: [false, true]) func anUndoThatFailsLeavesTheTextWhereTheBudgetHasIt(afterWriting: Bool) async throws {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		library.opensWithUndo = true
		let packet = Self.packet(preface: "To the lender")
		settings.setStatementPacket(packet, for: Self.a, year: 2025)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		try #require(settings.packetsAndPins(for: Self.a).isEmpty && library.kept["a"]?.packets[2025] == packet)
		library.undoName = Self.theMove
		library.undoing = { [budget = Self.a] session in
			#expect(settings.statementPackets(for: budget)[2025] == packet, "it's here before it leaves the budget")
			if afterWriting {
				library.kept["a"]?.packets[2025] = nil
				session.announceChange()
			}
			throw FfiError.Storage(message: "The disk is full.")
		}
		await model.undo()
		#expect(model.alert != nil)
		#expect((settings.statementPackets(for: Self.a)[2025] == packet) == afterWriting)
		#expect(model.statementPacket(year: 2025) == packet)
	}

	private static func conflict(otherHas saves: [String] = []) -> DocumentConflict {
		let version = ConflictVersion(side: .other, device: "Another Mac", fileName: "a", savedAt: nil, transactions: 1)
		return DocumentConflict(name: "a", thisMac: version, other: version, folder: URL(filePath: "/tmp"), setAsideName: "a 2", watchesFolder: true, generations: ["2", "1"], otherGenerations: saves + ["1"])
	}

	@Test func aPacketThatCantGoIntoTheFileStaysHereThroughAConflict() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		library.kept["a"] = PacketsAndPins(
			packets: [StatementPacketText(year: 2025, content: #"{"notes":{},"pages":[{"id":"1","content":{"hologram":{}}}]}"#)], pins: []
		)
		library.conflict = Self.conflict()
		let packet = Self.packet(note: "Kept here")
		settings.setStatementPacket(packet, for: Self.a, year: 2025)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		#expect(settings.statementPackets(for: Self.a) == [2025: packet])
		await model.closeBudget()
		#expect(settings.statementPackets(for: Self.a) == [2025: packet])
	}

	@Test(.timeLimit(.minutes(5))) func aPageDeletedOnAnotherMacStaysDeletedAfterAConflict() async {
		let (library, settings) = (SwitchingLibrary(), InMemoryBudgetSettings())
		settings.setStatementPacket(Self.packet(page: "Two boats"), for: Self.a, year: 2025)
		let model = Self.model(library, settings)
		await model.reopen(document: Self.a)
		library.changedElsewhere = true
		await model.refresh()
		#expect(library.sessions.count == 2)
		library.conflict = Self.conflict(otherHas: ["3", "2"])
		await model.refresh()
		await model.closeBudget()
		#expect(settings.packetsAndPins(for: Self.a).isEmpty)
		library.conflict = nil
		library.kept["a"]?.packets[2025] = Self.packet()
		await model.reopen(document: Self.a)
		#expect(model.statementPacket(year: 2025).map(Self.texts) == [])
	}

	@Test(.timeLimit(.minutes(5))) func anUndoWaitsForTheSaveBeforeItAndACloseWaitsForBoth() async {
		let library = SwitchingLibrary()
		library.opensWithUndo = true
		let model = Self.model(library)
		await model.reopen(document: Self.a)
		let undone = Locked(false)
		library.undoing = { _ in undone.set(true) }
		library.holdsWrite = true
		model.togglePin(.goal(id: "g"))
		while !library.isHoldingWrite { await Task.yield() }
		let undo = Task { await model.undo() }
		let close = Task { await model.closeBudget() }
		for _ in 0 ..< 20 { await Task.yield() }
		#expect(!undone.value && model.session != nil)
		library.releaseWrite()
		await close.value
		await undo.value
		#expect(undone.value && model.phase == .empty && library.kept["a"]?.pins == [.goal(id: "g")])
	}

	@Test func packetsAndPinsComeBackFromTheFileItselfAndUndoAsOneStep() async throws {
		try await RealBudget.with { budget in
			let model = budget.workspace
			let document = try budget.document
			let packet = Self.packet(preface: "To the lender", note: "The boat isn't counted.")
			await model.closeBudget()
			let settings = model.localSettings
			settings.setStatementPacket(packet, for: document, year: 2025)
			settings.setPins([.report(.netProfit), .goal(id: "g")], for: document)
			await model.reopen(document: document)
			#expect(model.statementPacket(year: 2025) == packet && model.pins == [.report(.netProfit), .goal(id: "g")])
			#expect(model.overview?.undoName == "Move Statement Packets and Pins into the File")
			await model.undo()
			#expect(settings.packetsAndPins(for: document) == PacketsAndPins(packets: [2025: packet], pins: [.report(.netProfit), .goal(id: "g")]))
			#expect(model.statementPacket(year: 2025) == packet && model.pins.count == 2, "undone, this Mac keeps them again")
			await model.redo()
			#expect(model.statementPacket(year: 2025) == packet)
			#expect(settings.packetsAndPins(for: document).isEmpty)
			await model.undo()
			let sheet = Self.sheet(model)
			sheet.packet.setNote("Neither is the car.", for: .cashFlow)
			await sheet.finish()
			await model.undo()
			#expect(model.statementPacket(year: 2025) == packet && model.pins.count == 2, "undoing an edit leaves what it was made to")
			await model.undo()
			let quick = Self.sheet(model)
			quick.packet.setNote("Quickly", for: .cashFlow)
			await quick.finish()
			let steps = [Task { await model.undo() }, Task { await model.undo() }]
			for step in steps { await step.value }
			#expect(model.statementPacket(year: 2025) == packet && settings.packetsAndPins(for: document).pins.count == 2, "two quick undos take back the edit and the move")
			await model.closeBudget()
			await model.reopen(document: document)
			#expect(model.statementPacket(year: 2025) == packet && model.pins.count == 2)

			await model.closeBudget()
			#expect(settings.packetsAndPins(for: document).isEmpty)
			await model.reopen(document: document)
			#expect(model.statementPacket(year: 2025) == packet && model.pins == [.report(.netProfit), .goal(id: "g")])
			#expect(model.alert == nil)
		}
	}
}
