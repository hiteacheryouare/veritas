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
			#expect(model.statementPacket(year: 2025) == nil && model.pins.isEmpty)
			await model.redo()
			#expect(model.statementPacket(year: 2025) == packet)

			await model.closeBudget()
			#expect(settings.packetsAndPins(for: document).isEmpty)
			await model.reopen(document: document)
			#expect(model.statementPacket(year: 2025) == packet && model.pins == [.report(.netProfit), .goal(id: "g")])
			#expect(model.alert == nil)
		}
	}
}
