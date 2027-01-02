import Foundation
import Observation
import VeritasCore

/// Move money (R-XFER-1, design/mockups/move-money.html): one paired
/// transfer, both balances before and after, R-XFER-4's question when the
/// money leaves the budget, and the principal/interest split when it pays a
/// loan (R-DEBT-2). Editing a transfer opens the same sheet, since either
/// side edits the pair (R-XFER-3).
@MainActor
@Observable
public final class MoveMoneyModel: Identifiable {
	public struct PreviewKey: Hashable {
		let from: String
		let to: String?
		let amount: String
		let interest: String
		let escrow: String
		let fees: String
		let date: Date
	}

	public let id = UUID()
	public let editing: RegisterRow?
	public var fromID: String
	public var toID: String?
	public let amount: AmountFieldModel
	public let interest: AmountFieldModel
	public var interestCategoryID: String?
	public var principalCategoryID: String?
	/// DEBT-2's other parts, behind a disclosure.
	public let escrow: AmountFieldModel
	public let fees: AmountFieldModel
	public var escrowCategoryID: String?
	public var feesCategoryID: String?
	public var showsEscrowAndFees = false
	public var date: Date
	public var notes: String
	public let purpose: TransferPurposeModel
	public private(set) var accounts: [AccountDetail] = []
	public private(set) var envelopes: [EnvelopeGroup] = []
	public private(set) var preview: TransferPreview?
	/// False until an amount is typed: the preview then only says what kind of move it is.
	/// False for a saved move too, which the balances already count.
	public private(set) var showsAfter = false
	public private(set) var loan: LoanPaymentPreview?
	/// The interest the last preview read. A 0 interest writes no interest line, so it needs no category.
	public private(set) var previewedInterest: Int64 = 0
	private var previewedEscrow: Int64 = 0
	private var previewedFees: Int64 = 0
	/// The budget's `changeCount` when the loan's figures were read.
	private var previewedAt = 0
	@ObservationIgnored private let newestRead: NewestRead
	public private(set) var problem: String?
	@ObservationIgnored private var isSaving = false
	@ObservationIgnored private var isSaved = false
	/// One id for however many times it's saved, so the core refuses to write the move twice.
	@ObservationIgnored private let newID = UUID().uuidString.lowercased()

	@ObservationIgnored let workspace: WorkspaceModel
	/// The `#tag` list under the notes field.
	public let tags: TagCompletionModel
	@ObservationIgnored private let reader: any AmountReader
	@ObservationIgnored private var payees: [PayeeDetail] = []
	@ObservationIgnored private var amountTouched = false
	@ObservationIgnored private var defaultsFor: String?
	/// The leg written on save: the one leaving `from`, when it exists.
	@ObservationIgnored private var leg: RegisterRow?
	/// The leg arriving in `to`, when it exists.
	@ObservationIgnored private var arriving: RegisterRow?
	/// The other side of the transfer being edited couldn't be read, so there's no telling it from one that has a single side.
	private var isMissingSide = false
	/// The accounts of the transfer being edited, as recorded.
	@ObservationIgnored private let recorded: (from: String, to: String?)
	private var hasLoaded = false
	public var loanSides = LoanSideAnswers()
	/// A recorded payment whose interest is being taken back out of its principal (INT-4.1d).
	public let splitting: LoanWholePayment?
	/// The interest we filled in, for as long as the person leaves it alone.
	private var filledInterest: String?
	private var filledAmount: String?
	private var filledEscrow: String?
	private var filledEnvelopes: LoanPaymentDefaults?

	public init(workspace: WorkspaceModel, fromID: String, editing: RegisterRow? = nil, splitting: LoanWholePayment? = nil, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		self.splitting = splitting
		tags = TagCompletionModel(workspace: workspace)
		self.reader = reader
		self.editing = editing
		let outflow = (editing?.amount ?? -1) < 0
		if let editing, let other = editing.transferAccountId {
			recorded = outflow ? (editing.accountId, other) : (other, editing.accountId)
		} else {
			recorded = (fromID, nil)
		}
		self.fromID = recorded.from
		toID = recorded.to
		amount = AmountFieldModel(amount: abs(editing?.amount ?? 0), style: workspace.numberStyle, reader: reader)
		interest = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		escrow = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		fees = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		date = editing.flatMap { TransactionEditorModel.date($0.date) } ?? AppClock.shared.now
		notes = editing?.notes ?? ""
		purpose = TransferPurposeModel(workspace: workspace, categoryID: editing?.categoryId)
		amountTouched = editing != nil
		leg = outflow ? editing : nil
		arriving = outflow ? nil : editing
	}

