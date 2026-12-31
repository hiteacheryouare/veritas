import Testing
import VeritasCore
@testable import VeritasKit

/// A typed percent or count is read as what it says, or refused with a sentence. It never becomes another number.
@MainActor
struct NumberReadersTests {
	private func read(_ typed: String, in field: AmountFieldModel) async -> Int64? {
		field.type(typed)
		let read = await field.commit()
		#expect((read == nil) == (field.problem != nil), "\(typed)")
		return read
	}

	@Test func aCountIsAWholeNumber() async {
		let weeks = BillWords.enterInterval(.weekly)
		#expect(weeks == "Enter a whole number of weeks, such as 1 or 3.")
		for (typed, says) in ["3": 3, " 12 ": 12, "4294967295": 4_294_967_295] as [String: Int64] {
			#expect(await read(typed, in: .count(2, unreadable: weeks)) == says, "\(typed)")
		}
		for typed in ["", "0", "1.5", "1,5", "12abc", "-3", "2+2", "1e3", "5000000000"] {
			let field = AmountFieldModel.count(2, unreadable: weeks)
			#expect(await read(typed, in: field) == nil && field.problem == weeks, "\(typed)")
		}
		#expect(await read("0", in: .count(2, least: 0, unreadable: weeks)) == 0, "the core has its own sentence for this one")
	}

	@Test func whatItSaysFollowsTheUnit() async {
		let field = AmountFieldModel.count(2, unreadable: BillWords.enterInterval(.weekly))
		field.unreadable = BillWords.enterInterval(.daily)
		#expect(field.problem == nil)
		#expect(await read("1.5", in: field) == nil)
		field.unreadable = BillWords.enterInterval(.monthly)
		#expect(field.problem == "Enter a whole number of months, such as 1 or 3.")
	}

	/// `2,5` is 2.5 in every number format, as an amount field has it. `1,000` is a thousand in one and 1 in another.
	@Test func aPercentIsReadAsAnAmountFieldWouldReadIt() async throws {
		let reads: [(NumberStyle, String, Double?)] = [
			(.commaDot, "40", 40), (.commaDot, "2.5", 2.5), (.commaDot, "33.333", 33.333), (.commaDot, "7%", 7), (.commaDot, "0", 0), (.commaDot, "150", 150),
			(.commaDot, "2,5", 2.5), (.dotComma, "2,5", 2.5), (.spaceComma, "33,3333", 33.3333), (.dotComma, "2.5", 2.5),
			(.commaDot, "12abc", nil), (.commaDot, "", nil), (.commaDot, "-3", nil), (.commaDot, "2+2", nil), (.commaDot, "1,000", nil), (.dotComma, "1.000", nil)
		]
		for (style, typed, says) in reads {
			let field = AmountFieldModel.percent(50, style: style)
			#expect(await read(typed, in: field).map(PercentReader.percent) == says, "\(typed) in \(style)")
			#expect(field.problem == (says == nil ? ScenarioDraft.percentMissing : nil))
			let share = await read(typed, in: .fraction(0.5, style: style)).map(PercentReader.fraction)
			#expect(share == says.flatMap { Double("\($0)e-2") }, "\(typed) in \(style)")
		}
		#expect(try evaluateAmount(text: "2,5", style: .commaDot) == 250)
	}

	@Test func aPercentOpensAsItsNumberFormatWritesIt() {
		#expect(AmountFieldModel.percent(2.5, style: .dotComma).text == "2,5")
		#expect(AmountFieldModel.percent(100.0 / 3, style: .commaDot).text == "33.333333")
		#expect(AmountFieldModel.fraction(0.075, style: .commaDot).text == "7.5%")
		#expect(AmountFieldModel.fraction(0.075, style: .spaceComma).text == "7,5%")
	}
}
