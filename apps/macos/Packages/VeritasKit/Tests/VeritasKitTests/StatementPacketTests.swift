import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct StatementPacketTests {
	@Test func theStandardPacketIsTheFourStatementsInTheOrderTheyBuildOn() {
		#expect(StatementPacket.standard().statements == [.incomeStatement, .ownersEquity, .balanceSheet, .cashFlow])
		#expect(StatementPacket.standard().missingStatements.isEmpty)
	}

	@Test func aPrefaceGoesFirstAndThereIsOnlyOne() throws {
		var packet = StatementPacket.standard()
		let added = packet.addPreface()
		let id = try #require(added)
		let second = packet.addPreface()
		#expect(packet.pages.first?.id == id)
		#expect(second == nil)
		#expect(packet.pages.count == 5)
	}

	@Test func customPagesAndChartsGoAnywhereByMovingThem() throws {
		var packet = StatementPacket.standard()
		let custom = packet.addCustomPage()
		packet.setTitle("Year in review", ofPage: custom)
		packet.setText("Spent less on **takeout**.", ofPage: custom)
		let chart = packet.add(chart: .sankey)
		packet.movePages(fromOffsets: IndexSet(integer: 4), toOffset: 0)
		#expect(packet.pages.first?.id == custom)
		packet.movePages(fromOffsets: IndexSet(integer: 5), toOffset: 2)
		#expect(packet.pages.map(\.id).prefix(3).last == chart)
		#expect(packet.pages.count == 6)
		let page = try #require(packet.pages.first { $0.id == custom })
		#expect(page.title == "Year in review" && page.text == "Spent less on **takeout**.")
	}

	@Test func movingDownPutsAPageBeforeTheOneItLandsOn() {
		var packet = StatementPacket(pages: ["a", "b", "c", "d"].map { PacketPage(id: $0, content: .custom(title: $0, text: "")) })
		packet.movePages(fromOffsets: IndexSet(integer: 0), toOffset: 3)
		#expect(packet.pages.map(\.id) == ["b", "c", "a", "d"])
	}

	@Test func removingAPageKeepsItsNoteAndAStatementCanComeBack() {
		var packet = StatementPacket.standard()
		packet.setNote("Cash is held at two banks.", for: .balanceSheet)
		let sheet = packet.pages.first { $0.content == .statement(.balanceSheet) }!
		packet.remove(sheet.id)
		#expect(packet.missingStatements == [.balanceSheet])
		let back = packet.add(statement: .balanceSheet)
		let again = packet.add(statement: .balanceSheet)
		#expect(back != nil)
		#expect(again == nil, "a statement is in the packet once")
		#expect(packet.note(.balanceSheet) == "Cash is held at two banks.")
		packet.setNote("", for: .balanceSheet)
		#expect(packet.notes.isEmpty)
	}

	@Test func resetOrderRestoresTheStatementsAndKeepsEveryPageAndNote() throws {
		var packet = StatementPacket.standard()
		packet.addPreface()
		let custom = packet.addCustomPage()
		packet.setText("My own words", ofPage: custom)
		packet.setNote("A note", for: .cashFlow)
		let balance = try #require(packet.pages.first { $0.content == .statement(.balanceSheet) })
		packet.remove(balance.id)
		packet.movePages(fromOffsets: IndexSet(integer: packet.pages.count - 1), toOffset: 0)
		packet.resetLayout()
		#expect(packet.statements == [.incomeStatement, .ownersEquity, .balanceSheet, .cashFlow])
		#expect(packet.pages.first?.content == .preface(text: ""))
		let kept = try #require(packet.pages.first { $0.id == custom })
		#expect(kept.text == "My own words")
		#expect(packet.note(.cashFlow) == "A note")
		#expect(packet.pages.count == 6)
	}

	@Test func aPacketRoundTripsThroughItsSavedForm() throws {
		var packet = StatementPacket.standard()
		packet.addPreface()
		packet.add(chart: .dashboardCard(id: "card-1", title: "Net worth"))
		packet.setNote("Unaudited.", for: .incomeStatement)
		let decoded = try JSONDecoder().decode(StatementPacket.self, from: JSONEncoder().encode(packet))
		#expect(decoded == packet)
	}

	@Test func eachBudgetAndYearKeepsItsOwnPacket() throws {
		let settings = InMemoryBudgetSettings()
		let one = URL(filePath: "/tmp/one"), two = URL(filePath: "/tmp/two")
		var packet = StatementPacket.standard()
		packet.addPreface()
		settings.setStatementPacket(packet, for: one, year: 2026)
		#expect(settings.statementPacket(for: one, year: 2026) == packet)
		#expect(settings.statementPacket(for: one, year: 2025) == nil)
		#expect(settings.statementPacket(for: two, year: 2026) == nil)
		settings.setStatementPacket(nil, for: one, year: 2026)
		#expect(settings.statementPacket(for: one, year: 2026) == nil)
	}
}
