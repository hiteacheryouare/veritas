import Foundation
import Observation
import VeritasCore

public extension ImportPreviewRow {
	/// The row already here that this one looks like.
	var match: ImportExistingRow? {
		if case .matched(let existing, _) = status { existing } else { nil }
	}
}

/// File, "Import Transactions…": one statement of an OFX, QFX or QIF file
/// into one account. The core reads and reviews the file and decides what each
/// row is. This model keeps what the user chose and sends it back to be applied.
@MainActor
@Observable
public final class ImportTransactionsModel: Identifiable {
	public struct Group: Identifiable, Equatable {
		public enum Kind: Equatable { case interest, new, matched, heldBack }
		public let kind: Kind
		public let rows: [ImportPreviewRow]
		public var id: String {
			switch kind {
			case .interest: "interest"
			case .new: "new"
			case .matched: "matched"
			case .heldBack: "heldBack"
			}
		}
	}

	public let fileName: String
	public let accountName: String
	public private(set) var preview: ImportPreview?
	public private(set) var problem: String?
	public private(set) var isLoading = false
	public private(set) var isApplying = false
	/// How far writing the import has got.
	public let meter = WorkMeter()
	/// How many rows the import wrote, once it has been applied.
	public private(set) var appliedCount: Int?
	/// What the user picked per row index. A row not here takes its default.
	public private(set) var picked: [UInt32: ImportRowAction] = [:]
	public var bills = ImportBillAnswers()
	public var markCleared = true
	public var confirmedCurrency = false
	public private(set) var statement: UInt32 = 0
	public private(set) var dateOrder: ImportDateOrder?
	/// An investment statement's value, editable before anything is saved (VAL-10.1).
	public private(set) var value: StatementValueField?

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let file: Data
	@ObservationIgnored private let accountID: String
	@ObservationIgnored private var reads = 0
	/// The budget's `changeCount` when the review was read.
	@ObservationIgnored private var reviewedAt = 0
	@ObservationIgnored private let readToday: () -> String

	public init(workspace: WorkspaceModel, file: Data, fileName: String, accountID: String, accountName: String, today: @autoclosure @escaping () -> String = WorkspaceModel.today()) {
		self.workspace = workspace
		self.file = file
		self.fileName = fileName
		self.accountID = accountID
		self.accountName = accountName
		readToday = today
	}

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
	public var format: MoneyFormat { workspace.format }
	private var today: String { readToday() }

	private var request: ImportRequest {
		ImportRequest(file: file, fileName: fileName, accountId: accountID, statement: statement, dateOrder: dateOrder, today: today)
	}

	/// A read a later one has overtaken changes nothing.
	public func load() async {
		reads += 1
		let mine = reads
		isLoading = true
		problem = nil
		defer { if mine == reads { isLoading = false } }
		let request = request
		let change = workspace.changeCount
		do {
			let answer = try await workspace.quietly { try await $0.importPreview(request) }
			guard mine == reads else { return }
			guard let shown = answer else {
				preview = nil
				value = nil
				return
			}
			preview = shown
			reviewedAt = change
			picked = [:]
			bills = ImportBillAnswers()
			value = shown.statementValue.map { StatementValueField(review: $0, style: workspace.numberStyle, today: today) }
			if dateOrder == nil { dateOrder = shown.dateOrderAssumed }
		} catch {
			guard mine == reads else { return }
			preview = nil
			value = nil
			problem = message(for: error)
		}
	}

	private func message(for error: any Error) -> String {
		if case .inline(let message) = ErrorPresentation(error) { return message }
		return "We couldn't read this file. Download it from your bank again, or choose another one."
	}

	public func chooseStatement(_ index: UInt32) async {
		guard index != statement else { return }
		statement = index
		await load()
	}

	public func chooseDateOrder(_ order: ImportDateOrder) async {
		guard order != dateOrder else { return }
		dateOrder = order
		await load()
	}

	public func action(for row: ImportPreviewRow) -> ImportRowAction {
		picked[row.index] ?? row.defaultAction
	}

	public func choose(_ action: ImportRowAction, for row: ImportPreviewRow) {
		guard row.allowedActions.contains(action) else { return }
		if action == row.defaultAction, row.interest?.asks != true {
			picked[row.index] = nil
		} else {
			picked[row.index] = action
		}
	}

	public func isIncluded(_ row: ImportPreviewRow) -> Bool { action(for: row) == row.including }

	public func toggle(_ row: ImportPreviewRow) {
		choose(isIncluded(row) ? .skip : row.including, for: row)
	}

	public var interestWords: InterestWords { InterestWords(workspace) }

	public func waitingInterest(for row: ImportPreviewRow) -> InterestEntry? { workspace.waitingInterest(accountID, for: row.interest) }

	/// What "Is this the interest?" is set to. A possible match starts on nothing.
	public func interestChoice(for row: ImportPreviewRow) -> ImportRowAction? {
		row.interest?.asks == true ? picked[row.index] : action(for: row)
	}

