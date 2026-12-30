import Foundation
import Observation
import VeritasCore

/// One line of a split being edited.
@MainActor
@Observable
public final class SplitLineEditor: Identifiable {
	public let id: String
	/// `nil` for a line added in this edit.
	public let lineID: String?
	public let amount: AmountFieldModel
	public var categoryID: String? {
		didSet { awaiting = nil }
	}
	/// The accounts whose suggested envelope hasn't been read, unless the person picks one first.
	@ObservationIgnored fileprivate var awaiting: LineEnds?
	/// The envelope we suggested for them.
	fileprivate var filledCategoryID: String?
	public var notes: String
	/// A line with its own payee keeps it, so a loan payment's principal stays a transfer.
	public fileprivate(set) var payeeID: String?
	/// It moves money to or from another account.
	public fileprivate(set) var isTransfer: Bool

	init(lineID: String?, amount: Int64, categoryID: String?, notes: String, payeeID: String? = nil, isTransfer: Bool = false, style: NumberStyle, reader: any AmountReader) {
		id = lineID ?? UUID().uuidString
		self.lineID = lineID
		self.payeeID = payeeID
		self.isTransfer = isTransfer
		self.amount = AmountFieldModel(amount: amount, style: style, reader: reader)
		self.categoryID = categoryID
		self.notes = notes
	}

	public var target: SplitTarget {
		if isTransfer, let payeeID { .account(payeeID: payeeID) } else { .envelope(categoryID) }
	}
}

/// Quick entry and the transaction editor (R-ACC-2, R-ACC-4): payee with
/// memory, amount, envelope, account, date, notes, cleared, and splits that
/// must add up (edge case 6).
@MainActor
@Observable
public final class TransactionEditorModel: Identifiable {
	public let id = UUID()
	public let editing: RegisterRow?
	public var payeeText: String
	public var payeeID: String?
	public let amount: AmountFieldModel
	/// Money in. Off means money out, the usual case.
	public var isDeposit: Bool
	public var categoryID: String?
	public var accountID: String
	public var date: Date
	public var notes: String
	public var cleared: Bool
	public private(set) var splits: [SplitLineEditor] = []
	public private(set) var payees: [PayeeDetail] = []
	public private(set) var envelopes: [EnvelopeGroup] = []
	public private(set) var accounts: [AccountDetail] = []
	private var repeatedTransfers = RepeatedTransfers()
	public private(set) var problem: String?
	/// Saving it would count a loan's interest twice, and how. It still saves.
	public private(set) var countedElsewhere: InterestCountedElsewhere?
	/// One id for however many times it's saved, so the core refuses to add the row twice.
	@ObservationIgnored private let newID = UUID().uuidString.lowercased()
	@ObservationIgnored private let newestRead: NewestRead
	public private(set) var isSaving = false
	@ObservationIgnored private var isSaved = false
	public var interestWords: InterestWords { InterestWords(workspace) }
	/// Filled from the payee's last transaction.
	public private(set) var remembered = false
	/// What we filled in, which is ours for as long as the person leaves it.
	private var filled = Filled()
	private struct Filled {
		var accountID: String?
		var categoryID: String?
		var amount: String?
	}
	/// A reconciled row keeps its cleared mark until it's unlocked, as in Actual.
	public private(set) var isLocked: Bool
	/// R-XFER-4: a new transfer leaving the budget says what it's for.
	public let transferPurpose: TransferPurposeModel
	public private(set) var transferAsks = false
	/// The `transferKey` that `transferAsks` is the answer for.
	@ObservationIgnored private var transferRead: String?

	@ObservationIgnored let workspace: WorkspaceModel
	/// The `#tag` list under the notes field.
	public let tags: TagCompletionModel
	@ObservationIgnored let reader: any AmountReader
	@ObservationIgnored private var amountTouched = false

