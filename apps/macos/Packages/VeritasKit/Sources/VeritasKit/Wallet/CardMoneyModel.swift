import Foundation
import Observation
import VeritasCore

/// What saving would write and move, in one sentence made from one of the core's answers.
public struct CardSentence: Equatable, Sendable {
	public var text: String?
	/// To Budget ends below 0 because of it (GC-2.2).
	public var warning: String?
	/// Why the save would be refused.
	public var refusal: String?
}

/// A card's money dialogs (design/layouts.md §22): a purchase or a ride, money put on it, and
/// a balance that's wrong. The core plans what each would do, and this puts it into words.
@MainActor
@Observable
public final class CardMoneyModel: Identifiable {
	public enum Action: Hashable, Sendable {
		case spend, load, updateBalance
	}

	/// Everything the sentence depends on, so the view asks again when one of them changes.
	public struct PreviewKey: Hashable {
		let amount: String
		let date: Date
		let categoryID: String?
		let payee: String
		let notes: String
		let rest: String?
		let source: [AnyHashable?]
		let change: Int
	}

	public let id = UUID()
	public let card: WalletCard
	public let action: Action
	public let amount: AmountFieldModel
	public var date = AppClock.shared.now
	public var categoryID: String?
	public var notes = ""
	public let payee = PayeeEntry()
	public let source: CardMoneySource
	/// The account that pays what the card can't.
	public var restAccountID: String?
	public private(set) var shortBy: Int64 = 0
	/// What the card says less what Veritas has, once the amount can be read.
	public private(set) var difference: Int64?
	public private(set) var envelopes: [EnvelopeGroup] = []
	public private(set) var incomeEnvelopes: [EnvelopeGroup] = []
	public private(set) var payingAccounts: [AccountDetail] = []
	/// The last answer, which stays until the next one.
	public private(set) var sentence: CardSentence?
	/// What `sentence` says that the rows above it don't: a row a rule moves, and budget that moves with it.
	private var decided: [AnyHashable: Int] = [:]
	/// What the payee brought, which is ours for as long as the person leaves it.
	private var filledCategoryID: String?
	private var filledAmount: String?
	private var answeredKey: PreviewKey?
	@ObservationIgnored private let newestRead: NewestRead
	/// Whether the core has answered for what the dialog says now.
	public var isAnswered: Bool { answeredKey == previewKey }
	public private(set) var problem: String?
	/// What another account pays, when that changed as Save was pressed. It isn't a refusal, so what saving does stays under it.
	public private(set) var restChanged: String?
	public private(set) var failure: LoadFailure?
	public private(set) var isSaving = false
	public private(set) var isLoaded = false

	@ObservationIgnored public let workspace: WorkspaceModel
	/// The `#tag` list under the notes field.
	public let tags: TagCompletionModel
	@ObservationIgnored private let reader: any AmountReader
	/// One id for the row however many times it's saved, so the core refuses to write it twice.
	@ObservationIgnored private let rowID = UUID().uuidString.lowercased()
	@ObservationIgnored private let restID = UUID().uuidString.lowercased()
	@ObservationIgnored private var names: [String: String] = [:]
	@ObservationIgnored private var accountNames: [String: String] = [:]
	@ObservationIgnored private var isSaved = false
	/// The amount when it was last read.
	private var typedAmount: Int64?

	public init(workspace: WorkspaceModel, card: WalletCard, action: Action, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		self.card = card
		self.action = action
		self.reader = reader
		tags = TagCompletionModel(workspace: workspace)
		source = CardMoneySource(card.kind == .transit ? .bought : nil, style: workspace.numberStyle, reader: reader)
		let held = card.account?.balance ?? 0
		amount = AmountFieldModel(amount: action == .updateBalance ? max(held, 0) : 0, style: workspace.numberStyle, reader: reader)
		let usual = card.envelopeWorks ? card.envelopeId : nil
		if action == .spend ? card.kind == .transit : action == .load && card.account == nil { categoryID = usual }
	}

	// MARK: What the dialog shows

	public var format: MoneyFormat { workspace.format }
	/// A transit card that counts as spent when it's loaded, so it has no balance.
	public var isCounted: Bool { card.account == nil }
	/// What Veritas has on the card now, so a change made elsewhere shows before it's saved over.
	public var balance: Int64 { (workspace.cards.card(card.id) ?? card).account?.balance ?? 0 }

