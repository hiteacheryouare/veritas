import Foundation
import Observation
import VeritasCore

/// GOAL-11: "Turn into Goal" on an envelope. The sheet opens prefilled from
/// the core's offer; nothing is written until Create.
@MainActor
@Observable
public final class TurnIntoGoalModel: Identifiable {
	public let categoryID: String
	public private(set) var offer: GoalOffer?
	public private(set) var target: AmountFieldModel
	public var hasDate = false
	public var date = AppClock.shared.now
	public var icon: String?
	public var color: String?
	public var writesNoteInActual = false
	public var consentShowGoalsGroup = false
	public private(set) var problem: String?
	public private(set) var isSaving = false

	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String

	public init(workspace: WorkspaceModel, categoryID: String, today: String = WorkspaceModel.today()) {
		self.workspace = workspace
		self.categoryID = categoryID
		self.today = today
		target = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: workspace.budgetAmountReader)
	}

	public nonisolated var id: String { categoryID }
	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let id = categoryID
		let today = today
		let answer = await workspace.attempt { try await $0.goalOffer(categoryID: id, today: today) }
		if case .failure(let error)? = answer { failure = LoadFailure(error, loading: .options, after: failure) }
		guard case .success(let found)? = answer else { return }
		failure = nil
		offer = found
		target = AmountFieldModel(amount: found.target ?? 0, style: workspace.numberStyle, reader: workspace.budgetAmountReader)
		if found.target == nil { target.type("") }
		if let text = found.targetDate, let parsed = WorkspaceModel.date(fromCivil: text) {
			hasDate = true
			date = parsed
		}
	}

	/// GOAL-11.1: nothing can be written while the core refuses.
	public var refusal: String? { offer?.refusal }

	/// GOAL-11.2: a goal needs a target above zero. An edited expression is checked when it is committed.
	private var hasTarget: Bool {
		target.isUntouched ? target.original > 0 : !target.text.trimmingCharacters(in: .whitespaces).isEmpty
	}

	public var canCreate: Bool { offer != nil && refusal == nil && hasTarget && !isReadOnly && !isSaving }

	@discardableResult
	public func create() async -> Bool {
		guard let offer, canCreate else { return false }
		problem = nil
		guard let amount = await target.commit(), amount > 0 else {
			problem = target.problem ?? "Enter a target."
			return false
		}
		isSaving = true
		defer { isSaving = false }
		let request = GoalRequest(
			categoryId: categoryID,
			target: amount,
			targetDate: hasDate ? WorkspaceModel.today(date) : nil,
			icon: icon,
			color: color,
			writeNoteInActual: writesNoteInActual && !offer.targetInActual,
			consentShowGoalsGroup: consentShowGoalsGroup
		)
		let done: Void? = await workspace.change({ try await $0.turnIntoGoal(request) }, inline: { problem = $0 })
		return done != nil
	}
}

/// GOAL-12: "Turn into Envelope" on a goal. Confirm shows what stays and what
/// goes; a gone group asks for another.
@MainActor
@Observable
public final class TurnIntoEnvelopeModel: Identifiable {
	public let goalID: String
	public private(set) var offer: EnvelopeOffer?
	public private(set) var chooseGroupMessage: String?
	public private(set) var groups: [EnvelopeGroup] = []
	public var groupID: String?
	public private(set) var problem: String?

	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let today: String

	public init(workspace: WorkspaceModel, goalID: String, today: String = WorkspaceModel.today()) {
		self.workspace = workspace
		self.goalID = goalID
		self.today = today
	}

	public nonisolated var id: String { goalID }
	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public func load() async {
		let id = goalID
		let today = today
		switch await workspace.attempt({ try await $0.envelopeOffer(goalID: id, today: today) }) {
		case .success(let found):
			offer = found
			failure = nil
		case .failure(let error): failure = LoadFailure(error, loading: .options, after: failure)
		case nil: break
		}
	}

	public var canConfirm: Bool {
		offer != nil && offer?.refusal == nil && !isReadOnly && (chooseGroupMessage == nil || groupID != nil)
	}

	/// True when the goal is an envelope again.
	@discardableResult
	public func confirm() async -> Bool {
		let id = goalID
		let today = today
		let group = groupID
		guard let outcome = await workspace.change({ try await $0.turnIntoEnvelope(goalID: id, groupID: group, today: today) }, inline: { problem = $0 }) else { return false }
		switch outcome {
		case .reverted:
			return true
		case .chooseGroup(let message):
			chooseGroupMessage = message
			groups = await liveGroups()
			return false
		case .confirmKind:
			return false
		}
	}

	private func liveGroups() async -> [EnvelopeGroup] {
		let today = today
		guard let month = Month(date: today),
			let sheet = await workspace.report({ try await $0.budgetMonth(month, today: today) }) else { return [] }
		return sheet.groups.filter { !$0.isIncome }
	}
}