	/// A payment on a credit card, from the sidebar's first account that holds money and isn't a gift or transit card.
	public convenience init(workspace: WorkspaceModel, paying cardAccountID: String, reader: any AmountReader = CoreAmountReader()) {
		let held = workspace.overview?.accountGroups.filter { !$0.isLiability }.flatMap(\.accounts) ?? []
		let paying = held.first { !$0.isInactive && workspace.cards.card(forAccount: $0.id) == nil }
		self.init(workspace: workspace, fromID: paying?.id ?? cardAccountID, reader: reader)
		toID = cardAccountID
	}

	public var isNew: Bool { editing == nil }
	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var words: InterestWords { InterestWords(workspace) }
	public var canPlan: Bool { workspace.canPlanTransfers }
	public var previewKey: PreviewKey {
		PreviewKey(from: fromID, to: toID, amount: amount.text, interest: interest.text, escrow: escrow.text, fees: fees.text, date: date)
	}

	public var isLoanPayment: Bool { preview?.toLoan == true }
	/// Whether it's divided into interest and principal: a new payment, or a recorded one being split.
	public var dividesPayment: Bool { isNew || splitting != nil }
	/// The interest field still holds our figure, so it says "about".
	public var interestIsEstimate: Bool { loan?.due?.interest != nil && !interest.text.isEmpty && interest.text == filledInterest }
	/// Some of the interest typed was already added to the balance. The answer is the footer (design/layouts.md §23).
	public var countedTwice: LoanInterestTwice? {
		guard isLoanPayment, dividesPayment, previewedInterest > 0 else { return nil }
		return loan?.due?.countedTwice
	}
	/// What of it is new, for "Use 32.33".
	public var interestToUse: Int64? { countedTwice?.newInterest }

	public var linesToRead: LinesToRead {
		let own = LinesToRead(warnings: ["countedTwice": countedTwice.map { words.countedTwice($0, of: previewedInterest) }], notes: [
			"loan": dividesPayment ? loan?.problem.map { .init($0, says: loanProblem($0)) } : nil
		]).with(LinesToRead(notes: isLoanPayment && dividesPayment ? filledParts : [:]))
		var all = asksPurpose ? own.with(purpose.linesToRead) : own
		(all.form, all.readAt, all.missing) = (form, previewedAt, missing)
		return all
	}

	/// The first thing the person still has to give, or change, before it can be saved.
	private var missing: LinesToRead.Missing? {
		guard workspace.readOnly == nil, hasLoaded, !isMissingSide else { return nil }
		if let account = missingAccount { return account }
		guard !canPlan || isPreviewed else { return nil }
		if asksPurpose { return keepsNoEnvelope ? nil : purpose.linesToRead.missing }
		guard isLoanPayment, dividesPayment, let loan, defaultsFor == toID else { return nil }
		if case .paymentTooSmall? = loan.problem, let problem = loan.problem { return .init(loanProblem(problem), isShown: true) }
		let parts = partsWithoutEnvelope(interest: previewedInterest, escrow: previewedEscrow, fees: previewedFees)
		if !parts.isEmpty { return .init(BillWords.chooseEnvelopes(for: parts)) }
		return loan.asks.flatMap { loanSides[$0] == nil ? .init(BillWords.chooseTransaction(in: $0.loanName)) : nil }
	}

	private var missingAccount: LinesToRead.Missing? {
		guard let toID else { return accounts.isEmpty ? nil : .init("Choose an account to move the money to.") }
		return toID == fromID ? .init("Choose a different account to move the money to.") : nil
	}

	/// What the person typed or picked. What we filled in is among the lines instead, because we can change it.
	private var form: [AnyHashable?] { formWithoutInterest + [typed(interest, over: filledInterest)] }

