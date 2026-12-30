import Foundation
import Testing
@testable import VeritasMacUI

/// design/layouts.md, Bills calendar: a double-click on a day starts a new bill due then.
struct CalendarClicksTests {
	private let start = Date(timeIntervalSince1970: 1_800_000_000)

	@Test func aDayWithBillsStartsOneWhenTheClickIsntOnABill() {
		let clicks = CalendarClicks()
		#expect(clicks.startsBill(on: "2026-12-15", at: start, interval: 0.5), "the day's bills don't stop a double-click on the rest of it")
	}

	@Test func aDoubleClickOnABillIsntANewOne() {
		var clicks = CalendarClicks()
		clicks.clickedEntry(on: "2026-12-15", at: start)
		#expect(!clicks.startsBill(on: "2026-12-15", at: start.addingTimeInterval(0.2), interval: 0.5))
		#expect(clicks.startsBill(on: "2026-12-16", at: start.addingTimeInterval(0.2), interval: 0.5), "another day's bill says nothing about this one")
		#expect(clicks.startsBill(on: "2026-12-15", at: start.addingTimeInterval(2), interval: 0.5), "a bill clicked a while ago")
	}
}
