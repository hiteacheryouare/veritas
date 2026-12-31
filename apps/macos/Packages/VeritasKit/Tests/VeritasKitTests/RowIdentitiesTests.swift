import Foundation
import Testing
import VeritasCore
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

	@Test func aRowPutBetweenTwoLeavesThemTheirOwn() {
		var rows = RowIdentities(count: 2)
		let (first, second) = (rows.ids[0], rows.ids[1])
		rows.insert(at: 1)
		#expect(rows.index(of: first) == 0 && rows.index(of: second) == 2 && Set(rows.ids).count == 3)
		#expect(rows.rows.map(\.index) == [0, 1, 2] && rows.rows.map(\.id) == rows.ids)
	}

	/// Every way the rule editor adds or takes away a row.
	@Test func aRulesRowsKeepTheirOwnThroughEveryChange() {
		func word(_ text: String) -> RuleCondition { RuleCondition(field: .notes, op: .oneOf, value: .texts(texts: [text])) }
		var editing = RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: ["a", "b", "c"].map(word), actions: []))
		let conditions = editing.conditionRows.ids
		editing.removeCondition(at: 0)
		editing.addCondition()
		#expect(Array(editing.conditionRows.ids.prefix(2)) == Array(conditions.dropFirst()) && editing.conditionRows.ids.count == 3)
		editing.setField(.payee, ofCondition: 0, today: "2026-12-30")
		#expect(editing.conditionRows.ids[0] == conditions[1], "another field in the same row")

		let today = "2026-12-30"
		editing.addAction(line: 0, today: today)
		for _ in 1...2 { editing.addSplitLine() }
		editing.addAction(line: 1, today: today)
		editing.addAction(line: 2, today: today)
		let named = Dictionary(uniqueKeysWithValues: zip(editing.actionRows.ids, editing.draft.actions))
		#expect(named.count == 5 && editing.splitRows.map(\.line) == [1, 2])
		editing.addAction(line: 1, today: today)
		#expect(zip(editing.actionRows.ids, editing.draft.actions).allSatisfy { named[$0] == nil || named[$0] == $1 }, "the new one went in the middle")

		let second = editing.splitRows[1].id
		editing.removeSplitLine(1)
		#expect(editing.splitRows == [RuleEditing.SplitRow(id: second, line: 1)], "it moved up and is still itself")
		#expect(editing.actionRows.ids.count == editing.draft.actions.count)
		let last = editing.actionRows.ids.last
		editing.removeAction(at: 0)
		#expect(editing.actionRows.ids.last == last && editing.actionRows.ids.count == editing.draft.actions.count)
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