	private var formWithoutInterest: [AnyHashable?] {
		let filled = filledEnvelopes
		return [
			fromID, toID, date, notes, loanSides, fees.text, typed(amount, over: filledAmount), typed(escrow, over: filledEscrow),
			picked(interestCategoryID, over: filled?.interestCategoryId), picked(principalCategoryID, over: filled?.principalCategoryId),
			picked(escrowCategoryID, over: filled?.escrowCategoryId), picked(feesCategoryID, over: nil)
		] + purpose.edits
	}

	private func typed(_ field: AmountFieldModel, over filled: String?) -> String? {
		(filled.map { $0 == field.text } ?? field.isUntouched) ? nil : field.text
	}

	private func picked(_ id: String?, over filled: String?) -> String? { id == filled ? nil : id ?? "" }

	/// The rest of what a loan payment was filled in with. Principal is ours too: it's what the other parts leave.
	private var filledParts: [String: LinesToRead.Note?] {
		let envelopes = [
			(BillWords.principal, principalCategoryID), (BillWords.part(.interest), interestCategoryID), (BillWords.part(.escrow), escrowCategoryID), (BillWords.part(.fees), feesCategoryID)
		].map { row, id in ("envelope.\(row)", LinesToRead.Note.filled(id, row, id.flatMap(envelopeName))) }
		return Dictionary(uniqueKeysWithValues: envelopes).merging([
			"amount": amount.text == filledAmount ? .filled(filledAmount, WalletFormWords.amount, amount.text) : nil,
			"interest": filledInterestNote,
			"escrow": escrow.text == filledEscrow ? .filled(filledEscrow, BillWords.part(.escrow), escrow.text) : nil,
			"principal": .filled(loan?.principal, BillWords.principal, loan.map { format.amount($0.principal) }, isLeftOver: true)
		]) { $1 }
	}

	private var filledInterestNote: LinesToRead.Note? {
		guard !interest.text.isEmpty, interest.text == filledInterest else { return nil }
		return interestIsEstimate ? filled(interest.text) : .filled(interest.text, InterestWords.interest, interest.text)
	}

	/// Our figure for the interest, which another date or balance changes.
	private func filled(_ text: String) -> LinesToRead.Note { .init(text, says: "\(InterestWords.interest) \(words.about(previewedInterest))") }

	public func loanProblem(_ problem: LoanPaymentProblem) -> String {
		switch problem {
		case .paymentTooSmall(let shortBy): Self.shortText(shortBy, format: format)
		case .paysOff(let credit): "This pays off the loan and leaves a credit of \(format.currency(credit))."
		}
	}

	/// DEBT-2.2: `shortBy` is interest + escrow + fees − total. Rounded up while fractions are hidden (#74), so a shortfall never reads as 0.
	public nonisolated static func shortText(_ shortBy: Int64, format: MoneyFormat) -> String {
		"This payment is \(format.currencyMagnitudeRoundedUp(shortBy)) less than its interest, escrow and fees."
	}

	/// Records only the interest that wasn't added yet.
	public func saveUsingOurInterest(having read: LinesToRead) async -> Bool {
		guard let ours = interestToUse, !linesToRead.hasNew(since: read) else { return false }
		guard canUseOurInterest else {
			if missing != nil { linesToRead.stops(read) }
			return false
		}
		let used = reader.editText(ours, style: workspace.numberStyle)
		interest.type(used)
		let others = formWithoutInterest
		await refreshPreview()
		// The button named this amount, and principal follows from it. Ours for another date hasn't been read.
		var following = read.with(LinesToRead(notes: ["interest": filled(used), "principal": filledParts["principal"] ?? nil]))
		// Ours can be filled in again as it's read. Anything else that's different by now is an edit.
		let isOurs = interest.text == used || interest.text == filledInterest
		following.form = isOurs && formWithoutInterest == others ? form : others
		read.press?.follow(following)
		// The date or amount changed since, so there's a new warning to read.
		guard countedTwice == nil else {
			linesToRead.stops(following)
			return false
		}
		return await save(having: following)
	}

	/// A new loan payment is divided instead. One already recorded is a single transfer, filed like any other.
	public var asksPurpose: Bool { preview?.question != nil && !(isLoanPayment && dividesPayment) }

	/// A recorded move with no envelope keeps none until the person answers, or changes where the money went.
	private var keepsNoEnvelope: Bool {
		!isNew && !isMoved && purpose.answer == nil && preview?.question.map { savedEnvelope($0) == nil } == true
	}

