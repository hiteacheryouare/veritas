import VeritasCore
@testable import VeritasKit

extension BillsModel {
	/// Marks a card paid the way its popover does. A date paid in part is closed unless `rest` says it's still due.
	func pay(_ card: BillCard, magnitude: Int64, date: String, rest: BillRest = .thatsAll) async -> Bool {
		let paying = BillPayModel(card: card, model: self)
		paying.amount.type(reader.editText(magnitude, style: numberStyle))
		guard let day = CivilDate.date(date) else { return false }
		paying.date = day
		paying.rest = rest
		return await paying.save()
	}
}
