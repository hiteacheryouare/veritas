import Foundation
import Observation
import VeritasCore

/// Filing payments under an envelope from a card's line (RC-4.2): the payments
/// behind the line one at a time, each asked what it was for.
@MainActor
@Observable
public final class PaymentFixModel: Identifiable {
	public let id = UUID()
	public let drill: ReportDrill
	/// Why it's asking, when the envelope a payment has now can't hold a kind (CLS-3.3).
	public let reason: String?
	public private(set) var payments: [ReportTransaction]?
	public private(set) var index = 0
	public private(set) var purpose: TransferPurposeModel
	public private(set) var failure: LoadFailure?
	public private(set) var problem: String?
	public private(set) var isSaving = false
	/// The payment as the register holds it, for its own editor.
	public private(set) var row: RegisterRow?

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, drill: ReportDrill, reason: String? = nil) {
		self.workspace = workspace
		self.drill = drill
		self.reason = reason
		purpose = TransferPurposeModel(workspace: workspace)
	}

	public var format: MoneyFormat { workspace.format }
	public var payment: ReportTransaction? {
		guard let payments, payments.indices.contains(index) else { return nil }
		return payments[index]
	}
	public var isLast: Bool { index >= (payments?.count ?? 0) - 1 }
	/// A line of a split is changed in its transaction, beside the other lines.
	public var isSplitLine: Bool { payment?.parentId != nil }
	/// No envelope can say what this one was for, so it opens instead: a split's line, or
	/// a transfer between two budget accounts whose sides don't match.
	public var needsTransaction: Bool { isSplitLine || payment?.takesEnvelope == false }
	public var canSave: Bool { row != nil && !needsTransaction && purpose.isAnswered && !isSaving }

	/// Once the payments are here, trying again reads only the one on show, so none is passed over.
	public func load() async {
		guard payments == nil else { return await loadRow() }
		let drill = drill
		switch await workspace.attempt({ try await $0.reportTransactions(drill) }) {
		case .success(let found)?:
			payments = found
			failure = nil
			await loadRow()
		case .failure(let error)?:
			failure = LoadFailure(error, loading: .transactions, after: failure)
		case nil:
			break
		}
	}

	private func loadRow() async {
		guard let payment else { return }
		let id = payment.parentId ?? payment.id
		let asksPurpose = !needsTransaction
		let today = WorkspaceModel.today()
		let month = Month(date: today) ?? Month(year: 2026, month: 1)
		let answer = await workspace.attempt { session in
			let row = try await session.registerRow(id)
			guard asksPurpose else { return (row, PurposeChoices?.none) }
			return (row, PurposeChoices(
				envelopes: try await session.budgetMonth(month, today: today).groups.filter { !$0.hidden },
				debt: try await session.kindTarget(.debtPrincipal), savings: try await session.kindTarget(.savings)
			))
		}
		guard self.payment == payment else { return }
		switch answer {
		case .success(let (found, choices))?:
			if let choices { purpose.load(choices) }
			failure = nil
			row = found
		case .failure(let error)?:
			failure = LoadFailure(error, loading: .transactions, after: failure)
		case nil:
			break
		}
	}

	public func editor() -> TransactionEditorModel? {
		row.map { TransactionEditorModel(workspace: workspace, accountID: $0.accountId, editing: $0) }
	}

	/// `true` once the last payment is filed.
	public func save(having read: LinesToRead) async -> Bool {
		guard canSave, let row else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		let filing = await workspace.checked({ purpose.isAnswered ? purpose.filing(row.id) : nil }, by: purpose.refreshChoices)
		guard let filing, !purpose.linesToRead.hasNew(since: read), await workspace.perform(filing, inline: { problem = $0 }) else { return false }
		return await !advance()
	}

	/// Moves to the next payment, leaving this one as it is. `false` at the end.
	@discardableResult
	public func advance() async -> Bool {
		guard !isLast else { return false }
		index += 1
		row = nil
		problem = nil
		failure = nil
		purpose = TransferPurposeModel(workspace: workspace)
		await loadRow()
		return true
	}
}
