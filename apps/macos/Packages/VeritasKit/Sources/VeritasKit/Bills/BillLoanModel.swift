import Observation
import VeritasCore

/// The loan a bill pays, and where its principal goes (docs/finance/loans.md LN-2, bills.md BL-9 rule 12).
@MainActor
@Observable
public final class BillLoanModel {
	public let principal: TransferPurposeModel
	public private(set) var loan: BillLoan?
	/// The loan it paid when it was opened, for what changing Pay does.
	public private(set) var opened: BillLoan?
	/// The envelope Principal opened on.
	public private(set) var openedEnvelope: String?
	@ObservationIgnored private let model: BillsModel

	public init(model: BillsModel, bill: BillEditing) {
		self.model = model
		principal = TransferPurposeModel(workspace: model.workspace)
		opened = bill.isNew ? nil : bill.form?.loan
	}

	/// Principal is asked for a loan's bill, and for a payment being split. A read that failed leaves the question open.
	public func take(_ editing: BillEditing) async {
		loan = editing.form?.loan
		guard loan != nil || editing.parties.splitsInterest else { return }
		if !principal.isLoaded {
			await principal.load(envelopes: model.names.categoryGroups.filter { !$0.hidden })
			guard principal.isLoaded, !Task.isCancelled else { return }
		}
		guard principal.answer == nil else { return }
		principal.answer = .debt
		if let envelope = editing.draft.categoryId, !principal.needsKind, principal.choices.contains(where: { $0.id == envelope }) { principal.restore(envelope) }
		openedEnvelope = principal.categoryID
	}
}
