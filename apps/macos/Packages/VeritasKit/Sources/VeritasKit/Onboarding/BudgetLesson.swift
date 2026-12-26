import Foundation
import Observation
import VeritasCore

/// The budgeting lesson (design/layouts.md §20): one household's May, told in
/// steps. Something happens, the person chooses, and the budget shows what
/// came of it. Each step starts from what the last one left.
@MainActor
@Observable
public final class BudgetLesson: Identifiable {
	public enum Step: Int, CaseIterable, Sendable {
		case payday
		case bill
		case groceries
		case secondPayday
		case repair
		case monthEnd
	}

	public enum Choice: String, Hashable, Sendable {
		case untilPayday, spread, savingsFirst
		case billFromSavings, billFromGroceries, billLeft
		case groceriesFromFun, groceriesFromSavings, groceriesLeft
		case nextRent, halfRent, onlyMay
		case repairFromSavings, repairFromEveryday, repairFromToBudget, repairLeft
		case keepLeftovers, sweepLeftovers
	}

	/// What the step's consequence sentence can quote: the board before the choice and after it.
	public struct Scene: Equatable, Sendable {
		public let start: LessonBoard
		public let end: LessonBoard

		/// How much budget the choice took out of an envelope.
		public func taken(from envelope: LessonEnvelope) -> Int64 { start.available(envelope) - end.available(envelope) }
	}

	public private(set) var step = Step.payday
	public private(set) var choices: [Step: Choice] = [:]
	/// The board as the step began, before anything was chosen.
	public private(set) var start: LessonBoard?
	public private(set) var board: LessonBoard?
	/// The envelopes filled by hand in the first step.
	public private(set) var placed: Set<LessonEnvelope> = []
	/// The core couldn't run the sample budget, so there's no board to show.
	public private(set) var isUnavailable = false

	@ObservationIgnored private var budget: LessonBudget?
	@ObservationIgnored private var eventChanges: [Step: Int] = [:]
	@ObservationIgnored private var choiceChanges: [Step: Int] = [:]
	@ObservationIgnored private var work: Task<Void, Never>?

	public init() {}

	deinit {
		if let budget {
			Task { await budget.close() }
		}
	}

	public var choice: Choice? { choices[step] }
	/// What the person can pick here. A repair is never left short while To Budget holds enough to pay for it.
	public var options: [Choice] {
		guard let start else { return Self.choices(at: step) }
		return Self.options(at: step, start: start)
	}

	public var isFirstStep: Bool { step == .payday }
	public var isLastStep: Bool { step == Step.allCases.last }

	/// The envelopes the choice changed, highlighted until the next step.
	public var changed: Set<LessonEnvelope> {
		guard let start, let board else { return [] }
		return board.changes(from: start)
	}

	public var scene: Scene? {
		guard choice != nil, let start, let board else { return nil }
		return Scene(start: start, end: board)
	}

	/// The first step's paycheck can be dragged into envelopes while it has somewhere to go.
	public func accepts(_ envelope: LessonEnvelope) -> Bool {
		step == .payday && choice == nil && board != nil && Self.share(of: envelope) != nil && !placed.contains(envelope)
	}

	// MARK: Playing

	/// Opens the sample budget and pays the first paycheck. Later calls do nothing.
	public func begin() async {
		await run { lesson in
			guard lesson.budget == nil, !lesson.isUnavailable else { return }
			let budget = try await LessonBudget.open()
			lesson.budget = budget
			try await lesson.enter(.payday, in: budget)
		}
	}

	/// Plays a choice from the step's start, so picking another compares them.
	public func pick(_ choice: Choice) async {
		await run { lesson in
			guard let budget = lesson.budget, lesson.options.contains(choice), lesson.choice != choice else { return }
			try await lesson.play(choice, in: budget)
		}
	}