	/// `accountID` is `nil` where no one account is on screen: a new row then
	/// starts on the last account used, or the first on-budget one.
	public init(workspace: WorkspaceModel, accountID: String?, editing: RegisterRow? = nil, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		tags = TagCompletionModel(workspace: workspace)
		self.reader = reader
		self.editing = editing
		self.accountID = editing?.accountId ?? accountID ?? workspace.lastUsedAccountID ?? ""
		payeeText = editing?.payeeName ?? ""
		payeeID = editing?.payeeId
		amount = AmountFieldModel(amount: abs(editing?.amount ?? 0), style: workspace.numberStyle, reader: reader)
		isDeposit = (editing?.amount ?? -1) > 0
		categoryID = editing?.categoryId
		date = editing.flatMap { Self.date($0.date) } ?? AppClock.shared.now
		notes = editing?.notes ?? ""
		cleared = editing?.cleared ?? false
		isLocked = editing?.reconciled ?? false
		transferPurpose = TransferPurposeModel(workspace: workspace)
		if let editing {
			splits = editing.lines.map { line in
				SplitLineEditor(
					lineID: line.id, amount: editing.amount > 0 ? line.amount : -line.amount, categoryID: line.categoryId, notes: line.notes ?? "",
					payeeID: line.payeeId == editing.payeeId ? nil : line.payeeId,
					isTransfer: line.transferAccountId != nil,
					style: workspace.numberStyle, reader: reader
				)
			}
		}
	}

	public var format: MoneyFormat { workspace.format }
	public var isNew: Bool { editing == nil }
	public var isSplit: Bool { !splits.isEmpty }

	public func load() async {
		payees = await workspace.report { try await $0.payees() } ?? []
		let all = (await workspace.report { try await $0.accounts() })?.accounts ?? []
		repeatedTransfers = RepeatedTransfers(payees: payees, accounts: all, format: format)
		accounts = all.filter { !$0.closed || $0.id == editing?.accountId }
		if isNew, !accounts.contains(where: { $0.id == accountID }) {
			accountID = accounts.first { !$0.offBudget }?.id ?? accounts.first?.id ?? accountID
			filled.accountID = accountID
		}
		let month = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		envelopes = await workspace.budgetMonth(month)?.groups.filter { !$0.hidden } ?? []
	}

	/// Payees whose names start with what's typed, favorites first, then the
	/// other accounts as transfers.
	public var suggestions: [PayeeDetail] {
		let typed = payeeText.trimmingCharacters(in: .whitespaces)
		guard !typed.isEmpty, payeeID == nil || payees.first(where: { $0.id == payeeID })?.name != payeeText else { return [] }
		return payees
			.filter { $0.transferAccountId != accountID && $0.name.localizedStandardRange(of: typed)?.lowerBound == $0.name.startIndex }
			.sorted { ($0.favorite ? 0 : 1, $0.name) < ($1.favorite ? 0 : 1, $1.name) }
			.prefix(8)
			.map { $0 }
	}

	/// The balance beside a transfer's name when another account has the same one.
	public func balance(of payee: PayeeDetail) -> String? { repeatedTransfers.balance(of: payee) }

	public func typePayee(_ text: String) {
		payeeText = text
		if let chosen = payees.first(where: { $0.id == payeeID }), chosen.name != text { payeeID = nil }
	}

	public func typeAmount(_ text: String) {
		amountTouched = true
		amount.type(text)
	}

	/// D38: a new transaction takes the payee's last envelope and amount, only
	/// where nothing was typed yet.
	public func choose(_ payee: PayeeDetail) async {
		payeeID = payee.id
		payeeText = payee.name
		guard isNew, payee.transferAccountId == nil else { return }
		let id = payee.id
		guard let memory = await workspace.report({ try await $0.payeeMemory(id) }) ?? nil else { return }
		if categoryID == nil {
			categoryID = memory.categoryId
			filled.categoryID = categoryID
		}
		if !amountTouched, amount.text == reader.editText(0, style: workspace.numberStyle) {
			amount.type(reader.editText(abs(memory.amount), style: workspace.numberStyle))
			isDeposit = memory.amount > 0
			filled.amount = amount.text
		}
		remembered = true
	}