	private var isMoved: Bool { fromID != recorded.from || toID != recorded.to }

	/// What the budget's side is filed under.
	private func savedEnvelope(_ question: TransferQuestion) -> String? {
		(question.incoming ? arriving : leg)?.categoryId
	}

	public func envelopeName(_ id: String) -> String? {
		envelopes.lazy.flatMap(\.envelopes).first { $0.id == id }?.name
	}

	public func account(_ id: String?) -> AccountDetail? {
		accounts.first { $0.id == id }
	}

	public var canSave: Bool { canSave(interest: previewedInterest) }
	public var canUseOurInterest: Bool { interestToUse.map(canSave(interest:)) ?? false }

	private func canSave(interest: Int64) -> Bool {
		guard let toID, toID != fromID, workspace.readOnly == nil, !isMissingSide else { return false }
		// The core says whether this move asks anything, so there's no saving until it has.
		if canPlan, !isPreviewed { return false }
		if asksPurpose, !purpose.isAnswered, !keepsNoEnvelope { return false }
		if isLoanPayment, dividesPayment {
			guard let loan, defaultsFor == toID else { return false }
			if case .paymentTooSmall? = loan.problem { return false }
			if let question = loan.asks, loanSides[question] == nil { return false }
			if !partsWithoutEnvelope(interest: interest, escrow: previewedEscrow, fees: previewedFees).isEmpty { return false }
		}
		return true
	}

	/// In the order the rows are in. Principal always needs one.
	private func partsWithoutEnvelope(interest: Int64, escrow: Int64, fees: Int64) -> [LoanPaymentPart?] {
		let parts: [(LoanPaymentPart?, Bool, String?)] = [
			(.interest, interest != 0, interestCategoryID), (nil, true, principalCategoryID), (.escrow, escrow != 0, escrowCategoryID), (.fees, fees != 0, feesCategoryID)
		]
		return parts.filter { $1 && $2 == nil }.map(\.0)
	}

	private var isPreviewed: Bool { preview?.from.accountId == fromID && preview?.to.accountId == toID }

	public func load() async {
		accounts = (await workspace.report { try await $0.accounts() })?.accounts.filter { !$0.closed || $0.id == editing?.accountId } ?? []
		payees = await workspace.report { try await $0.payees() } ?? []
		let month = Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		envelopes = await workspace.budgetMonth(month)?.groups.filter { !$0.hidden } ?? []
		if let editing, editing.amount > 0, let counterpart = editing.counterpartId {
			leg = await otherSide(counterpart)
		}
		if let editing, editing.amount < 0, let counterpart = editing.counterpartId {
			arriving = await otherSide(counterpart)
		}
		if canPlan { await purpose.load(envelopes: envelopes) }
		await startFromLoan()
		hasLoaded = true
		if !isNew { await refreshPreview() }
	}

	/// One that's gone leaves a transfer with a single side. One that couldn't be read says nothing.
	private func otherSide(_ id: String) async -> RegisterRow? {
		switch await workspace.attempt({ try await $0.registerRow(id) }) {
		case .success(let row)?: return row
		case .failure(FfiError.NotFound)?: return nil
		case .failure(let error)?: workspace.present(error, isRefresh: true)
		case nil: break
		}
		isMissingSide = true
		return nil
	}

	/// Opened on a loan's register, Move money pays the loan (R-DEBT-2).
	private func startFromLoan() async {
		guard isNew, canPlan, toID == nil else { return }
		let loanID = fromID
		guard await workspace.report({ try await $0.loanTerms(loanID) }) ?? nil != nil else { return }
		let defaults = await workspace.report { try await $0.loanPaymentDefaults(loanID, today: WorkspaceModel.today()) }
		toID = loanID
		fromID = defaults?.fromAccountId ?? accounts.first { !$0.offBudget }?.id ?? loanID
	}

	public func typeAmount(_ text: String) {
		amountTouched = true
		amount.type(text)
	}

	/// The core's figures for what's typed. The view calls this whenever `previewKey` changes.
	/// A read a later one has overtaken changes nothing, and one that failed leaves no answer behind.
	public func refreshPreview() async {
		await newestRead { await self.readPreview(isNewerRead: $0) }
	}