	/// Drops the paycheck on an envelope, which takes its share. Filling them all is the same as choosing to spread it.
	public func place(into envelope: LessonEnvelope) async {
		await run { lesson in
			guard let budget = lesson.budget, lesson.accepts(envelope), let share = Self.share(of: envelope) else { return }
			lesson.choiceChanges[.payday, default: 0] += try await budget.make([.assign(share, envelope)])
			let board = try await budget.board(in: LessonBudget.may)
			lesson.placed.insert(envelope)
			lesson.board = board
			if board.isAssigned { lesson.choices[.payday] = .spread }
		}
	}

	public func next() async {
		await run { lesson in
			guard let budget = lesson.budget, lesson.choice != nil, let next = Step(rawValue: lesson.step.rawValue + 1) else { return }
			try await lesson.enter(next, in: budget)
		}
	}

	/// Back to the step before, with its choice still made.
	public func back() async {
		await run { lesson in
			guard let budget = lesson.budget, let previous = Step(rawValue: lesson.step.rawValue - 1), let choice = lesson.choices[previous] else { return }
			try await budget.undo(lesson.choiceChanges[lesson.step] ?? 0)
			try await budget.undo(lesson.eventChanges[lesson.step] ?? 0)
			lesson.choiceChanges[lesson.step] = 0
			lesson.eventChanges[lesson.step] = 0
			try await budget.undo(lesson.choiceChanges[previous] ?? 0)
			lesson.choiceChanges[previous] = 0
			let start = try await budget.board(in: Self.month(of: previous))
			let changes = try await budget.make(Self.moves(for: choice))
			lesson.choiceChanges[previous] = changes
			let board = try await budget.board(in: Self.month(of: previous))
			lesson.step = previous
			lesson.start = start
			lesson.board = board
		}
	}

	/// What happened comes first, then the choice made here before, when this step was visited already.
	private func enter(_ next: Step, in budget: LessonBudget) async throws {
		eventChanges[next] = try await budget.make(Self.event(at: next))
		choiceChanges[next] = 0
		let start = try await budget.board(in: Self.month(of: next))
		if let kept = choices[next], !Self.options(at: next, start: start).contains(kept) { choices[next] = nil }
		let kept = choices[next]
		if let kept { choiceChanges[next] = try await budget.make(Self.moves(for: kept)) }
		let board = kept == nil ? start : try await budget.board(in: Self.month(of: next))
		step = next
		self.start = start
		self.board = board
	}

	private func play(_ choice: Choice, in budget: LessonBudget) async throws {
		try await budget.undo(choiceChanges[step] ?? 0)
		choiceChanges[step] = 0
		choiceChanges[step] = try await budget.make(Self.moves(for: choice))
		let board = try await budget.board(in: Self.month(of: step))
		placed = []
		choices[step] = choice
		self.board = board
	}

	/// One thing at a time, in the order asked for, so a quick second pick plays from the same start as the first.
	private func run(_ action: @escaping @MainActor (BudgetLesson) async throws -> Void) async {
		let previous = work
		let task = Task { [weak self] in
			await previous?.value
			guard let self else { return }
			do {
				try await action(self)
			} catch {
				isUnavailable = true
			}
		}
		work = task
		await task.value
	}

	// MARK: The story

	static func choices(at step: Step) -> [Choice] {
		switch step {
		case .payday: [.untilPayday, .spread, .savingsFirst]
		case .bill: [.billFromSavings, .billFromGroceries, .billLeft]
		case .groceries: [.groceriesFromFun, .groceriesFromSavings, .groceriesLeft]
		case .secondPayday: [.nextRent, .halfRent, .onlyMay]
		case .repair: [.repairFromSavings, .repairFromEveryday, .repairLeft]
		case .monthEnd: [.keepLeftovers, .sweepLeftovers]
		}
	}

	private static func options(at step: Step, start: LessonBoard) -> [Choice] {
		guard step == .repair, start.toBudget >= carRepair - start.available(.car) else { return choices(at: step) }
		return [.repairFromSavings, .repairFromEveryday, .repairFromToBudget]
	}

