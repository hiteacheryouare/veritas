import Foundation
import Observation
import VeritasCore

/// Fixing what an envelope counts as, from a card's line (RC-4.1): one
/// envelope at a time, nothing chosen for the person, each answer one undo step.
@MainActor
@Observable
public final class KindFixModel: Identifiable {
	public struct Subject: Hashable, Sendable {
		public let categoryID: String
		public let amount: Int64
		/// The payments behind the line, for an envelope that can't change (RC-4.1).
		public let payments: ReportDrill?

		public init(categoryID: String, amount: Int64, payments: ReportDrill? = nil) {
			self.categoryID = categoryID
			self.amount = amount
			self.payments = payments
		}
	}

	public let id = UUID()
	public let subjects: [Subject]
	public let dates: String
	public private(set) var index = 0
	public private(set) var sorting: EnvelopeSorting?
	public private(set) var failure: LoadFailure?
	public private(set) var choice: CategoryKind?
	/// How many past transactions change (CLS-3.3), once a kind is chosen.
	public private(set) var reclassifies: UInt64?
	public private(set) var problem: String?
	public private(set) var isSaving = false

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, subjects: [Subject], dates: String) {
		self.workspace = workspace
		self.subjects = subjects
		self.dates = dates
	}

	public var format: MoneyFormat { workspace.format }
	public var subject: Subject? { subjects.indices.contains(index) ? subjects[index] : nil }
	public var isLast: Bool { index >= subjects.count - 1 }

	/// Debt paydown leads when everything the envelope paid went to loans (RC-4.4).
	public var choices: [CategoryKind] {
		guard let sorting, !sorting.openGoal else { return [] }
		return sorting.paysOnlyLoans ? [.debtPrincipal, .savings, .expense] : [.expense, .debtPrincipal, .savings]
	}

	public var canSave: Bool { choice != nil && reclassifies != nil && !isSaving }

	public func load() async {
		guard let subject else { return }
		let id = subject.categoryID
		let answer = await workspace.attempt { try await $0.envelopeSorting(id) }
		guard self.subject == subject else { return }
		switch answer {
		case .success(let read)?:
			sorting = read
			failure = nil
		case .failure(let error)?:
			failure = LoadFailure(error, loading: .options, after: failure)
		case nil:
			break
		}
	}

	public func choose(_ kind: CategoryKind) async {
		guard let subject else { return }
		choice = kind
		reclassifies = nil
		problem = nil
		let id = subject.categoryID
		let count = await workspace.attempt { try await $0.kindChangePreview(id, kind: kind) }
		guard choice == kind, self.subject == subject else { return }
		switch count {
		case .success(let count)?: reclassifies = count
		case .failure(let error)?: problem = ErrorPresentation.coreMessage(error)
		case nil: break
		}
	}

	/// `true` once the last envelope is answered.
	public func save() async -> Bool {
		guard let subject, let choice, canSave else { return false }
		isSaving = true
		defer { isSaving = false }
		let id = subject.categoryID
		guard await workspace.change({ try await $0.setCategoryKind(id, kind: choice) }, inline: { problem = $0 }) != nil else { return false }
		return !advance()
	}

	/// Moves to the next envelope, leaving this one as it is. `false` at the end.
	@discardableResult
	public func advance() -> Bool {
		guard !isLast else { return false }
		index += 1
		sorting = nil
		choice = nil
		reclassifies = nil
		problem = nil
		failure = nil
		return true
	}
}