	public var choseTransfer: Bool {
		payees.first { $0.id == payeeID }?.transferAccountId != nil
	}

	/// The two ends when the payee is another account. Money leaves `from`.
	var transferEnds: (from: String, to: String)? {
		guard let other = payees.first(where: { $0.id == payeeID })?.transferAccountId else { return nil }
		return isDeposit ? (other, accountID) : (accountID, other)
	}

	public var transferKey: String { "\(payeeID ?? "")|\(isDeposit)|\(accountID)" }

	/// The view calls this whenever `transferKey` changes.
	public func refreshTransfer() async {
		guard workspace.canPlanTransfers, let ends = transferEnds else {
			transferAsks = false
			return
		}
		let key = transferKey
		func isOvertaken() -> Bool { Task.isCancelled || transferKey != key }
		let category = isNew ? nil : editing?.categoryId
		let isTransfer = editing?.transferAccountId != nil
		let asked = await workspace.report { try await $0.transferQuestion(from: ends.from, to: ends.to, categoryID: category, isTransfer: isTransfer) }
		guard !isOvertaken() else { return }
		guard let question = asked else {
			transferAsks = false
			transferRead = nil
			return
		}
		// A saved row's envelope is on the budget's side, so the other side can't change it here.
		transferAsks = question.map { isNew || $0.outsideAccountId != accountID } ?? false
		guard transferAsks, let question else {
			transferRead = key
			return
		}
		await transferPurpose.load(envelopes: envelopes)
		guard transferPurpose.isLoaded, !isOvertaken() else { return }
		transferPurpose.ask(question)
		transferRead = key
		guard !question.incoming, transferPurpose.answer == nil else { return }
		// Only where it goes is read here, which doesn't depend on the amount; the core refuses zero.
		let preview = await workspace.report { try await $0.transferPreview(from: ends.from, to: ends.to, amount: 1) }
		if preview?.toLoan == true, !isOvertaken(), transferPurpose.answer == nil { transferPurpose.answer = .debt }
	}

	/// Whether the core has said if these two accounts need an answer. One that couldn't be read is asked for again.
	private func knowsTransfer() async -> Bool {
		guard choseTransfer, !isSplit, workspace.canPlanTransfers else { return true }
		while transferRead != transferKey {
			let key = transferKey
			await refreshTransfer()
			if transferRead != key, transferKey == key { return false }
		}
		return true
	}

	/// The transfer's answer goes on the row, instead of the envelope the row had.
	private var savesAnswer: Bool { transferAsks && choseTransfer && !isSplit }

	/// Written from the on-budget side, so the envelope lands on it (CLS-1, primary leg).
	private func askedTransfer(magnitude: Int64) -> Command? {
		guard let ends = transferEnds else { return nil }
		guard transferPurpose.isAnswered else {
			problem = transferPurpose.incoming ? BillWords.chooseEnvelope : "Choose what this money is for."
			return nil
		}
		let incoming = transferPurpose.incoming
		let (own, other) = incoming ? (ends.to, ends.from) : (ends.from, ends.to)
		guard let payee = payees.first(where: { $0.transferAccountId == other }) else {
			problem = MoveMoneyModel.missingPayee(accounts.first { $0.id == other }?.name)
			return nil
		}
		let typed = notes.trimmingCharacters(in: .whitespaces)
		let draft = TransactionDraft(
			id: isNew ? newID : nil, accountId: own, date: Self.civilDate(date), amount: incoming ? magnitude : -magnitude,
			payeeId: payee.id, payeeName: nil, categoryId: nil, notes: typed.isEmpty ? nil : typed, cleared: cleared, splits: []
		)
		return transferPurpose.command(saving: draft, editing: editing?.id)
	}

