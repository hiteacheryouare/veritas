import Foundation
import Observation
import VeritasCore

/// One dialog for three jobs (design/layouts.md §14 and §15): closing an
/// envelope or a goal, whichever way its balance points, and covering an
/// overspent envelope from several places. Every figure is the core's preview.
@MainActor
@Observable
public final class BudgetSplitModel: Identifiable {
	public enum Job: Hashable, Sendable {
		case close
		case closeGoal(id: String)
		case cover(Month)
	}

	/// The first row takes the rest and has no field. The others have one.
	public struct Row: Identifiable {
		public let id: Int
		public var place: BudgetPlace?
		public let field: AmountFieldModel?
	}

	public let job: Job
	public let categoryID: String
	public let name: String
	public private(set) var goal: GoalSummary?
	public private(set) var rows: [Row] = []
	public private(set) var envelopes: [EnvelopeRow] = []
	public private(set) var split: SplitPreview?
	/// Closing only.
	public private(set) var closing: ClosePreview?
	/// Covering only: the first later month a place would newly end below zero (TB-14.6).
	public private(set) var laterShortfall: LaterShortfall?
	public var movesLater = false
	/// Where later months go once the person picks, instead of the core's default.
	public var chosenLaterPlace: BudgetPlace?
	public private(set) var failure: LoadFailure?
	public private(set) var problem: String?
	public private(set) var isSaving = false

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private let source: BudgetPlace
	@ObservationIgnored private var nextID = 0
	@ObservationIgnored private let newestRead: NewestRead
	private var hasPlaces = false
	/// The budget's `changeCount` when `split` was read.
	private var readAt = 0
	/// The core turned down the choices on screen, and `problem` says why.
	private var isRefused = false
	/// The change was made, so the dialog has nothing left to do.
	public private(set) var isSaved = false

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

