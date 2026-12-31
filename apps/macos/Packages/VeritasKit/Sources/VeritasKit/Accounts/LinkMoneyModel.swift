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
	public private(set) var failure: LoadFailure?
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
		switch await workspace.attempt({ try await PurposeChoices.read($0) }) {
		case .success(let choices)?:
			failure = nil
			purpose.load(choices)
			purpose.ask(question)
		case .failure(let error)?:
			failure = LoadFailure(error, loading: .options, after: failure)
		case nil:
			break
		}
	}

	public func save(having read: LinesToRead) async -> Bool {
		guard canSave else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		let ids = [from.id, to.id]
		let command = await workspace.checked({ purpose.isAnswered ? purpose.linking(ids) : nil }) {
			await purpose.refreshChoices()
			if let now = await workspace.report({ try await $0.linkingQuestion(ids) }) ?? nil { purpose.ask(now) }
		}
		guard let command, !purpose.linesToRead.stops(read) else { return false }
		return await workspace.perform(command) { problem = $0 }
	}
}