	public var title: String {
		switch action {
		case .spend: card.kind == .transit ? WalletFormWords.recordRideTitle : WalletFormWords.recordPurchaseTitle
		case .load: card.kind == .transit ? WalletFormWords.reloadTitle : WalletFormWords.addMoneyTitle
		case .updateBalance: WalletFormWords.updateBalanceTitle
		}
	}

	public var asksBudgetSource: Bool { !isCounted && source.kind == .bought && card.envelopeId != nil && card.envelopeWorks && !source.isPaidByCardWithEnvelope(workspace.cards) }
	/// GC-4.6: the difference is filed in the card's envelope, or in one the person picks when it has none.
	public var asksEnvelope: Bool { card.envelopeId == nil || !card.envelopeWorks }
	/// GC-4.5: another account can pay the rest only when the card pays some of it.
	public private(set) var offersRest = false
	/// GC-4.5: said until another account pays the rest.
	public var shortText: String? { shortBy > 0 && (!offersRest || restAccountID == nil) ? WalletFormWords.short(format.amount(shortBy)) : nil }
	/// TR-3.3: more on the card than Veritas has is often money that was loaded onto it.
	public var mayBeALoad: Bool { (difference ?? 0) > 0 }

	public func envelopeName(_ id: String) -> String { names[id] ?? WalletWords.goneEnvelope }
	/// The card's own envelope, for a choice that means the same one.
	public var cardEnvelopeName: String { card.envelopeId.map(envelopeName) ?? WalletFormWords.none }

	public var canSave: Bool {
		guard workspace.readOnly == nil, !isSaving, isLoaded else { return false }
		return missing == nil && !isSameBalance
	}

	private var isSameBalance: Bool { action == .updateBalance && difference == 0 }

	/// Nothing has to come from anywhere until there's an amount.
	private var needsBudget: Bool { asksBudgetSource && (typedAmount ?? 0) > 0 }

	public var previewKey: PreviewKey {
		PreviewKey(
			amount: amount.text, date: date, categoryID: categoryID, payee: payee.text, notes: notes, rest: restAccountID,
			source: sourceKey, change: workspace.changeCount
		)
	}

	private var sourceKey: [AnyHashable?] {
		[source.kind, source.incomeEnvelopeID, source.paidFromID, source.fee.text, source.feeEnvelopeID, source.refundEnvelopeID, source.rewardsEnvelopeID, source.chosenBudget]
	}

	// MARK: Reading

