import Foundation
import Observation
import VeritasCore

/// The Goals screen: open goals as cards, closed ones in the archive, and the
/// create, close, reopen and re-target flows (R-GOAL-1/3/4, D66).
@MainActor
@Observable
public final class GoalsScreenModel {
	public private(set) var goals: [GoalSummary] = []
	/// False until the first load has finished, so the screen can show it's loading.
	public private(set) var hasLoaded = false
	/// Why the figures on this page couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	/// The core's one-time old-scale notice until it is dismissed (CLS-12.20).
	public private(set) var oldScaleNotice: String?
	/// The goal the arrow keys and the Goal menu act on.
	public var selection: String?
	/// The archive starts folded (design/layouts.md, Goals). It opens when the person opens it,
	/// when a goal they just closed lands in it, or when an archived goal is chosen from elsewhere.
	public private(set) var isArchiveShown = false

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	/// Read when each field opens, so a field always uses the open budget's currency.
	public var reader: any AmountReader { workspace.budgetAmountReader }

	public var open: [GoalSummary] { goals.filter(\.isOpen) }
	public var archive: [GoalSummary] { goals.filter { !$0.isOpen } }
	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var isReadOnly: Bool { workspace.readOnly != nil }

	public var selectedGoal: GoalSummary? {
		goals.first { $0.id == selection }
	}

	/// Each load supersedes the ones before it, so a slow one can't put back
	/// goals an edit has since changed.
	@ObservationIgnored private var loadGeneration = 0

	public func load() async {
		loadGeneration += 1
		let generation = loadGeneration
		let today = WorkspaceModel.today()
		let answer = await workspace.attempt { try await $0.goals(today: today) }
		guard generation == loadGeneration else { return }
		hasLoaded = true
		if case .failure(let error)? = answer { failure = LoadFailure(error, loading: .goals, after: failure) }
		guard case .success(let loaded)? = answer else { return }
		failure = nil
		let wasOpen = Set(open.map(\.id))
		goals = loaded.goals
		if archive.contains(where: { wasOpen.contains($0.id) }) { isArchiveShown = true }
		oldScaleNotice = loaded.oldScaleNotice
		if let selection, !goals.contains(where: { $0.id == selection }) {
			self.selection = nil
		}
	}

	/// Folding the archive takes the selection off any goal in it.
	public func showArchive(_ shown: Bool) {
		isArchiveShown = shown
		if !shown, let selection, archive.contains(where: { $0.id == selection }) { self.selection = nil }
	}

	/// Selects a goal reached from somewhere else, such as a pin, opening the archive if it's there.
	public func focus(_ id: String) {
		guard goals.contains(where: { $0.id == id }) else { return }
		if archive.contains(where: { $0.id == id }) { isArchiveShown = true }
		selection = id
	}

	public enum Move: Hashable, Sendable {
		case left, right, up, down
	}

	/// Arrow keys on the Goals screen: open goals sit in a grid of `columns`,
	/// then the archive is a list below it, reached only while it's open.
	public func moveSelection(_ move: Move, columns: Int) {
		let open = self.open.map(\.id)
		let all = open + (isArchiveShown ? archive.map(\.id) : [])
		guard !all.isEmpty else { return }
		guard let current = selection.flatMap(all.firstIndex) else {
			selection = move == .left || move == .up ? all.last : all.first
			return
		}
		let inGrid = current < open.count
		let target: Int = switch move {
		case .left: current - 1
		case .right: current + 1
		case .up where inGrid: current - columns
		case .up: current == open.count ? (open.isEmpty ? current : open.count - 1) : current - 1
		case .down where inGrid:
			current + columns < open.count ? current + columns
				: current / columns == (open.count - 1) / columns ? open.count
				: open.count - 1
		case .down: current + 1
		}
		guard all.indices.contains(target) else { return }
		selection = all[target]
	}

	public func create(name: String, target: Int64, date: Date?, icon: String?, color: String?) async -> Bool {
		let done = await workspace.perform(.createGoal(
			name: name, target: target, targetDate: date.map(Self.civilDate), icon: icon, color: color
		))
		if done { await load() }
		return done
	}

	/// An SF Symbol name or one emoji; blank clears it. The core refuses
	/// anything else, and `inline` shows its words beside the picker.
	public func setIcon(_ goal: GoalSummary, to icon: String, inline: (String) -> Void) async -> Bool {
		let icon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
		let done = await workspace.perform(.setGoalIcon(goalId: goal.id, icon: icon.isEmpty ? nil : icon), inline: inline)
		if done { await load() }
		return done
	}

	public func closer(for goal: GoalSummary) -> BudgetSplitModel {
		BudgetSplitModel(workspace: workspace, job: .closeGoal(id: goal.id), categoryID: goal.categoryId, name: goal.name, goal: goal)
	}

	public func reopen(_ goal: GoalSummary) async {
		if await workspace.perform(.reopenGoal(goalId: goal.id)) { await load() }
	}

	public func retarget(_ goal: GoalSummary, target: Int64, date: Date?) async -> Bool {
		guard goal.canRetarget else { return false }
		let done = await workspace.perform(.retargetGoal(goalId: goal.id, target: target, targetDate: date.map(Self.civilDate)))
		if done { await load() }
		return done
	}

	public func turnIntoEnvelopeEditor(for goal: GoalSummary) -> TurnIntoEnvelopeModel {
		TurnIntoEnvelopeModel(workspace: workspace, goalID: goal.id)
	}

	static func civilDate(_ date: Date) -> String {
		WorkspaceModel.today(date)
	}
}
