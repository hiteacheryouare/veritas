import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct IconCatalogTests {
	@Test func aBillsNameSuggestsItsSymbolAndTheEnvelopeIsAskedSecond() {
		#expect(IconCatalog.suggestion(name: "City Water", envelope: nil) == "drop")
		#expect(IconCatalog.suggestion(name: "Piano lessons", envelope: "Pets") == "graduationcap", "the name comes first")
		#expect(IconCatalog.suggestion(name: "Northside", envelope: "🐶 Pets") == "pawprint")
		#expect(IconCatalog.suggestion(name: "Caroline", envelope: nil) == nil, "a word inside a word isn't one: no car")
		#expect(IconCatalog.suggestion(name: "", envelope: nil) == nil)
	}

	@Test func searchFindsAWordsStartInAnyCaseAndKeepsTheGroups() {
		let symbols = { (query: String) in IconCatalog.matching(query).flatMap(\.icons).map(\.symbol) }
		#expect(symbols("GROC") == ["cart"])
		#expect(symbols("tüition") == ["graduationcap"])
		#expect(symbols("cloud sto") == ["icloud"], "every part has to match")
		#expect(symbols("zzz").isEmpty)
		#expect(symbols("  ") == IconCatalog.all.map(\.symbol), "an empty search shows them all")
	}

	@Test func everySymbolIsListedOnceAndHasItsOwnWord() {
		#expect(Set(IconCatalog.all.map(\.symbol)).count == IconCatalog.all.count)
		#expect(Set(IconCatalog.all.map(\.word)).count == IconCatalog.all.count, "VoiceOver tells them apart")
	}
}

@MainActor
struct IconPickerModelTests {
	@Test func theEmojiFieldHoldsOneEmojiAndDropsLetters() {
		let model = IconPickerModel(.letter, defaults: InMemoryDefaults())
		model.emojiText = "🚲"
		#expect(model.choice == .icon("🚲"))
		model.emojiText = "🚲🎻"
		#expect(model.emojiText == "🎻")
		#expect(model.choice == .icon("🎻"))
		model.emojiText = "🎻a"
		#expect(model.emojiText.isEmpty)
		#expect(model.choice == .icon("🎻"), "a stray letter doesn't lose the choice")
		model.emojiText = "é"
		#expect(model.emojiText.isEmpty && model.choice == .icon("🎻"), "an accent doesn't make it an emoji")
	}

	@Test func theLastTenEmojiAreRememberedOnce() {
		let defaults = InMemoryDefaults()
		for emoji in ["🚗", "🎧", "🏠", "🐶", "🎓", "🍕", "☕️", "🎁", "🧺", "🚲", "🎻", "🎧"] {
			let model = IconPickerModel(.icon(emoji), defaults: defaults)
			model.remember()
		}
		let recent = IconPickerModel(.letter, defaults: defaults).recentEmoji
		#expect(recent == ["🎧", "🎻", "🚲", "🧺", "🎁", "☕️", "🍕", "🎓", "🐶", "🏠"])
	}

	@Test func aPictureStillBeingReadGivesWayToALaterChoice() async throws {
		let model = IconPickerModel(.letter, defaults: InMemoryDefaults())
		let picture = try png(width: 1_200, height: 900)
		let reading = Task { await model.takeImage(picture) }
		await Task.yield()
		#expect(model.isReading, "Save waits for it")
		model.choose(.icon("house"))
		#expect(!model.isReading)
		await reading.value
		#expect(model.choice == .icon("house"))
		#expect(model.problem == nil)
	}

	@Test func aFileThatIsNotAPictureIsRefusedAndTheOldChoiceStays() async {
		let model = IconPickerModel(.icon("house"), defaults: InMemoryDefaults())
		await model.takeImage(Data("not a picture".utf8))
		#expect(model.problem != nil)
		#expect(model.choice == .icon("house"))
		#expect(model.tab == .image, "the problem shows where the picture was dropped")
	}
}

@MainActor
struct BillCalendarCellTests {
	private func ids(_ month: Month, from weekday: Int) -> [BillCalendarModel.Cell] {
		BillCalendarModel.cells(of: month, firstWeekday: weekday)
	}

	@Test func aMonthIsWholeWeeksFromTheChosenFirstDay() {
		let sunday = ids(Month(year: 2026, month: 11), from: 1)
		#expect(sunday.count == 35, "November 2026 starts on a Sunday")
		#expect(sunday.first?.id == "2026-11-01")
		#expect(sunday.last?.id == "2026-12-05")
		#expect(sunday.filter(\.isInMonth).count == 30)

		let monday = ids(Month(year: 2026, month: 11), from: 2)
		#expect(monday.count == 42)
		#expect(monday.first?.id == "2026-10-26")
		#expect(monday.first?.isInMonth == false)

		#expect(ids(Month(year: 2027, month: 2), from: 2).count == 28, "a February that fits four weeks takes four")
		#expect(ids(Month(year: 2028, month: 2), from: 1).filter(\.isInMonth).last?.id == "2028-02-29")
	}

	@Test func eachDayIsOneCellThroughAClockChange() {
		for month: UInt32 in [3, 11] {
			let cells = ids(Month(year: 2026, month: month), from: 1)
			#expect(Set(cells.map(\.id)).count == cells.count)
		}
	}
}