	public init(workspace: WorkspaceModel, job: Job, categoryID: String, name: String, goal: GoalSummary? = nil, source: String? = nil) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		self.job = job
		self.categoryID = categoryID
		self.name = name
		self.goal = goal
		self.source = BudgetPlace(categoryId: source)
	}

	public var format: MoneyFormat { workspace.format }
	public var isReady: Bool { split != nil && hasPlaces }
	public var balance: Int64 { split?.balance ?? 0 }
	public var isShort: Bool { balance < 0 }
	public var isCover: Bool {
		if case .cover = job { return true }
		return false
	}
	public var canSplitEvenly: Bool { rows.count > 1 }
	public var laterPlace: BudgetPlace { chosenLaterPlace ?? closing?.laterDefault ?? BudgetPlace(categoryId: nil) }

	/// Closing can go ahead: it adds up, every row has a place, and every amount reads.
	public var canSave: Bool {
		guard workspace.readOnly == nil, isReady, let split, split.ready, missing == nil, !isSaving, !isRefused, failure == nil else { return false }
		return rows.allSatisfy { row in row.field.map { $0.problem == nil && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } ?? true }
			&& zip(rows, split.rows).allSatisfy { $0.field == nil || $1.amount > 0 }
	}

	/// What the preview depends on, for the dialog's `task(id:)`.
	public var signature: [String] { edits + ["\(workspace.changeCount)"] }

	/// What the person has chosen and typed.
	private var edits: [String] {
		rows.map { "\($0.id)|\($0.place.map { $0.categoryId ?? "to-budget" } ?? "")|\($0.field?.text ?? "")" }
			+ ["\(movesLater)", chosenLaterPlace.map { $0.categoryId ?? "to-budget" } ?? ""]
	}

	public func preview(of row: Row) -> SplitRowPreview? {
		guard let split, let index = rows.firstIndex(where: { $0.id == row.id }), split.rows.indices.contains(index) else { return nil }
		return split.rows[index]
	}

	/// What a row can choose: every place no other row uses.
	public func choices(for row: Row) -> [EnvelopeRow] {
		let taken = Set(rows.filter { $0.id != row.id }.compactMap { $0.place?.categoryId })
		return envelopes.filter { !taken.contains($0.id) }
	}

	public func offersToBudget(_ row: Row) -> Bool {
		!rows.contains { $0.id != row.id && $0.place == BudgetPlace(categoryId: nil) }
	}

	public var canAddRow: Bool { balance != 0 && rows.count <= envelopes.count }

	public func name(of place: BudgetPlace) -> String {
		guard let id = place.categoryId else { return SplitWords.toBudget }
		return envelopes.first { $0.id == id }?.name ?? ""
	}

	/// The month's spending already dated leaves the envelope below 0 (closing), or a cover leaves a place there later.
	public var laterWarning: String? {
		if let below = closing?.belowZero { return SplitWords.belowZeroLater(ReportPeriod.monthYear(below.month), amount: format.currency(-below.amount)) }
		return laterShortfall.map { below in
			SplitWords.coverBelowZeroLater(name(of: below.place), toBudget: below.place.categoryId == nil, month: ReportPeriod.monthYear(below.month), amount: format.currency(-below.amount))
		}
	}

	public func warning(for row: Row) -> String? {
		guard let place = row.place, let change = preview(of: row)?.change, change.warns else { return nil }
		return SplitWords.endsBelowZero(name(of: place), toBudget: place.categoryId == nil, amount: format.currency(-change.after))
	}

	public var linesToRead: LinesToRead {
		var all = LinesToRead(warnings: Dictionary(uniqueKeysWithValues: rows.map { ("row.\($0.id)", warning(for: $0)) }))
			.with(LinesToRead(warnings: ["later": laterWarning], notes: [
				"balance": split.map { .init($0.balance, says: SplitWords.balanceChanged) }, "rest": rest.map { .init($0, says: SplitWords.spokenRest(format.currency($0)), isLeftOver: true) },
				"later": laterNote
			]))
		(all.form, all.readAt, all.missing) = (edits, readAt, missing)
		return all
	}

	/// The first thing a row still needs, from the top. The one that takes the rest needs only a place.
	private var missing: LinesToRead.Missing? {
		guard workspace.readOnly == nil, isReady, let split, split.rows.count == rows.count else { return nil }
		for (row, line) in zip(rows, split.rows) {
			if row.place == nil { return .init(SplitWords.choosePlaces(isToBudgetTaken: rows.contains { $0.place == BudgetPlace(categoryId: nil) })) }
			guard let field = row.field else { continue }
			if let problem = field.problem { return .init(problem, isShown: true) }
			if field.isBlank { return .init(AmountFieldModel.blank) }
			if line.amount <= 0 { return .init(WalletFormWords.amountNeeded) }
		}
		return split.unassigned < 0 ? .init(SplitWords.over(format.currency(-split.unassigned), isShort: isShort), isShown: true) : nil
	}

	/// The first row's amount, which is what the others leave.
	private var rest: Int64? { rows.count > 1 ? split?.rows.first?.amount : nil }

	/// The budget in later months that moves too, and where to unless the person picked it.
	private var laterNote: LinesToRead.Note? {
		guard movesLater, let closing, !closing.laterBudget.isEmpty else { return nil }
		let moves = SplitWords.later(format.currency(closing.laterTotal), months: closing.laterBudget.count, moving: true)
		return .init([closing.laterBudget, laterPlace] as [AnyHashable], says: "\(moves) \(SplitWords.moveLater) \(name(of: laterPlace))")
	}

	public func setPlace(_ place: BudgetPlace, for id: Int) {
		guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
		rows[index].place = place
	}

	/// Returns the new row's id, whose field takes the keys.
	@discardableResult
	public func addRow() -> Int? {
		guard canAddRow else { return nil }
		let field = field(0)
		field.type("")
		rows.append(row(place: nil, field: field))
		return rows.last?.id
	}

	/// The rest can only go once another row can take it over.
	public func removeRow(_ id: Int) {
		guard rows.count > 1, let index = rows.firstIndex(where: { $0.id == id }) else { return }
		rows.remove(at: index)
		if index == 0 { rows[0] = row(place: rows[0].place, field: nil) }
	}

	public func splitEvenly() {
		let shares = VeritasCore.splitEvenly(amount: balance, count: UInt32(rows.count))
		guard shares.count == rows.count else { return }
		rows = zip(rows, shares).enumerated().map { index, pair in
			row(place: pair.0.place, field: index == 0 ? nil : field(pair.1))
		}
	}

	public func open() async {
		if !hasPlaces { await readPlaces() }
		if hasPlaces { await refresh() }
	}

	private func readPlaces() async {
		let month = coverMonth ?? BudgetScreenModel.currentMonth()
		let today = WorkspaceModel.today()
		guard let answer = await workspace.attempt({ try await $0.budgetMonth(month, today: today) }) else { return }
		switch answer {
		case .failure(let error):
			failure = LoadFailure(error, loading: .budget, after: failure)
		case .success(let sheet):
			envelopes = sheet.groups.filter { !$0.isIncome && !$0.hidden }.flatMap(\.envelopes).filter { !$0.hidden && $0.id != categoryID }
			hasPlaces = true
		}
	}

	public func refresh() async {
		guard !isSaving, !isSaved else { return }
		await newestRead { await self.read(isOvertaken: $0) }
	}

	private func read(isOvertaken: () -> Bool) async {
		let change = workspace.changeCount
		var drafts: [SplitDraft] = []
		for row in rows {
			let amount: Int64? = if let field = row.field { max(await field.peek() ?? 0, 0) } else { nil }
			drafts.append(SplitDraft(place: row.place, amount: amount))
		}
		let (categoryID, later, today) = (categoryID, movesLater ? laterPlace : nil, WorkspaceModel.today())
		let month = coverMonth
		let answer = await workspace.attempt { [drafts] session -> (SplitPreview, ClosePreview?, LaterShortfall?) in
			if let month {
				let preview = try await session.coverPreview(categoryID, month: month, rows: drafts, today: today)
				return (preview.split, nil, preview.laterShortfall)
			}
			let preview = try await session.closePreview(categoryID, rows: drafts, moveLaterTo: later, today: today)
			return (preview.split, preview, nil)
		}
		// One that was still being read when it saved is of the balance before that.
		guard !isOvertaken(), !isSaving, !isSaved, let answer else { return }
		switch answer {
		case .success(let (split, closing, laterShortfall)):
			if hasPlaces { failure = nil }
			if isRefused {
				isRefused = false
				problem = nil
			}
			(self.split, readAt) = (split, change)
			self.closing = closing
			self.laterShortfall = laterShortfall
			if split.balance == 0 {
				rows = []
			} else if rows.isEmpty {
				rows = [row(place: source, field: nil)]
				await read(isOvertaken: isOvertaken)
			}
		case .failure(let error as FfiError) where split != nil && error.isInvalid:
			isRefused = true
			problem = ErrorPresentation.coreMessage(error)
		case .failure(let error):
			failure = LoadFailure(error, loading: .budget, after: failure)
		}
	}

	/// Saves the amounts on screen. One that isn't of the balance as it is now is read again and said here.
	///
	/// `read` is what was on screen when they pressed Save.
	@discardableResult
	public func save(having read: LinesToRead) async -> Bool {
		problem = nil
		// The preview must be of exactly these rows, or a newer place could take an older amount.
		guard await workspace.checked({ edits }, by: refresh) != nil else { return false }
		let news = linesToRead.newLines(since: read)
		if news.contains(SplitWords.balanceChanged) { problem = problem ?? SplitWords.balanceChanged }
		let isReady = canSave
		if !isReady { await sayWhichCannotBeRead() }
		guard !isSaved, !linesToRead.stops(read), isReady, let split else { return false }
		isSaving = true
		let lines = zip(rows, split.rows).compactMap { row, line in
			row.place.flatMap { line.amount > 0 ? SplitRow(place: $0, amount: line.amount) : nil }
		}
		let later = movesLater ? laterPlace : nil
		let command: Command = switch job {
		case .close: .closeEnvelope(categoryId: categoryID, balance: split.balance, rows: lines, moveLaterTo: later)
		case .closeGoal(let id): .closeGoal(goalId: id, balance: split.balance, rows: lines, moveLaterTo: later)
		case .cover(let month): .coverFromSeveral(month: month, categoryId: categoryID, rows: lines)
		}
		var refusal: String?
		isSaved = await workspace.perform(command, retry: { [weak self] in _ = await self?.save(having: read) }, inline: { refusal = $0 })
		isSaving = false
		if isSaved { return true }
		await refresh()
		problem = refusal ?? problem
		return false
	}

	/// The first field that can't be read says so under its row, unless a row above needs a place first.
	private func sayWhichCannotBeRead() async {
		for row in rows {
			guard row.place != nil else { return }
			if let field = row.field, await field.commit() == nil { return }
		}
	}

	private var coverMonth: Month? {
		guard case .cover(let month) = job else { return nil }
		return month
	}

	private func row(place: BudgetPlace?, field: AmountFieldModel?) -> Row {
		nextID += 1
		return Row(id: nextID, place: place, field: field)
	}

	private func field(_ amount: Int64) -> AmountFieldModel {
		AmountFieldModel(amount: amount, style: workspace.numberStyle, reader: workspace.budgetAmountReader)
	}
}

extension FfiError {
	var isInvalid: Bool {
		if case .Invalid = self { true } else { false }
	}
}
