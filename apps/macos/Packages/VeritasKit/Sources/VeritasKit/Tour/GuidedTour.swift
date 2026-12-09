import Foundation
import Observation
import VeritasCore

/// The tour's stops, in order: three marks on the Budget screen.
public enum TourStep: String, CaseIterable, Sendable {
	case toBudget
	case month
	case more
}

/// What the open budget has for the tour to point at. A step with nothing
/// to point at is left out.
public struct TourBudget: Hashable, Sendable {
	public var hasToBudget: Bool
	public var hasMonths: Bool
	/// The toolbar's Move budget, which More points at.
	public var hasMore: Bool

	public init(hasToBudget: Bool, hasMonths: Bool, hasMore: Bool) {
		self.hasToBudget = hasToBudget
		self.hasMonths = hasMonths
		self.hasMore = hasMore
	}
}

/// The coach-mark tour that follows onboarding: its steps, where it is, and
/// whether it has been skipped or finished. That last part is an app preference, never
/// part of a budget.
@MainActor
@Observable
public final class GuidedTour {
	public nonisolated static let finishedKey = "tourFinished"

	public private(set) var steps: [TourStep] = []
	public private(set) var index: Int?

	@ObservationIgnored private let defaults: UserDefaults

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	/// Read each time, so a tour finished in another window counts here too.
	public var isFinished: Bool { defaults.bool(forKey: Self.finishedKey) }

	public var current: TourStep? { index.map { steps[$0] } }

	/// One-based, for "2 of 3".
	public var number: Int? { index.map { $0 + 1 } }

	public var isLastStep: Bool { index == steps.count - 1 }

	public var canGoBack: Bool { (index ?? 0) > 0 }

	public var destination: Destination? {
		current == nil ? nil : .screen(.budget)
	}

	public static func steps(for budget: TourBudget) -> [TourStep] {
		TourStep.allCases.filter { step in
			switch step {
			case .toBudget: budget.hasToBudget
			case .month: budget.hasMonths
			case .more: budget.hasMore
			}
		}
	}

	/// After a budget opens. Runs until it is skipped or finished once.
	@discardableResult
	public func offer(_ budget: TourBudget) -> Bool {
		guard !isFinished, index == nil else { return false }
		return start(budget)
	}

	/// Help, Show the tour again: from the first step, finished or not.
	@discardableResult
	public func replay(_ budget: TourBudget) -> Bool {
		start(budget)
	}

	public func next() {
		guard let index else { return }
		if index + 1 < steps.count {
			self.index = index + 1
		} else {
			finish()
		}
	}

	public func back() {
		guard let index, index > 0 else { return }
		self.index = index - 1
	}

	public func skip() {
		finish()
	}

	/// Leaves the tour without finishing it, as when its budget closes.
	public func stop() {
		index = nil
	}

	private func start(_ budget: TourBudget) -> Bool {
		steps = Self.steps(for: budget)
		index = steps.isEmpty ? nil : 0
		return index != nil
	}

	private func finish() {
		index = nil
		defaults.set(true, forKey: Self.finishedKey)
	}
}

extension WorkspaceModel {
	/// What the tour can point at, from this month's sheet and the budget's access.
	public func tourBudget() async -> TourBudget {
		let sheet = await budgetMonth(BudgetScreenModel.currentMonth())
		return TourBudget(
			hasToBudget: sheet != nil && readOnly != .trackingBudget,
			hasMonths: sheet != nil,
			hasMore: sheet != nil && readOnly == nil && readOnly != .trackingBudget
		)
	}
}
