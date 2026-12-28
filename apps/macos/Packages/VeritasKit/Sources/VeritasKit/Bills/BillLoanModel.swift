import Observation
import VeritasCore

/// The loan a bill pays, and where its principal goes (docs/finance/loans.md LN-2).
@MainActor
@Observable
public final class BillLoanModel {
	public let principal: TransferPurposeModel
	public private(set) var loan: BillLoan?
	/// The loan it paid when it was opened, for what changing the payee does.
	public private(set) var opened: BillLoan?
	/// The envelope Principal opened on.
	public private(set) var openedEnvelope: String?
	/// The payee `loan` is the answer for.
	private var readPayee: String?
	private let billID: String?
	private let storedPayee: String?
	@ObservationIgnored private let model: BillsModel

	public init(model: BillsModel, bill: BillEditing) {
		self.model = model
		billID = bill.id
		storedPayee = bill.id == nil ? nil : bill.draft.payeeId
		principal = TransferPurposeModel(workspace: model.workspace)
	}

	/// The core has said whether this payee is a loan. Until it has, the bill can't be saved as one that isn't.
	public func isRead(_ payee: String?) -> Bool { payee == nil || readPayee == payee }

	/// `envelope` is the one the bill has. A read that failed or was overtaken leaves the question open.
	public func read(payee: String?, envelope: String?) async {
		guard let payee else {
			loan = nil
			readPayee = nil
			return
		}
		let (billID, today) = (billID, model.today)
		let answer = await model.workspace.report { try await $0.billLoan(billID, payeeID: payee, today: today) }
		guard !Task.isCancelled else { return }
		guard let found = answer else {
			loan = nil
			readPayee = nil
			return
		}
		if found != nil, !principal.isLoaded {
			await principal.load(envelopes: model.names.categoryGroups.filter { !$0.hidden })
			guard principal.isLoaded, !Task.isCancelled else { return }
		}
		loan = found
		readPayee = payee
		guard found != nil else { return }
		if opened == nil, payee == storedPayee { opened = found }
		guard principal.answer == nil else { return }
		principal.answer = .debt
		if let envelope, !principal.needsKind, principal.choices.contains(where: { $0.id == envelope }) { principal.restore(envelope) }
		openedEnvelope = principal.categoryID
	}
}
