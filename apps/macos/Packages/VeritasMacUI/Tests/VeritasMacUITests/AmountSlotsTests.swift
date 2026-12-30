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
}
