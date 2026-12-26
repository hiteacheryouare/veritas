import Foundation
import Testing
import UniformTypeIdentifiers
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
		let (pictures, held) = AsyncStream.makeStream(of: Data.self)
		let reading = model.read {
			var arrived = pictures.makeAsyncIterator()
			return try #require(await arrived.next())
		}
		#expect(model.isReading, "Save waits for it from the moment it's dropped")
		model.choose(.icon("house"))
		#expect(!model.isReading)
		held.yield(try png(width: 12, height: 9))
		await reading.value
		#expect(model.choice == .icon("house"))
		#expect(model.problem == nil)
	}

	@Test func aFileThatIsNotAPictureIsRefusedAndTheOldChoiceStays() async {
		let model = IconPickerModel(.icon("house"), defaults: InMemoryDefaults())
		await model.takeImage(Data("not a picture".utf8)).value
		#expect(model.problem != nil)
		#expect(model.choice == .icon("house"))
		#expect(model.tab == .image, "the problem shows where the picture was dropped")
	}

	/// A browser's drag carries the picture and the web address it came from.
	private func dragged(address: String, picture: Data?) -> NSItemProvider {
		let provider = NSItemProvider()
		provider.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) { answer in
			answer(Data(address.utf8), nil)
			return nil
		}
		if let picture {
			provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { answer in
				answer(picture, nil)
				return nil
			}
		}
		return provider
	}

	@Test func aPictureDraggedFromABrowserIsTakenFromItsOwnData() async throws {
		let model = IconPickerModel(.letter, defaults: InMemoryDefaults())
		await model.takeImage(from: [dragged(address: "https://pictures.invalid/cat.png", picture: try png(width: 12, height: 9))]).value
		guard case .image = model.choice else { return #expect(Bool(false), "\(model.choice), \(model.problem ?? "")") }
		#expect(model.problem == nil)
	}

	@Test func aWebAddressWithNoPictureSaysSoAndKeepsTheOldChoice() async {
		let model = IconPickerModel(.icon("house"), defaults: InMemoryDefaults())
		await model.takeImage(from: [dragged(address: "https://pictures.invalid/cat.png", picture: nil)]).value
		#expect(model.problem == IconWords.noPicture)
		#expect(model.choice == .icon("house"))
		#expect(!model.isReading)
	}

	@Test func aPictureFileIsReadFromTheFile() async throws {
		let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
		try png(width: 12, height: 9).write(to: file)
		defer { try? FileManager.default.removeItem(at: file) }
		let model = IconPickerModel(.letter, defaults: InMemoryDefaults())
		await model.takeImage(from: [try #require(NSItemProvider(contentsOf: file))]).value
		guard case .image = model.choice else { return #expect(Bool(false), "\(model.choice), \(model.problem ?? "")") }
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
