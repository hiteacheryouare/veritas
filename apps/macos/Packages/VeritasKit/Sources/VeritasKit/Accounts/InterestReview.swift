import Foundation
import Observation
import VeritasCore

/// What a change does to the interest already on a loan, for the person to read before it is saved (docs/finance/interest.md INT-6.15).
@MainActor
@Observable
public final class InterestReview: Identifiable {
	public enum Way: Equatable, Sendable {
		case save
		case deleteStretch
		case keepWhole
		case useRate(Int64)
	}

	public let id = UUID()
	public let accountName: String
	public let way: Way
	/// `nil` once the loan moved on and there is nothing left to show.
	public private(set) var changes: InterestChanges?
	/// Why it wasn't saved. The list is the new one by then.
	public private(set) var problem: String?
	public private(set) var isSaving = false

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let command: InterestCommand

	public init(workspace: WorkspaceModel, command: InterestCommand, way: Way, accountName: String, changes: InterestChanges) {
		self.workspace = workspace
		self.command = command
		self.way = way
		self.accountName = accountName
		self.changes = changes
	}

	public var words: InterestWords { InterestWords(workspace) }

	/// Saves what the list shows. If anything else would happen by now, nothing is saved and the list is read again.
	public func save() async -> Bool {
		guard !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		let today = WorkspaceModel.today()
		if await workspace.perform(.interest(command: command, today: today, shown: changes), inline: { problem = $0 }) { return true }
		let command = command
		if case .success(let now)? = await workspace.attempt({ try await $0.interestChanges(command, today: today) }) { changes = now }
		return false
	}
}

enum InterestStart {
	case saved
	case refused
	case asks(InterestReview)
}

extension WorkspaceModel {
	/// Saves a change to an account's interest, unless it changes interest already there: then the person reads that first. `previewed` is what Loan details said beside Save.
	func start(_ command: InterestCommand, as way: InterestReview.Way, on accountName: String, previewed: LoanDetailsPreview? = nil, inline: (String) -> Void) async -> InterestStart {
		let today = Self.today()
		switch await attempt({ try await $0.interestChanges(command, today: today) }) {
		case .success(let changes?)?:
			return .asks(InterestReview(workspace: self, command: command, way: way, accountName: accountName, changes: changes))
		case .success(nil)?:
			return await perform(.interest(command: command, today: today, previewed: previewed), inline: inline) ? .saved : .refused
		case .failure(let error)?:
			if case .inline(let message) = ErrorPresentation(error) { inline(message) } else { present(error) }
			return .refused
		case nil:
			return .refused
		}
	}
}