	public func unlock() async {
		guard let editing, isLocked else { return }
		if await workspace.perform(.unlockReconciled(transactionId: editing.id)) { isLocked = false }
	}

	public func addSplitLine() {
		if splits.isEmpty {
			let first = SplitLineEditor(lineID: nil, amount: 0, categoryID: categoryID, notes: "", style: workspace.numberStyle, reader: reader)
			first.amount.type(amount.text)
			splits.append(first)
		}
		splits.append(SplitLineEditor(lineID: nil, amount: 0, categoryID: nil, notes: "", style: workspace.numberStyle, reader: reader))
	}

	/// The accounts a line can move money to or from.
	public var lineAccounts: [PayeeDetail] {
		SplitTarget.accounts(payees: payees, accounts: accounts, besides: accountID)
	}

	public func isOutsideBudget(_ payeeID: String) -> Bool {
		let account = payees.first { $0.id == payeeID }?.transferAccountId
		return accounts.contains { $0.id == account && $0.offBudget }
	}

	/// An account outside the budget opens on the envelope the core suggests (LN-17).
	public func choose(_ target: SplitTarget, for line: SplitLineEditor) async {
		switch target {
		case .envelope(let id):
			if line.isTransfer { line.payeeID = nil }
			line.isTransfer = false
			line.categoryID = id
		case .account(let payee):
			line.payeeID = payee
			line.isTransfer = true
			line.categoryID = nil
			guard let other = payees.first(where: { $0.id == payee })?.transferAccountId else { return }
			line.awaiting = LineEnds(own: accountID, other: other, receives: isDeposit)
			await suggestEnvelope(for: line)
		}
	}

	/// False when the core couldn't say, which leaves the line waiting.
	@discardableResult
	private func suggestEnvelope(for line: SplitLineEditor) async -> Bool {
		while let ends = line.awaiting {
			let found = await workspace.suggestedEnvelope(ends)
			// Another account was chosen meanwhile, which is asked about instead.
			guard line.awaiting == ends else { continue }
			guard let found else { return false }
			line.categoryID = found.id
			line.filledCategoryID = found.id
		}
		return true
	}

	public func removeSplitLine(_ line: SplitLineEditor) {
		splits.removeAll { $0.id == line.id }
	}

	/// The view reads whether it counts interest twice whenever this changes.
	public var draftKey: [AnyHashable] {
		[
			payeeID, payeeText, amount.text, isDeposit, categoryID, accountID, Self.civilDate(date), notes, transferAsks,
			splits.map { [$0.payeeID, $0.amount.text, $0.categoryID, $0.notes] as [AnyHashable] }
		]
	}

	public func refreshCounted() async {
		await newestRead { await self.readCounted(isOvertaken: $0) }
	}

	private func readCounted(isOvertaken: () -> Bool) async {
		let key = draftKey, id = editing?.id
		let draft = await peekDraft()
		var counted: InterestCountedElsewhere?
		if let draft, case .success(let found)? = await workspace.attempt({ try await $0.interestCountedElsewhere(draft, editing: id) }) { counted = found }
		guard !isOvertaken(), key == draftKey else { return }
		countedElsewhere = counted
	}

	public var linesToRead: LinesToRead {
		let own = LinesToRead(warnings: ["counted": countedElsewhere.map(interestWords.counted)], notes: filledRows)
		return savesAnswer ? own.with(transferPurpose.linesToRead) : own
	}

	private var filledRows: [String: LinesToRead.Note?] {
		var notes: [String: LinesToRead.Note?] = [
			"account": accountID == filled.accountID ? .filled(accountID, WalletFormWords.account, accounts.first { $0.id == accountID }?.name) : nil,
			"amount": amount.text == filled.amount ? .filled([amount.text, isDeposit] as [AnyHashable], WalletFormWords.amount, amount.text) : nil
		]
		if isSplit {
			for line in splits where line.categoryID == line.filledCategoryID { notes["line.\(line.id)"] = envelopeNote(line.categoryID) }
		} else if !choseTransfer, categoryID == filled.categoryID {
			notes["envelope"] = envelopeNote(categoryID)
		}
		return notes
	}

