import SwiftUI
import Testing
@testable import VeritasMacUI

struct GridStepsTests {
	/// a b / c d / e over f, two across.
	private let steps = GridSteps(lanes: [["a", "b", "c", "d", "e"], [], ["f"]], columns: 2)

	@Test func sidewaysGoesThroughEverythingInOrder() {
		#expect(steps.next(.rightArrow, from: "b") == "c")
		#expect(steps.next(.leftArrow, from: "f") == "e")
		#expect(steps.next(.leftArrow, from: "a") == nil)
		#expect(steps.next(.rightArrow, from: "f") == nil)
	}

	@Test func upAndDownKeepTheColumnWhereTheRowHasOne() {
		#expect(steps.next(.downArrow, from: "b") == "d")
		#expect(steps.next(.downArrow, from: "d") == "e", "the short row's last")
		#expect(steps.next(.downArrow, from: "e") == "f")
		#expect(steps.next(.upArrow, from: "c") == "a")
		#expect(steps.next(.downArrow, from: "f") == nil)
	}

	@Test func theFirstPressPicksAnEnd() {
		#expect(steps.next(.downArrow, from: nil) == "a")
		#expect(steps.next(.upArrow, from: "gone") == "f")
	}
}
