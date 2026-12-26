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
	/// The payment as the register holds it, which the save writes back whole.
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
	public var canSave: Bool { row != nil && !isSplitLine && purpose.isAnswered && !isSaving }

	public func load() async {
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
		let answer = await workspace.attempt { try await $0.registerRow(id) }
		guard self.payment == payment else { return }
		switch answer {
		case .success(let found)?:
			let month = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
			await purpose.load(envelopes: await workspace.budgetMonth(month)?.groups.filter { !$0.hidden } ?? [])
			guard self.payment == payment else { return }
			row = found
		case .failure(let error)?:
			failure = LoadFailure(error, loading: .transactions, after: failure)
		case nil:
			break
		}
	}

	/// The transaction a split's line belongs to, for its own editor.
	public func editor() -> TransactionEditorModel? {
		row.map { TransactionEditorModel(workspace: workspace, accountID: $0.accountId, editing: $0) }
	}

	/// `true` once the last payment is filed.
	public func save() async -> Bool {
		guard canSave, let row else { return false }
		isSaving = true
		defer { isSaving = false }
		let draft = TransactionDraft(
			id: nil, accountId: row.accountId, date: row.date, amount: row.amount, payeeId: row.payeeId, payeeName: nil,
			categoryId: nil, notes: row.notes, cleared: row.cleared, splits: []
		)
		guard await workspace.perform(purpose.command(saving: draft, editing: row.id), inline: { problem = $0 }) else { return false }
		return await !advance()
	}

	/// Moves to the next payment, leaving this one as it is. `false` at the end.
	@discardableResult
	public func advance() async -> Bool {
		guard !isLast else { return false }
		index += 1
		row = nil
		problem = nil
		purpose = TransferPurposeModel(workspace: workspace)
		await loadRow()
		return true
	}
}