	public var groups: [Group] {
		guard let preview else { return [] }
		func rows(_ keep: (ImportRowStatus) -> Bool) -> [ImportPreviewRow] { preview.rows.filter { keep($0.status) } }
		let interest = preview.rows.filter(\.asksAboutInterest)
		let new = preview.rows.filter { row in if case .new = row.status { true } else { row.addsInterest } }
		let matched = rows { if case .matched = $0 { true } else { false } }
		let held = rows { status in
			switch status {
			case .heldBack, .interestInPayments: true
			default: false
			}
		}
		return [Group(kind: .interest, rows: interest), Group(kind: .new, rows: new), Group(kind: .matched, rows: matched), Group(kind: .heldBack, rows: held)]
			.filter { !$0.rows.isEmpty }
	}

	public var alreadyImportedCount: Int {
		preview?.rows.filter { if case .duplicate = $0.status { true } else { false } }.count ?? 0
	}

	/// The core's "This file is already imported. …", while the value field
	/// still holds what the file gave it.
	public var alreadyImportedLine: String? {
		guard let line = preview?.alreadyImported, value?.isAsFiled ?? true else { return nil }
		return line
	}

	public var addCount: Int { preview?.rows.filter { $0.adds(action(for: $0)) }.count ?? 0 }
	/// Rows linked to one the person entered, or to interest we added.
	public var linkCount: Int { preview?.rows.filter { action(for: $0) == .attach && $0.match?.imported != true }.count ?? 0 }
	public var importedLinkCount: Int { preview?.rows.filter { action(for: $0) == .attach && $0.match?.imported == true }.count ?? 0 }
	/// Bank lines that take over the interest we worked out.
	public var interestCount: Int { preview?.rows.filter { action(for: $0) == .asInterest && !$0.adds(.asInterest) }.count ?? 0 }
	private var writes: Int { addCount + linkCount + importedLinkCount + interestCount }

	/// A file in another currency than the budget waits for the user's yes.
	public var needsCurrencyConfirmation: Bool { preview?.currencyMismatch != nil }

	public var canApply: Bool {
		guard preview != nil, !isLoading, !isApplying, workspace.readOnly == nil else { return false }
		if needsCurrencyConfirmation && !confirmedCurrency { return false }
		if alreadyImportedLine != nil { return false }
		if let rows = preview?.rows, rows.contains(where: { action(for: $0) == .add && !bills.isReady($0) }) { return false }
		if let rows = preview?.rows, rows.contains(where: { $0.interest?.asks == true && picked[$0.index] == nil }) { return false }
		return writes > 0 || value != nil
	}

	/// Rows matching the person's own that stay out of the books, so a false match is never hidden.
	public var matchedLeftOutCount: Int { preview?.rows.filter { action(for: $0) == .skip && $0.match?.imported == false }.count ?? 0 }
	public var importedLeftOutCount: Int { preview?.rows.filter { action(for: $0) == .skip && $0.match?.imported == true }.count ?? 0 }

	public var choices: [ImportChoice] {
		bills.choices(preview?.rows ?? [], picked: picked).sorted { $0.row < $1.row }
	}

	/// Stops the import being written, and the budget stays as it was.
	public func stopApplying() {
		if isApplying { meter.stop() }
	}

	/// True when the import was written and the sheet can close.
	public func apply() async -> Bool {
		guard canApply else { return false }
		let applied = await meter.measure(write)
		if meter.isStopped { problem = nil }
		return applied
	}

	private func write() async -> Bool {
		isApplying = true
		problem = nil
		defer { isApplying = false }
		guard let command = await workspace.checked({ await importing() }, by: reviewIfChanged), problem == nil, reviewedAt == workspace.changeCount else { return false }
		let writes = writes
		let applied = await workspace.performImport(command, inline: { problem = $0 })
		if applied { appliedCount = writes }
		return applied
	}

	/// The import as it stands, or `nil` with `problem` set when there's nothing to import.
	private func importing() async -> Command? {
		var stated: ImportValue?
		switch await value?.outcome() ?? .none {
		case .none: break
		case .value(let found): stated = found
		case .problem(let message):
			problem = message
			return nil
		}
		guard stated != nil || writes > 0 else {
			problem = problem ?? "Enter the account's value, or choose rows to import."
			return nil
		}
		return .importTransactions(request: request, choices: choices, markCleared: markCleared, confirmCurrency: confirmedCurrency, value: stated)
	}

	/// The core finds matches as the budget is when it imports, so a review that isn't the one on screen is shown instead.
	private func reviewIfChanged() async {
		let change = workspace.changeCount
		guard change != reviewedAt, let shown = preview else { return }
		let request = request
		let now: ImportPreview
		switch await workspace.attempt({ try await $0.importPreview(request) }) {
		case .success(let read)?: now = read
		case .failure(let error)?:
			problem = message(for: error)
			return
		case nil: return
		}
		reviewedAt = change
		guard now != shown else { return }
		if now.statementValue != shown.statementValue {
			let last = value
			value = now.statementValue.map { StatementValueField(review: $0, style: workspace.numberStyle, today: today).keepingTyped(from: last) }
		}
		preview = now
		let rows = Dictionary(uniqueKeysWithValues: now.rows.map { ($0.index, $0) })
		picked = picked.filter { rows[$0.key]?.allowedActions.contains($0.value) == true }
		bills.keep(now.rows)
		problem = ImportWords.changedSinceReview
	}
}
