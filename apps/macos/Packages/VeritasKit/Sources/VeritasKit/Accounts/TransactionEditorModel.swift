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
	public var categoryID: String?
	public var notes: String
	/// A line with its own payee keeps it, so a loan payment's principal stays a transfer.
	public let payeeID: String?
	/// The account a transfer line moves money to or from.
	public let transferName: String?

	init(lineID: String?, amount: Int64, categoryID: String?, notes: String, payeeID: String? = nil, transferName: String? = nil, style: NumberStyle, reader: any AmountReader) {
		id = lineID ?? UUID().uuidString
		self.lineID = lineID
		self.payeeID = payeeID
		self.transferName = transferName
		self.amount = AmountFieldModel(amount: amount, style: style, reader: reader)
		self.categoryID = categoryID
		self.notes = notes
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
	/// Filled from the payee's last transaction.
	public private(set) var remembered = false
	/// A reconciled row keeps its cleared mark until it's unlocked, as in Actual.
	public private(set) var isLocked: Bool
	/// R-XFER-4: a new transfer leaving the budget says what it's for.
	public let transferPurpose: TransferPurposeModel
	public private(set) var transferAsks = false

	@ObservationIgnored let workspace: WorkspaceModel
	/// The `#tag` list under the notes field.
	public let tags: TagCompletionModel
	@ObservationIgnored let reader: any AmountReader
	@ObservationIgnored private var amountTouched = false

	/// `accountID` is `nil` where no one account is on screen: a new row then
	/// starts on the last account used, or the first on-budget one.
	public init(workspace: WorkspaceModel, accountID: String?, editing: RegisterRow? = nil, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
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
					lineID: line.id, amount: abs(line.amount), categoryID: line.categoryId, notes: line.notes ?? "",
					payeeID: line.payeeId == editing.payeeId ? nil : line.payeeId,
					transferName: line.transferAccountId == nil ? nil : line.payeeName,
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
		if categoryID == nil { categoryID = memory.categoryId }
		if !amountTouched, amount.text == reader.editText(0, style: workspace.numberStyle) {
			amount.type(reader.editText(abs(memory.amount), style: workspace.numberStyle))
			isDeposit = memory.amount > 0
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
		guard isNew, workspace.canPlanTransfers, let ends = transferEnds else {
			transferAsks = false
			return
		}
		// Only the purpose is read here, which doesn't depend on the amount; the core refuses zero.
		let preview = await workspace.report { try await $0.transferPreview(from: ends.from, to: ends.to, amount: 1) }
		transferAsks = preview?.purpose == .ask
		guard transferAsks else { return }
		await transferPurpose.load(envelopes: envelopes)
		if preview?.toLoan == true, transferPurpose.answer == nil { transferPurpose.answer = .debt }
	}

	/// Written from the side the money leaves, which is the on-budget side
	/// when Veritas asks, so the envelope lands on it (CLS-1, primary leg).
	private func saveAskedTransfer(magnitude: Int64) async -> Bool {
		guard transferPurpose.isAnswered else {
			problem = "Choose what this money is for."
			return false
		}
		guard let ends = transferEnds, let payee = payees.first(where: { $0.transferAccountId == ends.to }) else { return false }
		let typed = notes.trimmingCharacters(in: .whitespaces)
		let draft = TransactionDraft(
			id: UUID().uuidString.lowercased(), accountId: ends.from, date: Self.civilDate(date), amount: -magnitude,
			payeeId: payee.id, payeeName: nil, categoryId: nil, notes: typed.isEmpty ? nil : typed, cleared: cleared, splits: []
		)
		problem = nil
		return await workspace.perform(transferPurpose.command(saving: draft, editing: nil))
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

	public func removeSplitLine(_ line: SplitLineEditor) {
		splits.removeAll { $0.id == line.id }
	}

	@discardableResult
	public func save() async -> Bool {
		guard let magnitude = await amount.commit() else {
			problem = amount.problem
			return false
		}
		if isNew, transferAsks, choseTransfer { return await saveAskedTransfer(magnitude: magnitude) }
		let sign: Int64 = isDeposit ? 1 : -1
		var lines: [SplitLineDraft] = []
		for line in splits {
			guard let value = await line.amount.commit() else {
				problem = line.amount.problem
				return false
			}
			lines.append(SplitLineDraft(id: line.lineID, amount: sign * value, payeeId: line.payeeID, payeeName: nil, categoryId: line.categoryID, notes: line.notes.isEmpty ? nil : line.notes))
		}
		let typed = payeeText.trimmingCharacters(in: .whitespaces)
		let draft = TransactionDraft(
			id: isNew ? UUID().uuidString.lowercased() : nil,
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
		let command: Command = if let editing {
			.editTransaction(transactionId: editing.id, transaction: draft)
		} else {
			.addTransaction(transaction: draft)
		}
		problem = nil
		let done = await workspace.perform(command)
		if done { workspace.noteUsed(account: accountID) }
		if done, isNew, !lines.isEmpty, let id = draft.id { await workspace.offerWithholding(forAddedTransaction: id) }
		return done
	}

	nonisolated static func date(_ text: String) -> Date? {
		CivilDate.date(text)
	}

	public nonisolated static func civilDate(_ date: Date) -> String {
		CivilDate.text(date)
	}
}