	private func envelopeNote(_ id: String?) -> LinesToRead.Note? {
		.filled(id, WalletFormWords.envelope, id.flatMap { id in envelopes.lazy.flatMap(\.envelopes).first { $0.id == id }?.name })
	}

	/// The row as it stands, or `nil` while an amount can't be read.
	private func peekDraft() async -> TransactionDraft? {
		guard !savesAnswer, let magnitude = await amount.peek() else { return nil }
		var amounts: [Int64] = []
		for line in splits {
			guard let value = await line.amount.peek() else { return nil }
			amounts.append(value)
		}
		return draft(magnitude: magnitude, lines: amounts)
	}

	private func draft(magnitude: Int64, lines amounts: [Int64]) -> TransactionDraft {
		let sign: Int64 = isDeposit ? 1 : -1
		let lines = zip(splits, amounts).map { line, amount in
			SplitLineDraft(id: line.lineID, amount: sign * amount, payeeId: line.payeeID, payeeName: nil, categoryId: line.categoryID, notes: line.notes.isEmpty ? nil : line.notes)
		}
		let typed = payeeText.trimmingCharacters(in: .whitespaces)
		return TransactionDraft(
			id: isNew ? newID : nil,
			accountId: accountID,
			date: Self.civilDate(date),
			amount: sign * magnitude,
			payeeId: payeeID,
			payeeName: payeeID == nil && !typed.isEmpty ? typed : nil,
			categoryId: lines.isEmpty && !choseTransfer ? categoryID : nil,
			notes: notes.isEmpty ? nil : notes,
			cleared: cleared,
			splits: lines
		)
	}

	/// `read` is what was on screen when they pressed Save.
	@discardableResult
	public func save(having read: LinesToRead) async -> Bool {
		guard !isSaving, !isSaved else { return false }
		isSaving = true
		isSaved = await write(having: read)
		isSaving = false
		return isSaved
	}

	private func write(having read: LinesToRead) async -> Bool {
		problem = nil
		let ready = await workspace.checked({ await saving() }) {
			// The accounts can ask something else once the budget has changed.
			transferRead = nil
			guard await knowsTransfer() else { return }
			await transferPurpose.refreshChoices()
			await refreshCounted()
		}
		// One that couldn't be read has said so.
		guard let command = ready, await knowsTransfer(), !linesToRead.hasNew(since: read) else { return false }
		let (account, isPlain, isSplit) = (accountID, !savesAnswer, isSplit)
		let done = await workspace.perform(command)
		if done, isPlain { workspace.noteUsed(account: account) }
		if done, isPlain, isNew, isSplit { await workspace.offerWithholding(forAddedTransaction: newID) }
		return done
	}

	/// The row as it's saved, or `nil` with `problem` set when an amount or an answer is missing.
	private func saving() async -> Command? {
		guard let magnitude = await amount.commit() else {
			problem = amount.problem
			return nil
		}
		guard await knowsTransfer() else { return nil }
		if savesAnswer { return askedTransfer(magnitude: magnitude) }
		var amounts: [Int64] = []
		for line in splits {
			guard let value = await line.amount.commit() else {
				problem = line.amount.problem
				return nil
			}
			guard await suggestEnvelope(for: line) else { return nil }
			amounts.append(value)
		}
		let draft = draft(magnitude: magnitude, lines: amounts)
		return editing.map { .editTransaction(transactionId: $0.id, transaction: draft) } ?? .addTransaction(transaction: draft)
	}

	nonisolated static func date(_ text: String) -> Date? {
		CivilDate.date(text)
	}

	public nonisolated static func civilDate(_ date: Date) -> String {
		CivilDate.text(date)
	}
}
