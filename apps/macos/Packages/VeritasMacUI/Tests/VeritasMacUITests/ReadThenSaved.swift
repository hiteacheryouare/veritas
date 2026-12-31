import VeritasCore
import VeritasKit

/// Save pressed by someone who has read everything on screen.
@MainActor
extension LoanTermsModel {
	func terms() async -> LoanTerms? { await terms(having: linesToRead) }
}

@MainActor
extension RateEditorModel {
	func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension InterestRatesModel {
	func save(_ editor: StretchEditor) async -> Bool { await save(editor, having: editor.linesToRead) }
}

@MainActor
extension InterestReview {
	func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension LoanDetailsModel {
	func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension FindRateModel {
	func use() async -> Bool { await use(having: linesToRead) }
}

@MainActor
extension UpdateAllValuesModel {
	@discardableResult func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension LinkMoneyModel {
	func save() async -> Bool { await save(having: purpose.linesToRead) }
}

@MainActor
extension BillPayModel {
	func save(saved: @escaping BillsModel.SavedStep = { _ in }) async -> Bool { await save(having: linesToRead, saved: saved) }
}

@MainActor
extension CardMoneyModel {
	func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension CardFormModel {
	func save() async -> String? { await save(having: linesToRead) }
}

@MainActor
extension BudgetSplitModel {
	@discardableResult func save() async -> Bool { await save(having: linesToRead) }
}

@MainActor
extension ProposalsModel {
	@discardableResult func approve(_ suggestion: Suggestion, decided: (_ step: Int) -> Void = { _ in }) async -> Bool {
		await approve(suggestion, having: linesToRead, decided: decided)
	}
}

@MainActor
extension MoveMoneyModel {
	@discardableResult func save() async -> Bool { await save(having: linesToRead) }
}
