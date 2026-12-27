import Foundation
import VeritasCore

/// The lesson's envelopes, in the order the board lists them.
public enum LessonEnvelope: String, CaseIterable, Identifiable, Sendable {
	case rent
	case groceries
	case utilities
	case car
	case fun
	case savings

	public var id: String { rawValue }
}

/// The lesson's budget at one moment, as the core reads it.
public struct LessonBoard: Equatable, Sendable {
	public struct Row: Equatable, Identifiable, Sendable {
		public let envelope: LessonEnvelope
		public let budgeted: Int64
		public let available: Int64
		/// How far below zero the envelope is, or 0.
		public let short: Int64
		public let fill: Double
		public let tone: MoneyTone

		public var id: String { envelope.id }
	}

	public let rows: [Row]
	public let toBudget: Int64
	/// How far below zero To Budget is, or 0.
	public let toBudgetShort: Int64
	/// What all the envelopes below zero are short together.
	public let totalShort: Int64
	/// What Utilities still needs for the electric bill, Car Repairs for the
	/// repair and Rent for June's, and how much less than June's rent To Budget is.
	public let neededForBill: Int64
	public let neededForRepair: Int64
	public let neededForRent: Int64
	public let toBudgetUnderRent: Int64
	public let isAssigned: Bool
	public let checking: Int64

	public func available(_ envelope: LessonEnvelope) -> Int64 {
		rows.first { $0.envelope == envelope }?.available ?? 0
	}

	public func short(_ envelope: LessonEnvelope) -> Int64 {
		rows.first { $0.envelope == envelope }?.short ?? 0
	}

	/// The envelopes that read differently on `other`.
	public func changes(from other: LessonBoard) -> Set<LessonEnvelope> {
		Set(zip(rows, other.rows).filter { $0 != $1 }.map(\.0.envelope))
	}
}

/// What a choice moved: the board before it and after it, and the core's differences between them.
public struct LessonScene: Equatable, Sendable {
	public let start: LessonBoard
	public let end: LessonBoard
	private let taken: [LessonEnvelope: Int64]
	public let addedToSavings: Int64
	public let takenFromToBudget: Int64
	/// What Groceries and Fun Money gave up together.
	public let leftoversMoved: Int64

	init(from start: LessonBoard, to end: LessonBoard) throws {
		self.start = start
		self.end = end
		taken = try Dictionary(uniqueKeysWithValues: LessonEnvelope.allCases.map {
			($0, try LessonSums.difference(start.available($0), end.available($0)))
		})
		addedToSavings = try LessonSums.difference(end.available(.savings), start.available(.savings))
		takenFromToBudget = try LessonSums.difference(start.toBudget, end.toBudget)
		leftoversMoved = try LessonSums.total([taken[.groceries] ?? 0, taken[.fun] ?? 0])
	}

	/// How much budget the choice took out of an envelope.
	public func taken(from envelope: LessonEnvelope) -> Int64 { taken[envelope] ?? 0 }
}

/// The amounts the lesson's sentences need beside the sheet's own, worked out by the core as a formula in an amount field is.
enum LessonSums {
	static func difference(_ amount: Int64, _ other: Int64) throws -> Int64 {
		try evaluateAmount(text: "\(term(amount))-\(term(other))", style: .commaDot)
	}

	static func total(_ amounts: [Int64]) throws -> Int64 {
		guard !amounts.isEmpty else { return 0 }
		return try evaluateAmount(text: amounts.map(term).joined(separator: "+"), style: .commaDot)
	}

	/// How far below zero an amount is, or 0.
	static func short(_ amount: Int64) throws -> Int64 {
		amount < 0 ? try difference(0, amount) : 0
	}

	private static func term(_ amount: Int64) throws -> String {
		"(\(try amountEditText(amount: amount, style: .commaDot)))"
	}
}

/// One thing that happens to the lesson's budget.
enum LessonMove: Hashable, Sendable {
	case receive(Int64, day: Int)
	case assign(Int64, LessonEnvelope)
	/// Whatever To Budget still holds.
	case assignRest(LessonEnvelope)
	case spend(Int64, LessonEnvelope, day: Int)
	/// A purchase that costs this much more than the envelope holds.
	case overspend(by: Int64, LessonEnvelope, day: Int)
	/// The rest of a month's spending, down to what's left at the end of it.
	case spendDown(to: Int64, LessonEnvelope, day: Int)
	/// The core covers the envelope as far as the other one goes; `nil` is To Budget.
	case cover(LessonEnvelope, from: LessonEnvelope?)
	/// In June, everything an envelope carried over moves to another.
	case sweep(LessonEnvelope, into: LessonEnvelope)
}