	public func load() async {
		let id = card.id
		let today = WorkspaceModel.today()
		guard let month = Month(date: today) else { return }
		let read = await workspace.attempt { session in
			(try await session.cardChoices(), try await session.accounts(), try await session.cardLastPaidFrom(cardID: id), try await session.budgetMonth(month, today: today))
		}
		switch read {
		case .success(let (choices, list, last, budget)):
			failure = nil
			accountNames = Dictionary(list.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
			payingAccounts = list.accounts.filter { !$0.closed && !$0.offBudget && $0.id != card.account?.id }
			if source.paidFromID == nil, payingAccounts.contains(where: { $0.id == last }) { source.paidFromID = last }
			let pickable = Set(choices.envelopeIds)
			names = Dictionary(budget.groups.flatMap(\.envelopes).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
			envelopes = budget.groups.compactMap { $0.keeping { pickable.contains($0.id) } }
			incomeEnvelopes = budget.groups.filter(\.isIncome)
		case .failure(let error): failure = LoadFailure(error, loading: .options, after: failure)
		case nil: return
		}
		if action == .spend { await payee.load(from: workspace) }
		isLoaded = failure == nil
		await refreshPreview()
	}

	public func suggestIncome() { source.suggestIncome(from: incomeEnvelopes) }

	/// D38: a payee brings the envelope and amount it had last, only where nothing was picked or typed yet.
	public func choose(_ chosen: PayeeDetail) async {
		payee.choose(chosen)
		let id = chosen.id
		guard let memory = await workspace.report({ try await $0.payeeMemory(id) }) ?? nil, payee.chosen?.id == id else { return }
		if categoryID == nil, let last = memory.categoryId, envelopes.contains(where: { $0.envelopes.contains { $0.id == last } }) {
			categoryID = last
			filledCategoryID = last
		}
		if amount.isUntouched, memory.amount < 0 {
			amount.type(reader.editText(-memory.amount, style: workspace.numberStyle))
			filledAmount = amount.text
		}
	}

	/// Why it can't be saved. `amountRefusal` when that's the amount, which says so under its own field.
	public var refusal: String? { problem ?? sentence?.refusal }
	public var amountRefusal: String? { refusal == WalletFormWords.amountNeeded && !refusesFee ? refusal : nil }
	public var feeRefusal: String? { refusal == WalletFormWords.amountNeeded && refusesFee ? refusal : nil }
	private var refusesFee = false

	private static func hasRefusedFee(_ command: WalletCommand) -> Bool {
		guard case .addMoney(_, _, let load) = command else { return false }
		return load.hasRefusedFee
	}

	/// A newer question always wins, however late the older answer is.
	public func refreshPreview() async {
		guard isLoaded, !isSaving, !isSaved else { return }
		await readNow()
	}

	private func read(isOvertaken: () -> Bool) async {
		let key = previewKey
		(problem, restChanged) = (nil, nil)
		let typed = await amount.peek()
		let fee = source.kind == .bought && source.hasFee ? await source.fee.peek() : 0
		guard !isOvertaken() else { return }
		typedAmount = typed
		if action == .updateBalance {
			difference = typed.map { $0 - balance }
			if difference == 0 {
				answer(nil, for: key)
				return
			}
		}
		if (typed ?? -1) < 0 || (fee ?? -1) < 0 || (typed == 0 && action != .updateBalance) { forget() }
		let asked: WalletCommand?
		do {
			try await refreshParts(isOvertaken: isOvertaken)
			guard !isOvertaken() else { return }
			asked = try await command(.typed)
		} catch is CancellationError {
			return
		} catch {
			guard !isOvertaken() else { return }
			workspace.present(error, isRefresh: true)
			forget()
			asked = nil
		}
		guard !isOvertaken() else { return }
		guard let command = asked else {
			answer(nil, for: key)
			return
		}
		let today = WorkspaceModel.today()
		let planned = await workspace.attempt { try await $0.cardPreview(command, today: today) }
		guard !isOvertaken() else { return }
		switch planned {
		case .success(let preview):
			decided = decisions(command, preview, typed: typed)
			answer(CardSentence(text: text(for: command, preview), warning: warning(preview)), for: key)
		case .failure(let error):
			refusesFee = Self.hasRefusedFee(command)
			if case .inline(let message) = ErrorPresentation(error) { answer(CardSentence(refusal: message), for: key) } else { answer(nil, for: key) }
		case nil: return
		}
	}

	/// Throws `CancellationError` for a read that was called off, which is never the same as finding nothing.
	private func read<T: Sendable>(_ read: @Sendable (any BudgetSession) async throws -> T) async throws -> T {
		guard let result = await workspace.attempt(read) else { throw CancellationError() }
		return try result.get()
	}

	private func answer(_ sentence: CardSentence?, for key: PreviewKey) {
		self.sentence = sentence
		answeredKey = key
	}

	/// An amount that can't be read, or is refused, takes everything said about the last one with it.
	private func forget() {
		sentence = nil
		shortBy = 0
		offersRest = false
	}

	/// How much the card is short, or where a load's budget would come from.
	private func refreshParts(isOvertaken: () -> Bool) async throws {
		let typed = max(await amount.peek() ?? 0, 0)
		guard !isOvertaken() else { return }
		let id = card.id
		let today = WorkspaceModel.today()
		switch action {
		case .spend:
			let short = typed == 0 ? 0 : try await read { try await $0.cardShortfall(cardID: id, amount: typed, today: today) }
			guard !isOvertaken() else { return }
			shortBy = short
			offersRest = Self.canSplit(typed, short: short)
		case .load:
			guard asksBudgetSource, typed > 0 else {
				source.suggestedBudget = nil
				return
			}
			let (kind, envelopeID, date) = (card.kind, card.envelopeId, CivilDate.text(date))
			let found = try await read { try await $0.cardLoadSource(cardID: id, kind: kind, envelopeID: envelopeID, amount: typed, date: date, today: today) }
			guard !isOvertaken() else { return }
			source.suggestedBudget = found
		case .updateBalance: break
		}
	}

	private static func canSplit(_ amount: Int64, short: Int64) -> Bool { short > 0 && short < amount }

	/// Amounts that follow from what's typed say nothing new, so only another one counts.
	private func decisions(_ command: WalletCommand, _ preview: CardPreview, typed: Int64?) -> [AnyHashable: Int] {
		var said = [typed, shortBy, typed.map { $0 - shortBy }, difference].compactMap { $0?.magnitude }
		if case .addMoney(_, _, let load) = command, case .bought(_, let fee?, _) = load.source { said += [fee.amount.magnitude, (load.amount + fee.amount).magnitude] }
		func other(_ amount: Int64) -> Int64? { said.contains(amount.magnitude) ? nil : amount }
		var asked: [WrittenRow] = preview.written
		switch command {
		case .recordPurchase(_, let purchase), .recordRide(_, let purchase):
			let accounts = [purchase.id: card.account?.id, purchase.rest?.id: purchase.rest?.accountId]
			asked = asked.filter { $0.accountId != accounts[$0.transactionId] || $0.categoryIds != [purchase.categoryId] || other($0.amount) != nil }
		case .reload(_, let reload):
			asked = asked.filter { $0.accountId != reload.paidFrom || $0.categoryIds != [reload.categoryId] || other($0.amount) != nil }
		default: break
		}
		let rows = asked.map { row in
			let moved = row.movedTo.map { [$0.accountId, other($0.amount)] as [AnyHashable] }
			return [row.accountId, inAnyOrder(row.categoryIds), other(row.amount), other(row.filedAmount), inAnyOrder(moved)] as [AnyHashable]
		}
		let moves = preview.effects.setAsides.filter { $0.moved.amount != 0 }.map { [$0.moved.from, $0.moved.to, other($0.moved.amount)] as [AnyHashable] }
		return inAnyOrder(rows + moves)
	}

	/// The core lists a split's parts in any order.
	private func inAnyOrder(_ parts: [some Hashable]) -> [AnyHashable: Int] { Dictionary(parts.map { ($0, 1) }, uniquingKeysWith: +) }

	// MARK: In words

	private func text(for command: WalletCommand, _ preview: CardPreview) -> String? {
		let moved = preview.effects.setAsides.filter { $0.moved.amount != 0 }.map { effect in
			(amount: format.amount(effect.moved.amount), from: place(effect.moved.from), to: place(effect.moved.to))
		}
		let month = later(preview.month)
		// Read from the plan, since a rule can change a new row's envelope, amount and account.
		let written = { (id: String) in preview.written.first { $0.transactionId == id } }
		let envelopes = { (row: WrittenRow) in row.categoryIds.map { $0.map(self.envelopeName) } }
		let amount = { (row: WrittenRow) in self.format.amount(Int64(clamping: row.amount.magnitude)) }
		switch command {
		case .recordPurchase(_, let purchase), .recordRide(_, let purchase):
			let rows = [purchase.id, purchase.rest?.id].compactMap(\.self).compactMap(written)
			let isPlain = rows.count == 1 && rows[0].accountId == card.account?.id
			return WalletFormWords.purchaseSummary(
				rows.map { WalletFormWords.Paid(amount($0), on: isPlain ? nil : accountName($0.accountId), in: envelopes($0)) }, moved: moved, month: month
			)
		case .addMoney(_, let id, let load):
			guard let row = written(id) else { return nil }
			guard case .bought(_, let fee, _) = load.source else {
				return WalletFormWords.loadSummary(amount(row), card: card.name, moved: moved, month: month)
			}
			let from = accountName(row.accountId)
			let onCard = row.movedTo.first { $0.accountId == card.account?.id }?.amount
			let others = row.movedTo.filter { $0.accountId != card.account?.id }
			guard others.isEmpty else {
				return WalletFormWords.sharedLoadSummary(
					amount(row), from: from, card: card.name, onCard: onCard.map(format.amount),
					others: others.map { (format.amount($0.amount), accountName($0.accountId)) },
					rest: row.filedCategoryIds.isEmpty ? nil : format.amount(-row.filedAmount),
					envelopes: row.filedCategoryIds.map { $0.map(envelopeName) }, moved: moved, month: month
				)
			}
			guard let onCard, -row.filedAmount == fee?.amount ?? 0 else {
				return WalletFormWords.partlyBoughtSummary(
					amount(row), from: from, card: card.name, onCard: onCard.map(format.amount), rest: format.amount(-row.filedAmount),
					envelopes: row.filedCategoryIds.map { $0.map(envelopeName) }, moved: moved, month: month
				)
			}
			return WalletFormWords.boughtSummary(
				format.amount(onCard), from: from, card: card.name,
				fee: fee.map { (format.amount($0.amount), envelopeName($0.categoryId)) }, moved: moved, month: month
			)
		case .reload(_, let reload):
			return written(reload.id).map { WalletFormWords.countedReloadSummary(amount($0), from: accountName($0.accountId), envelopes: envelopes($0), moved: moved, month: month) }
		case .updateBalance(_, let id, _, _, _):
			guard let row = written(id), let envelope = envelopes(row).first ?? nil else { return nil }
			return row.amount < 0 ? WalletFormWords.balanceDown(amount(row), envelope: envelope, moved: moved) : WalletFormWords.balanceUp(amount(row), envelope: envelope, moved: moved)
		default: return nil
		}
	}

	private func warning(_ preview: CardPreview) -> String? {
		preview.toBudgetShort.map { WalletFormWords.toBudgetBelowZero(format.amount($0.toBudget), month: later($0.month)) }
	}

	/// The month's name when it isn't this one.
	private func later(_ month: Month) -> String? {
		month == Month(date: WorkspaceModel.today()) ? nil : BudgetMonthsWords.monthName(month)
	}

	private func place(_ place: BudgetPlace) -> String { place.categoryId.map(envelopeName) ?? SplitWords.toBudget }
	private func accountName(_ id: String) -> String { id == card.account?.id ? card.name : accountNames[id] ?? "" }

	// MARK: Saving

	public var linesToRead: LinesToRead {
		var all = LinesToRead(
			warnings: ["short": shortText, "toBudget": refusal == nil ? sentence?.warning : nil],
			notes: [
				"balance": action == .updateBalance ? .init(balance, says: WalletFormWords.balanceChanged) : nil, "rest": restNote,
				"envelope": categoryID == filledCategoryID ? .filled(categoryID, WalletFormWords.envelope, categoryID.map(envelopeName)) : nil,
				"amount": amount.text == filledAmount ? .filled(filledAmount, WalletFormWords.amount, amount.text) : nil,
				"budgetFrom": action == .load && asksBudgetSource ? source.budgetNote(place) : nil,
				"sentence": decided.isEmpty ? nil : sentence?.text.map { .init(decided, says: $0) }
			]
		)
		(all.form, all.missing) = (form, missing)
		return all
	}

	/// The first thing it still needs under the amount, which says so itself.
	private var missing: LinesToRead.Missing? {
		guard workspace.readOnly == nil, isLoaded else { return nil }
		switch action {
		case .spend: return nil
		case .load where isCounted:
			return source.paidFromID == nil ? .init(WalletFormWords.choosePaidFrom) : categoryID == nil ? .init(BillWords.chooseEnvelope) : nil
		case .load:
			if let missing = source.missing(asksBudget: false) { return missing }
			// The core says why too, once it has been asked.
			return needsBudget && source.budget == nil ? sentence?.refusal.map { .init($0, isShown: true) } ?? .init(WalletFormWords.chooseBudgetFrom) : nil
		case .updateBalance:
			// Save is off for a figure that's already recorded, so this is for one that became the same during the press.
			if isSameBalance { return isSaving ? .init(WalletFormWords.sameBalance) : nil }
			return asksEnvelope && categoryID == nil ? .init(BillWords.chooseEnvelope) : nil
		}
	}

	/// What the person typed or picked. What the payee brought is among the lines instead, because it can land while Save waits.
	private var form: [AnyHashable?] {
		let isOurAmount = amount.isUntouched || amount.text == filledAmount
		return [isOurAmount ? nil : amount.text, date, categoryID == filledCategoryID ? nil : categoryID ?? "", payee.text, notes, restAccountID] + sourceKey
	}

	/// Nothing is an amount too, for a purchase the card has come to cover.
	private var restNote: LinesToRead.Note? {
		guard action == .spend, let restAccountID else { return nil }
		let pays = offersRest ? shortBy : 0
		let account = accountName(restAccountID)
		return .init(pays, says: pays == 0 ? WalletFormWords.restGone(account) : WalletFormWords.restChanged(format.amount(pays), account: account))
	}

	/// Whether it was written. A second press while it's saving writes nothing, and neither does one from before
	/// what `read` leaves out was on screen.
	public func save(having read: LinesToRead) async -> Bool {
		guard canSave || missing != nil, !isSaving, !isSaved else { return false }
		isSaving = true
		defer { isSaving = false }
		(problem, restChanged) = (nil, nil)
		let asked: WalletCommand?
		var isMissing = false
		do {
			asked = try await workspace.checked({
				let command = try await command(.saved)
				isMissing = command == nil
				return command
			}, by: readNow)
		} catch is CancellationError {
			return false
		} catch {
			workspace.present(error)
			return false
		}
		guard let command = asked else {
			guard isMissing else { return false }
			// A balance that's already what was typed has nothing to save, and reading it again says so.
			await readNow()
			refusesFee = false
			let isNothing = action != .updateBalance && (typedAmount ?? 0) <= 0
			problem = amount.problem ?? (isNothing ? WalletFormWords.amountNeeded : nil) ?? source.fee.problem ?? (missing == nil ? WalletFormWords.amountNeeded : nil)
			if problem == nil { linesToRead.stops(read) }
			return false
		}
		let news = linesToRead.newLines(since: read)
		if news.contains(WalletFormWords.balanceChanged) { problem = WalletFormWords.balanceChanged }
		restChanged = restNote.map(\.says).flatMap { news.contains($0) ? $0 : nil }
		guard !linesToRead.stops(read) else { return false }
		refusesFee = Self.hasRefusedFee(command)
		isSaved = await workspace.perform(.wallet(command: command, today: WorkspaceModel.today()), inline: { problem = $0 })
		return isSaved
	}

	private func readNow() async { await newestRead { await self.read(isOvertaken: $0) } }

	/// What the dialog says as the core takes it. `nil` while an amount is missing or can't be read.
	private func command(_ reading: AmountReading) async throws -> WalletCommand? {
		guard let amount = await amount.read(reading) else { return nil }
		let day = CivilDate.text(date)
		if action == .updateBalance {
			let seen = balance
			guard amount != seen, !asksEnvelope || categoryID != nil else { return nil }
			return .updateBalance(cardId: card.id, rowId: rowID, says: amount, seen: seen, categoryId: asksEnvelope ? categoryID : nil)
		}
		guard amount != 0 else { return nil }
		if action == .spend {
			let typed = notes.trimmingCharacters(in: .whitespaces)
			let purchase = CardPurchase(
				id: rowID, amount: amount, date: day, payee: payee.payee, categoryId: categoryID, notes: typed.isEmpty ? nil : typed, rest: try await rest(of: amount)
			)
			return card.kind == .transit ? .recordRide(cardId: card.id, purchase: purchase) : .recordPurchase(cardId: card.id, purchase: purchase)
		}
		if isCounted {
			guard let paidFrom = source.paidFromID, let categoryID else { return nil }
			return .reload(cardId: card.id, reload: CardReload(id: rowID, amount: amount, date: day, paidFrom: paidFrom, categoryId: categoryID, payee: nil, notes: nil))
		}
		guard let answer = await source.answer(reading) else { return nil }
		return .addMoney(cardId: card.id, rowId: rowID, load: CardLoad(amount: amount, date: day, source: answer, payee: nil, notes: nil))
	}

	/// Throws when it can't tell, so a purchase is never saved without the part another account pays.
	private func rest(of amount: Int64) async throws -> PaidAnotherWay? {
		guard let restAccountID else { return nil }
		let id = card.id
		let today = WorkspaceModel.today()
		let short = try await read { try await $0.cardShortfall(cardID: id, amount: amount, today: today) }
		guard Self.canSplit(amount, short: short) else { return nil }
		return PaidAnotherWay(id: restID, accountId: restAccountID, amount: short)
	}
}