	public static let paycheck: Int64 = 140_000
	public nonisolated static let rent: Int64 = 90_000
	public nonisolated static let electricBill: Int64 = 9_000
	public static let groceriesOver: Int64 = 3_500
	public nonisolated static let carRepair: Int64 = 24_000

	/// The day of the story, as the board's caption writes it.
	public static func date(of step: Step) -> Date {
		let (month, day) = switch step {
		case .payday: (5, 1)
		case .bill: (5, 9)
		case .groceries: (5, 13)
		case .secondPayday: (5, 15)
		case .repair: (5, 24)
		case .monthEnd: (6, 1)
		}
		return CivilDate.date(String(format: "2026-%02d-%02d", month, day)) ?? .distantPast
	}

	static func month(of step: Step) -> Month {
		step == .monthEnd ? LessonBudget.june : LessonBudget.may
	}

	/// What happens before the person chooses. Rent is assigned for them on the first payday, as the worked example.
	static func event(at step: Step) -> [LessonMove] {
		switch step {
		case .payday: [.receive(paycheck, day: 1), .assign(rent, .rent)]
		case .bill: [.spend(rent, .rent, day: 3)]
		case .groceries: [.overspend(by: groceriesOver, .groceries, day: 13)]
		case .secondPayday: [.receive(paycheck, day: 15)]
		case .repair: []
		case .monthEnd: [.spendDown(to: 1_500, .groceries, day: 31), .spendDown(to: 1_000, .fun, day: 31)]
		}
	}

	/// What a drop in the first step puts in each envelope: the spread choice, a piece at a time.
	static func share(of envelope: LessonEnvelope) -> Int64? {
		for case .assign(let amount, envelope) in moves(for: .spread) { return amount }
		return nil
	}

	static func moves(for choice: Choice) -> [LessonMove] {
		/// Payday covers what was left short before anything else.
		let shortFirst: [LessonMove] = [.cover(.utilities, from: nil), .cover(.groceries, from: nil)]
		let payBill = LessonMove.spend(electricBill, .utilities, day: 12)
		let payRepair = LessonMove.spend(carRepair, .car, day: 24)
		return switch choice {
		case .untilPayday: [.assign(28_000, .groceries), .assign(8_000, .fun), .assign(14_000, .savings)]
		case .spread: [.assign(20_000, .groceries), .assign(4_000, .utilities), .assign(6_000, .car), .assign(8_000, .fun), .assign(12_000, .savings)]
		case .savingsFirst: [.assign(26_000, .savings), .assign(18_000, .groceries), .assign(6_000, .fun)]
		case .billFromSavings: [payBill, .cover(.utilities, from: .savings)]
		case .billFromGroceries: [payBill, .cover(.utilities, from: .groceries)]
		case .billLeft: [payBill]
		case .groceriesFromFun: [.cover(.groceries, from: .fun)]
		case .groceriesFromSavings: [.cover(.groceries, from: .savings)]
		case .groceriesLeft: []
		case .nextRent: shortFirst + [.assign(rent, .rent), .assign(18_000, .groceries), .assign(6_000, .car), .assign(4_000, .fun), .assignRest(.savings)]
		case .halfRent: shortFirst + [.assign(rent / 2, .rent), .assign(20_000, .groceries), .assign(16_000, .car), .assign(10_000, .fun), .assignRest(.savings)]
		case .onlyMay: shortFirst + [.assign(20_000, .groceries), .assign(6_000, .fun), .assign(24_000, .savings)]
		case .repairFromSavings: [payRepair, .cover(.car, from: .savings)]
		case .repairFromEveryday: [payRepair, .cover(.car, from: .fun), .cover(.car, from: .groceries)]
		case .repairFromToBudget: [payRepair, .cover(.car, from: nil)]
		case .repairLeft: [payRepair]
		case .keepLeftovers: []
		case .sweepLeftovers: [.sweep(.groceries, into: .savings), .sweep(.fun, into: .savings)]
		}
	}
}
