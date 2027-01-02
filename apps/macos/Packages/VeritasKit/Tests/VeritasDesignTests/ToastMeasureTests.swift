import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct ToastMeasureTests {
	private static let long = "Deleted 12 transactions and their matching rows in other accounts, including whole splits. Some of this was reconciled, so 3 accounts may no longer match their statements"

	private func size(of message: String, offered width: CGFloat) -> CGSize {
		NSHostingController(rootView: ToastMessage(text: message)).sizeThatFits(in: CGSize(width: width, height: 1_000))
	}

	@Test func aLongMessageStopsAtTheMeasureHoweverMuchRoomThereIs() {
		let line = size(of: "Deleted the transaction", offered: 2_000).height
		let wide = size(of: Self.long, offered: 2_000)
		#expect(wide.width == Size.dialogSmall)
		#expect(wide.height > 2 * line, "three lines, not \(wide.height) pt")
		#expect(size(of: Self.long, offered: 700) == wide)
	}

	@Test func aShortMessageIsOnlyAsWideAsItsText() {
		let short = size(of: "Deleted the transaction", offered: 2_000)
		let text = NSHostingController(rootView: Text("Deleted the transaction").font(.text(.body)).fixedSize()).sizeThatFits(in: CGSize(width: 2_000, height: 1_000))
		#expect(short == text)
	}

	@Test func aNarrowWindowWrapsItSooner() {
		let narrow = size(of: Self.long, offered: 300)
		#expect(narrow.width <= 300)
		#expect(narrow.height > size(of: Self.long, offered: 2_000).height)
	}

	/// Undo once took half the room and wrapped short messages. The toast keeps its size either way, so only the drawn lines show it.
	@Test(arguments: ["Saved Visa", "Archived Vacation", "Marked Rent paid", "Covered Dining out", "Changed the goal"]) func aShortMessageStaysOnOneLineBesideUndo(message: String) throws {
		let center = ToastCenter()
		center.show(message, icon: .done) {}
		let host = NSHostingView(rootView: ToastRow(toast: try #require(center.current)) {})
		host.frame.size = host.fittingSize
		host.layoutSubtreeIfNeeded()
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		let inked = (0..<bitmap.pixelsHigh).filter { y in
			(0..<bitmap.pixelsWide).contains { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.3 }
		}
		let (top, bottom) = (try #require(inked.first), try #require(inked.last))
		let drawn = CGFloat(bottom - top + 1) * host.bounds.width / CGFloat(bitmap.pixelsWide)
		#expect(drawn <= size(of: message, offered: 2_000).height, "\(drawn) pt of text")
	}

	@Test func everyToastIconDraws() {
		for icon in ToastIcon.allCases {
			#expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon)")
		}
		#expect(Set(ToastIcon.allCases.map(\.symbol)).count == ToastIcon.allCases.count, "no two mean the same picture")
	}
}