	private func readPreview(isNewerRead: () -> Bool) async {
		// What a saved transfer opens on comes from its other side, which `load()` reads and then asks about.
		guard isNew || hasLoaded else { return }
		guard canPlan, let toID, toID != fromID else {
			preview = nil
			loan = nil
			return
		}
		let fromID = fromID, day = TransactionEditorModel.civilDate(date), change = workspace.changeCount
		func isOvertaken() -> Bool { isNewerRead() || self.fromID != fromID || self.toID != toID }
		if hasLoaded, !purpose.isLoaded { await purpose.load(envelopes: envelopes) }
		let moved = max(await amount.peek() ?? 0, 0)
		// The core refuses a zero move, so an empty amount asks about one cent
		// to learn the purpose and whether it pays a loan, and hides After.
		let shown = await workspace.report { try await $0.transferPreview(from: fromID, to: toID, amount: max(moved, 1)) }
		var opening = shown?.question
		var isRead = shown != nil
		let category = shown?.question.flatMap(savedEnvelope)
		if !isNew, isMoved || category != nil, let question = shown?.question {
			let asked = await workspace.report { try await $0.transferQuestion(from: fromID, to: toID, categoryID: category, isTransfer: true) }
			isRead = asked != nil
			opening = (asked ?? nil) ?? question
		}
		guard !isOvertaken() else { return }
		preview = isRead ? shown : nil
		showsAfter = isNew && moved > 0
		if isRead, let opening {
			if let category { purpose.open(on: category) }
			if isNew || isMoved || category != nil { purpose.ask(opening) } else { purpose.askUnanswered(opening) }
		}
		guard isLoanPayment else {
			loan = nil
			return
		}
		if defaultsFor != toID {
			guard await fill(from: toID, isOvertaken: isOvertaken) else {
				if !isOvertaken() { loan = nil }
				return
			}
			defaultsFor = toID
		}
		let total = max(await amount.peek() ?? 0, 0)
		var interestPart = max(await interest.peek() ?? 0, 0)
		let escrowPart = max(await escrow.peek() ?? 0, 0)
		let feesPart = max(await fees.peek() ?? 0, 0)
		let payment = loanPayment(from: fromID, to: toID, date: day, total: total, interest: interestPart, escrow: escrowPart, fees: feesPart, notes: nil)
		var split = await workspace.report { try await $0.loanPaymentPreview(payment) }
		guard !isOvertaken() else { return }
		if let due = split?.due, dividesPayment, filledInterest.map({ $0 == interest.text }) ?? interest.isUntouched {
			let ours = due.interest.map { reader.editText($0, style: workspace.numberStyle) } ?? ""
			filledInterest = ours
			if interest.text != ours {
				interest.type(ours)
				interestPart = due.interest ?? 0
				let filled = loanPayment(from: fromID, to: toID, date: day, total: total, interest: interestPart, escrow: escrowPart, fees: feesPart, notes: nil)
				split = await workspace.report { try await $0.loanPaymentPreview(filled) }
				guard !isOvertaken() else { return }
			}
		}
		(previewedInterest, previewedEscrow, previewedFees) = (interestPart, escrowPart, feesPart)
		(loan, previewedAt) = (split, change)
	}

	/// The payment as it stands. The core reads an interest envelope only for interest above 0.
	private func loanPayment(from: String, to loanID: String, date: String, total: Int64, interest: Int64, escrow: Int64, fees: Int64, notes: String?) -> LoanPaymentDraft {
		LoanPaymentDraft(
			id: splitting == nil ? newID : leg?.id ?? newID, fromAccountId: from, loanAccountId: loanID, date: date, total: total,
			interest: interest, escrow: escrow, fees: fees, principalCategoryId: principalCategoryID ?? "", interestCategoryId: interestCategoryID ?? "",
			escrowCategoryId: escrowCategoryID, feesCategoryId: feesCategoryID, notes: notes, cleared: splitting != nil && leg?.cleared == true,
			sides: loanSides.all
		)
	}

