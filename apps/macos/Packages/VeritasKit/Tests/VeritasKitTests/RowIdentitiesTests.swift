import Foundation
import Testing
@testable import VeritasKit

struct RowIdentitiesTests {
	@Test func aRowThatTakesARemovedRowsPlaceKeepsItsOwnIdentity() {
		// Two unsaved lump sums both have a blank id, so keyed by place the
		// second took the first's identity, and its field state, when the
		// first was removed: it showed one amount and saved another.
		var rows = RowIdentities(count: 0)
		rows.append()
		rows.append()
		let (first, second) = (rows.ids[0], rows.ids[1])
		#expect(first != second)
		rows.remove(at: 0)
		#expect(rows.ids == [second], "the remaining row is still the second row")
		#expect(rows.id(at: 0) != first)
	}

	@Test func rowsChangedFromOutsideTheEditorKeepOneIdentityEach() {
		var rows = RowIdentities(count: 2)
		let kept = rows.ids[0]
		rows.match(count: 3)
		#expect(rows.ids.count == 3 && rows.ids[0] == kept && Set(rows.ids).count == 3)
		rows.match(count: 1)
		#expect(rows.ids == [kept])
		rows.remove(at: 5)
		#expect(rows.ids == [kept], "a place past the end removes nothing")
	}
}
