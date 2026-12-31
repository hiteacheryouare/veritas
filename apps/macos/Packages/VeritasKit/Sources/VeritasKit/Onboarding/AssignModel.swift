import Foundation
import Observation
import VeritasCore

/// The first real assignment: the month's money into the picked envelopes,
/// until the core says To Budget is $0. Every figure and every write is the
/// core's; this only holds the text being typed.
@MainActor
@Observable
public final class AssignModel {
	public struct Row: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		public let groupName: String
		public var budgeted: Int64
		public var text: String
		public var problem: String?
		let kind: CategoryKind
	}

	public private(set) var month: Month
	public private(set) var sheet: BudgetMonth?
	public private(set) var failure: LoadFailure?
	public private(set) var rows: [Row] = []
	/// Counts up each time the core reports To Budget reaching $0 here, for the confetti to key on.
	public private(set) var completions = 0

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let ownsBudget: @MainActor () -> Bool
	/// The last amount being saved. The next waits for it, so leaving a field by pressing a button saves it once.
	@ObservationIgnored private var saving: Task<Bool, Never>?

	/// `ownsBudget` says whether the open budget is the one onboarding made, so nothing is written into another.
	public init(workspace: WorkspaceModel, month: Month = BudgetScreenModel.currentMonth(), ownsBudget: @escaping @MainActor () -> Bool = { true }) {
		self.workspace = workspace
		self.month = month
		self.ownsBudget = ownsBudget
	}

	public var format: MoneyFormat { workspace.format }
	public var toBudget: Int64 { sheet?.toBudget ?? 0 }
	public var isAllAssigned: Bool { sheet?.allAssigned ?? false }
	public var isOver: Bool { toBudget < 0 }

	public func load() async {
		let (month, today) = (month, WorkspaceModel.today())
		let sheet: BudgetMonth
		switch await workspace.attempt({ try await $0.budgetMonth(month, today: today) }) {
		case .success(let read): sheet = read
		case .failure(let error): return failure = LoadFailure(error, loading: .budget, after: failure)
		case nil: return
		}
		failure = nil
		let wasAssigned = isAllAssigned
		self.sheet = sheet
		let reader = workspace.budgetAmountReader
		let style = workspace.numberStyle
		var typed: [String: String] = [:]
		for row in rows where row.problem != nil || row.text != reader.editText(row.budgeted, style: style) {
			typed[row.id] = row.text
		}
		rows = sheet.groups
			.filter { !$0.isIncome && !$0.hidden && !EnvelopePicks.leftAlone.contains($0.name) }
			.flatMap { group in
				group.envelopes.filter { !$0.hidden }.map { envelope in
					Row(
						id: envelope.id,
						name: envelope.name,
						groupName: group.name,
						budgeted: envelope.budgeted,
						text: typed[envelope.id] ?? reader.editText(envelope.budgeted, style: style),
						problem: nil,
						kind: envelope.kind
					)
				}
			}
		if !wasAssigned, sheet.allAssigned, ToBudgetCelebration.plays(from: .init(month: month, allAssigned: false), to: .init(month: month, allAssigned: true)) {
			completions += 1
		}
	}

	/// The envelope that takes what is left: the first savings envelope, else Miscellaneous, else none.
	public var restTarget: Row? {
		rows.first { $0.kind == .savings } ?? rows.first { $0.name == "Miscellaneous" }
	}

	public func edit(_ id: Row.ID, text: String) {
		guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
		rows[index].text = text
		rows[index].problem = nil
	}

	/// Saves what was typed for one envelope. `false` when the core can't read it or it couldn't be saved.
	@discardableResult
	public func commit(_ id: Row.ID) async -> Bool {
		let task = Task { [saving] in
			_ = await saving?.value
			return await save(id)
		}
		saving = task
		return await task.value
	}

	/// Saves every amount still in its field.
	func commitAll() async -> Bool {
		var isSaved = true
		for id in rows.map(\.id) where await !commit(id) { isSaved = false }
		return isSaved
	}

	private func save(_ id: Row.ID) async -> Bool {
		guard ownsBudget(), let index = rows.firstIndex(where: { $0.id == id }) else { return true }
		let text = rows[index].text
		let reader = workspace.budgetAmountReader
		let style = workspace.numberStyle
		if text == reader.editText(rows[index].budgeted, style: style) {
			rows[index].problem = nil
			return true
		}
		do {
			let amount = try await reader.evaluate(text, style: style)
			rows[index].problem = nil
			guard amount != rows[index].budgeted else { return true }
			guard await workspace.perform(.setBudget(month: month, categoryId: id, amount: amount)) else { return false }
			await load()
			return true
		} catch {
			rows[index].problem = "We can't read \(text) as an amount."
			return false
		}
	}

	/// Moves what is left in To Budget into one envelope, through the core.
	public func putRest(into id: Row.ID) async {
		guard ownsBudget(), await commitAll(), toBudget > 0 else { return }
		if await workspace.perform(.moveBudget(month: month, amount: toBudget, fromCategoryId: nil, toCategoryId: id)) {
			await load()
		}
	}
}