/// A made-up household's budget that the core runs in a folder of its own and
/// removes afterwards. The lesson's figures all come from here, so it can't
/// teach arithmetic the app doesn't do, and it never touches a real budget.
actor LessonBudget {
	/// The story runs through one May, with June's first look at the end.
	static let may = Month(year: 2026, month: 5)
	static let june = Month(year: 2026, month: 6)

	private let session: any BudgetSession
	private let folder: URL
	private let checking: String
	private let income: String
	private let envelopes: [LessonEnvelope: String]

	private init(session: any BudgetSession, folder: URL, checking: String, income: String, envelopes: [LessonEnvelope: String]) {
		self.session = session
		self.folder = folder
		self.checking = checking
		self.income = income
		self.envelopes = envelopes
	}

	static func open() async throws -> LessonBudget {
		let folder = FileManager.default.temporaryDirectory.appending(path: "lesson-\(UUID().uuidString)", directoryHint: .isDirectory)
		do {
			let path = folder.path(percentEncoded: false)
			let options = NewBudgetOptions(retirement401k: false, hsa: false, accounts: [NewAccount(name: "Checking", kind: .checking, startingBalance: 0)])
			let core = try await Core.cancellable {
				try await Session.createBudget(name: "Lesson", directory: path, format: NumberFormat(currency: nil, style: .commaDot, hideDecimals: false), options: options, today: WorkspaceModel.today(), cancel: $0)
			}
			return try await furnish(CoreBudgetSession(core), in: folder)
		} catch {
			try? FileManager.default.removeItem(at: folder)
			throw error
		}
	}

	private static func furnish(_ session: any BudgetSession, in folder: URL) async throws -> LessonBudget {
		do {
			let group = "Lesson"
			try await session.perform(.createCategoryGroup(name: group))
			guard let made = try await sheet(of: session, in: may).groups.first(where: { $0.name == group }) else { throw missing }
			for envelope in LessonEnvelope.allCases {
				try await session.perform(.createCategory(groupId: made.id, name: envelope.rawValue))
			}
			let sheet = try await sheet(of: session, in: may)
			let rows = sheet.groups.first { $0.id == made.id }?.envelopes ?? []
			let ids = Dictionary(uniqueKeysWithValues: rows.compactMap { row in LessonEnvelope(rawValue: row.name).map { ($0, row.id) } })
			guard ids.count == LessonEnvelope.allCases.count,
			      let income = sheet.groups.first(where: \.isIncome)?.envelopes.first?.id,
			      let checking = try await session.accounts().accounts.first?.id
			else { throw missing }
			return LessonBudget(session: session, folder: folder, checking: checking, income: income, envelopes: ids)
		} catch {
			await session.close()
			throw error
		}
	}

	private static let missing = FfiError.Internal(message: "The lesson's budget is missing an account or envelope.")

	private static func sheet(of session: any BudgetSession, in month: Month) async throws -> BudgetMonth {
		try await session.budgetMonth(month, today: "\(month.year)-0\(month.month)-01")
	}

	/// Makes the moves and says how many changes that was, for `undo(_:)`.
	func make(_ moves: [LessonMove]) async throws -> Int {
		var made = 0
		for move in moves {
			guard let command = try await command(for: move) else { continue }
			try await session.perform(command)
			made += 1
		}
		return made
	}

	func undo(_ changes: Int) async throws {
		for _ in 0..<changes {
			try await session.undo()
		}
	}

	func board(in month: Month) async throws -> LessonBoard {
		let sheet = try await Self.sheet(of: session, in: month)
		let rows = Dictionary(sheet.groups.flatMap(\.envelopes).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		let lines = try LessonEnvelope.allCases.compactMap { envelope in
			try envelopes[envelope].flatMap { rows[$0] }.map { row in
				LessonBoard.Row(
					envelope: envelope, budgeted: row.budgeted, available: row.available, short: try LessonSums.short(row.available),
					fill: row.fill, tone: row.tone
				)
			}
		}
		func needed(_ cost: Int64, in envelope: LessonEnvelope) throws -> Int64 {
			try LessonSums.difference(cost, lines.first { $0.envelope == envelope }?.available ?? 0)
		}
		return LessonBoard(
			rows: lines,
			toBudget: sheet.toBudget,
			toBudgetShort: try LessonSums.short(sheet.toBudget),
			totalShort: try LessonSums.total(lines.map(\.short)),
			neededForBill: try needed(BudgetLesson.electricBill, in: .utilities),
			neededForRepair: try needed(BudgetLesson.carRepair, in: .car),
			neededForRent: try needed(BudgetLesson.rent, in: .rent),
			toBudgetUnderRent: try LessonSums.difference(BudgetLesson.rent, sheet.toBudget),
			isAssigned: sheet.allAssigned,
			checking: try await session.accounts().accounts.first { $0.id == checking }?.total ?? 0
		)
	}

	func close() async {
		await session.close()
		try? FileManager.default.removeItem(at: folder)
	}

	private func command(for move: LessonMove) async throws -> Command? {
		switch move {
		case .receive(let amount, let day):
			return transaction(amount, in: income, on: day)
		case .assign(let amount, let envelope):
			return amount == 0 ? nil : .moveBudget(month: Self.may, amount: amount, fromCategoryId: nil, toCategoryId: envelopes[envelope])
		case .assignRest(let envelope):
			let left = try await board(in: Self.may).toBudget
			return left <= 0 ? nil : .moveBudget(month: Self.may, amount: left, fromCategoryId: nil, toCategoryId: envelopes[envelope])
		case .spend(let amount, let envelope, let day):
			return transaction(-amount, in: envelopes[envelope], on: day)
		case .overspend(let over, let envelope, let day):
			return transaction(-(try await board(in: Self.may).available(envelope) + over), in: envelopes[envelope], on: day)
		case .spendDown(let left, let envelope, let day):
			let spent = try await board(in: Self.may).available(envelope) - left
			return spent <= 0 ? nil : transaction(-spent, in: envelopes[envelope], on: day)
		case .cover(let envelope, let source):
			guard let id = envelopes[envelope], try await board(in: Self.may).available(envelope) < 0 else { return nil }
			return .coverOverspending(month: Self.may, categoryId: id, fromCategoryId: source.flatMap { envelopes[$0] }, amount: nil)
		case .sweep(let envelope, let target):
			let carried = try await board(in: Self.june).available(envelope)
			return carried <= 0 ? nil : .moveBudget(month: Self.june, amount: carried, fromCategoryId: envelopes[envelope], toCategoryId: envelopes[target])
		}
	}

	private func transaction(_ amount: Int64, in category: String?, on day: Int) -> Command {
		.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: checking, date: String(format: "2026-05-%02d", day), amount: amount,
			payeeId: nil, payeeName: nil, categoryId: category, notes: nil, cleared: true, splits: []
		))
	}
}