	/// DEBT-3: the last payment's figures, where nothing was typed yet.
	private func fill(from loanID: String, isOvertaken: () -> Bool) async -> Bool {
		guard dividesPayment else { return true }
		guard let defaults = await workspace.report({ try await $0.loanPaymentDefaults(loanID, today: WorkspaceModel.today()) }), !isOvertaken() else { return false }
		let style = workspace.numberStyle
		if !amountTouched, let total = defaults.total {
			amount.type(reader.editText(total, style: style))
			filledAmount = amount.text
		}
		if let part = defaults.interest {
			interest.type(reader.editText(part, style: style))
			filledInterest = interest.text
		}
		if let part = defaults.escrow, part != 0, splitting == nil {
			escrow.type(reader.editText(part, style: style))
			filledEscrow = escrow.text
			showsEscrowAndFees = true
		}
		filledEnvelopes = defaults
		escrowCategoryID = escrowCategoryID ?? defaults.escrowCategoryId
		interestCategoryID = interestCategoryID ?? defaults.interestCategoryId
		principalCategoryID = principalCategoryID ?? defaults.principalCategoryId
		return true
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
		guard let toID, toID != fromID else {
			if missing != nil { linesToRead.stops(read) }
			return false
		}
		guard canSave || missing != nil || (canPlan && !isPreviewed) else { return false }
		if canPlan, !isPreviewed { await refreshPreview() }
		let ready = await workspace.checked({ await saving() }) {
			await refreshPreview()
			await purpose.refreshChoices()
		}
		guard let ready, !linesToRead.stops(read), canSave else { return false }
		switch ready {
		case .payment(let payment):
			var step = 0
			let news = await workspace.change(inline: { problem = $0 }, recorded: { step = $0 }) { try await $0.recordLoanPayment(payment) }
			guard let news else { return false }
			workspace.notePayoffs(news.paidOff)
			if let effect = news.interest { workspace.noteInterest(effect, step: step) }
			return true
		case .move(let command):
			return await workspace.perform(command)
		}
	}

	private enum Saving: Equatable {
		case payment(LoanPaymentDraft)
		case move(Command)
	}

	/// The move as it stands, or `nil` with `problem` set when it can't be read.
	private func saving() async -> Saving? {
		guard let moved = await amount.commit() else {
			problem = amount.problem
			return nil
		}
		guard moved > 0 else {
			problem = "Enter an amount to move."
			return nil
		}
		guard let toID else { return nil }
		let day = TransactionEditorModel.civilDate(date)
		let text = notes.trimmingCharacters(in: .whitespaces)
		let note = text.isEmpty ? nil : text
		if isLoanPayment, dividesPayment {
			var parts: [Int64] = []
			for field in [interest, escrow, fees] {
				// A blank part is 0, as the preview reads it; only the total is required.
				if field.text.trimmingCharacters(in: .whitespaces).isEmpty {
					parts.append(0)
					continue
				}
				guard let part = await field.commit() else {
					problem = field.problem
					return nil
				}
				parts.append(part)
			}
			return .payment(loanPayment(from: fromID, to: toID, date: day, total: moved, interest: parts[0], escrow: parts[1], fees: parts[2], notes: note))
		}
		// The budget's side takes the envelope, which is `to` for money coming in. A
		// one-sided transfer (edge case 4) is written from the side it has.
		let budgetSide = asksPurpose ? (purpose.incoming ? arriving : leg) : nil
		let ownSide = if let editing { budgetSide.map { $0.accountId == toID } ?? (leg == nil && editing.accountId == toID) } else { asksPurpose && purpose.incoming }
		let row = ownSide ? arriving : leg
		let account = ownSide ? toID : fromID
		let other = ownSide ? fromID : toID
		guard let payee = payees.first(where: { $0.transferAccountId == other }) else {
			problem = Self.missingPayee(self.account(other)?.name)
			return nil
		}
		let rowID = (row ?? editing)?.id
		let draft = TransactionDraft(
			id: rowID == nil ? newID : nil,
			accountId: account, date: day, amount: ownSide ? moved : -moved, payeeId: payee.id, payeeName: nil,
			categoryId: nil, notes: note, cleared: (row ?? editing)?.cleared ?? false, splits: []
		)
		let command: Command = if asksPurpose, !keepsNoEnvelope, ownSide == purpose.incoming {
			purpose.command(saving: draft, editing: rowID)
		} else if let rowID {
			.editTransaction(transactionId: rowID, transaction: draft)
		} else {
			.addTransaction(transaction: draft)
		}
		return .move(command)
	}

	static func missingPayee(_ account: String?) -> String {
		"We couldn't move money to \(account ?? "that account"), so nothing was saved. Reopen the budget and try again."
	}
}
