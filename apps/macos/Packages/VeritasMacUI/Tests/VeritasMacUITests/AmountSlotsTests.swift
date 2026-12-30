import Testing
@testable import VeritasKit
@testable import VeritasMacUI

/// What an editor's Save reads from its amount fields before it writes anything.
@MainActor
struct AmountSlotsTests {
	private func field(_ typed: String, over amount: Int64 = 5_000) -> AmountFieldModel {
		let field = AmountFieldModel(amount: amount, style: .commaDot, reader: CoreAmountReader())
		field.type(typed)
		return field
	}

	@Test func everyFieldOnScreenIsReadIntoItsPlace() async {
		let slots = AmountSlots()
		var written: [String: Int64] = [:]
		for (key, typed) in ["first": "100", "second": "12.50+1", "gone": "7"] { slots.hold(field(typed), as: key) { written[key] = $0 } }
		slots.hold(field("20"), as: "first") { written["moved"] = $0 }
		slots.drop("gone")
		#expect(await slots.commitAll() && slots.problem == nil)
		#expect(written == ["moved": 2_000, "second": 1_350])
	}

	@Test func oneThatCannotBeReadStopsItAndSaysWhyUntilItIsTypedInAgain() async {
		let slots = AmountSlots(), typing = field("100+")
		var written: Int64?
		slots.hold(typing, as: "amount") { written = $0 }
		#expect(await !slots.commitAll() && written == nil)
		#expect(slots.problem?.contains("100+") == true, "\(slots.problem ?? "nothing said")")
		typing.type("100+2")
		#expect(slots.problem == nil)
		#expect(await slots.commitAll() && written == 10_200)

		typing.type("100-")
		#expect(await !slots.commitAll() && slots.problem != nil)
		slots.drop("amount")
		#expect(slots.problem == nil, "its field is gone")
		#expect(await slots.commitAll())
	}

	/// Reset, or removing the filter above, puts another field where the one nobody could read was.
	@Test func whatItSaysGoesWithTheFieldItWasAbout() async {
		let slots = AmountSlots(), typing = field("250+")
		slots.hold(typing, as: "amount") { _ in }
		#expect(await !slots.commitAll() && slots.problem != nil)
		slots.hold(typing, as: "amount") { _ in }
		#expect(slots.problem != nil, "the same field, drawn again")
		slots.hold(field("100"), as: "amount") { _ in }
		#expect(slots.problem == nil)

		slots.hold(typing, as: "amount") { _ in }
		#expect(await !slots.commitAll())
		slots.reopen()
		#expect(slots.problem == nil && slots.openings == 1)
	}

	/// Text the draft doesn't have is a change too, so Save is on for it and Cancel asks before it goes.
	@Test func typedTextCountsUntilItIsTakenBackOrItsFieldGoes() {
		let slots = AmountSlots()
		#expect(!slots.isTyped)
		for key in ["percent", "word"] { slots.type(key, true) }
		slots.type("percent", false)
		#expect(slots.isTyped)
		slots.drop("word")
		#expect(!slots.isTyped)
	}

	/// The rule editor forgets its amounts as a row is added or removed. A percent or a list keeps itself.
	@Test func whatKeepsItselfOutlivesAReset() async {
		let slots = AmountSlots()
		var written: [String] = []
		slots.hold(field("7"), as: "percent") { _ in written.append("percent") }
		slots.holdList(as: "names") { written.append("names") }
		_ = slots.field("amount", amount: 100, model: RulesModel(workspace: WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat()))) { _ in written.append("amount") }
		slots.reset()
		#expect(await slots.commitAll())
		#expect(written == ["names", "percent"])
		slots.drop("names")
		slots.drop("percent")
		#expect(await slots.commitAll() && written.count == 2)
	}
}
