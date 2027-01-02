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
}
