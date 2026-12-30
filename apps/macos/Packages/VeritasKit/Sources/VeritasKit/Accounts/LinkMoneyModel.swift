import Foundation
import Observation
import VeritasCore

/// Mark as Move Money for money coming into the budget: two rows already there, and where the money is from (LN-17).
@MainActor
@Observable
public final class LinkMoneyModel: Identifiable {
	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
	public let from: RegisterRow
	public let to: RegisterRow
	public let purpose: TransferPurposeModel
	public private(set) var problem: String?
	private var isSaving = false
	@ObservationIgnored private let question: TransferQuestion
	@ObservationIgnored private let workspace: WorkspaceModel

	init(workspace: WorkspaceModel, from: RegisterRow, to: RegisterRow, question: TransferQuestion) {
		self.workspace = workspace
		self.from = from
		self.to = to
		self.question = question
		purpose = TransferPurposeModel(workspace: workspace)
	}

	public var format: MoneyFormat { workspace.format }
	public var canSave: Bool { purpose.isAnswered && !isSaving && workspace.readOnly == nil }

	public func load() async {
		let month = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		await purpose.load(envelopes: await workspace.budgetMonth(month)?.groups.filter { !$0.hidden } ?? [])
		purpose.ask(question)
	}

	public func save(having read: LinesToRead) async -> Bool {
		guard canSave, !purpose.linesToRead.hasNew(since: read) else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		return await workspace.perform(purpose.linking([from.id, to.id])) { problem = $0 }
	}
}
