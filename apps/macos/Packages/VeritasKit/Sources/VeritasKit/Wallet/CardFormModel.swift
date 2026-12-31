import Foundation
import Observation
import VeritasCore

/// Add a card, Edit Card, and making an account a card (design/layouts.md §22, Adding a card).
/// The core decides what an account can have and what a save moves. This holds what was typed.
@MainActor
@Observable
public final class CardFormModel: Identifiable {
	public enum Purpose: Equatable, Sendable {
		case add
		case edit(WalletCard)
		case makeCard(accountID: String, name: String)
	}

	/// TR-1: when a transit card's money counts as spent.
	public enum Counting: CaseIterable, Hashable, Sendable {
		case whenLoaded, asYouRide
	}

	/// A number or PIN on the form. A saved one shows only that it's there until it's replaced or erased.
	public struct Detail: Hashable, Sendable {
		public let isSaved: Bool
		public var text = ""
		public private(set) var isReplacing = false
		public private(set) var isErasing = false

		init(isSaved: Bool = false) {
			self.isSaved = isSaved
		}

		public var showsField: Bool { !isSaved || isReplacing }
		public mutating func replace() { isReplacing = true }
		public mutating func erase() { isErasing = true }
		/// Back to the saved one, as it was before Replace or Erase.
		public mutating func keep() { self = Detail(isSaved: isSaved) }

		/// Only Erase loses a saved one. Replacing it with nothing keeps it.
		var edit: CardDetailEdit {
			if isErasing { return .erase }
			let typed = text.trimmingCharacters(in: .whitespaces)
			return typed.isEmpty ? .keep : .save(text: typed)
		}
	}

	public enum ExpiryKind: CaseIterable, Hashable, Sendable {
		case none, month, day
	}

	/// What the card says, as far as someone has chosen it. Nothing is filled in for them (GC-8.1).
	public struct Expiry: Hashable, Sendable {
		public var month: Int? { didSet { dropMissingDay() } }
		public var day: Int?
		public var year: Int? { didSet { dropMissingDay() } }

		/// The days in the month chosen so far.
		public var days: ClosedRange<Int> {
			var calendar = Calendar(identifier: .gregorian)
			calendar.timeZone = .gmt
			let first = calendar.date(from: DateComponents(year: year ?? 2000, month: month ?? 1))
			return 1...(first.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 31)
		}

		private mutating func dropMissingDay() {
			if let day, !days.contains(day) { self.day = nil }
		}

		fileprivate func text(_ kind: ExpiryKind) -> String? {
			guard let month, let year else { return nil }
			switch kind {
			case .none: return nil
			case .month: return String(format: "%04d-%02d", year, month)
			case .day: return day.map { String(format: "%04d-%02d-%02d", year, month, $0) }
			}
		}

		/// The parts that aren't chosen, in the order of their menus, once some are. It isn't a date yet.
		fileprivate func unchosen(_ kind: ExpiryKind) -> [String] {
			let parts = [("month", month)] + (kind == .day ? [("day", day)] : []) + [("year", year)]
			let unchosen = parts.filter { $0.1 == nil }.map(\.0)
			return kind == .none || unchosen.count == parts.count ? [] : unchosen
		}
	}

	/// What was typed before a switch of counting set it aside.
	private struct Typed {
		let name: String
		let look: CardLook
		let envelope: WalletEnvelope?
		let expiryKind: ExpiryKind
		let expires: Expiry
	}

	/// An account the card can go on, or why it can't.
	public struct Account: Identifiable, Equatable, Sendable {
		public let id: String
		public let name: String
		public let refusal: String?
		let balance: Int64
	}

	public let id = UUID()
	public let purpose: Purpose
	public private(set) var kind: CardKind
	public var name: String
	public private(set) var look: CardLook
	public private(set) var counting: Counting
	/// Where a switch of counting is filed, for a card with no envelope of its own (TR-3.5).
	public var switchEnvelopeID: String?

	public let balance: AmountFieldModel
	public let source: CardMoneySource

	/// `nil` until someone picks one, when several envelopes are named Gift cards.
	public var envelope: WalletEnvelope?
	public var followsPurchases: Bool

	public private(set) var accountID: String?
	public var lastFour: String
	public private(set) var refusedPaste = false
	public var nameOnCard: String

	public var number: Detail
	public var pin: Detail
	public subscript(detail field: CardDetailField) -> Detail {
		get { field == .number ? number : pin }
		set { if field == .number { number = newValue } else { pin = newValue } }
	}

	public var expiryKind: ExpiryKind
	public var expires: Expiry

	public private(set) var accounts: [Account] = []
	public private(set) var payingAccounts: [AccountDetail] = []
	public private(set) var envelopes: [EnvelopeGroup] = []
	public private(set) var incomeEnvelopes: [EnvelopeGroup] = []
	public private(set) var giftCards = GiftCardsEnvelope.missing
	/// What a new envelope would move with the card (GC-2.8).
	public private(set) var envelopeChange: String?
	/// What the card says when it starts keeping a balance, or what's left when it stops.
	public private(set) var switchAmount: Int64 = 0
	private var typedBalance: Int64 = 0
	/// Which amount the core refused, as it was typed. The note goes once that changes.
	private struct RefusedAmount {
		let isFee: Bool
		let balance, fee: String
	}
	private var refusedAmount: RefusedAmount?
	/// The core hasn't said what the chosen envelope moves.
	private var isEnvelopeUnread: Bool { card?.account != nil && !isSwitching && readEnvelope != .some(envelope) }
	@ObservationIgnored private var readEnvelope: WalletEnvelope??
	@ObservationIgnored private let newestRead: NewestRead
	/// The card a new credit account came with, which this one becomes (WAL-1.4).
	private var cardOfNewAccount: WalletCard?
	public private(set) var problem: String?
	public private(set) var failure: LoadFailure?
	public private(set) var isSaving = false
	/// The lists are read, so anything different from now on was changed by a person.
	public private(set) var isLoaded = false

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private let suggestDesign: (CardKind, Set<String>) -> String
	@ObservationIgnored private let reader: any AmountReader
	/// One id however many times it's saved, so the core refuses to add the card twice.
	@ObservationIgnored private let newID = UUID().uuidString.lowercased()
	@ObservationIgnored private var pickedLook = false
	/// A saved picture that hasn't been read. Saving without it would take it off the card.
	@ObservationIgnored private var isMissingPicture = false
	@ObservationIgnored private var suggestedName: String?
	@ObservationIgnored private var knownAccountIDs: Set<String>?
	@ObservationIgnored private var isSaved = false
	@ObservationIgnored private var generation = 0
	@ObservationIgnored private var typedBeforeSwitching: Typed?

	/// `suggestDesign` answers the first design that suits a kind and isn't in the set.
	public init(
		workspace: WorkspaceModel, purpose: Purpose = .add, kind: CardKind = .gift,
		reader: any AmountReader = CoreAmountReader(), suggestDesign: @escaping (CardKind, Set<String>) -> String
	) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		self.purpose = purpose
		self.reader = reader
		self.suggestDesign = suggestDesign
		balance = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		source = CardMoneySource(.alreadyHad, style: workspace.numberStyle, reader: reader)
		let card: WalletCard? = if case .edit(let card) = purpose { card } else { nil }
		let kind = card?.kind ?? kind
		self.kind = kind
		name = switch purpose {
		case .add: ""
		case .edit(let card): card.name
		case .makeCard(_, let name): name
		}
		look = card.map { workspace.cards.look(of: $0) }
			?? CardLook(design: suggestDesign(kind, Set(workspace.cards.cards.map(\.design))), colorway: 0, picture: nil)
		pickedLook = card != nil
		counting = card.map { $0.account == nil ? .whenLoaded : .asYouRide } ?? .whenLoaded
		envelope = card.map { $0.envelopeId.map { .existing(categoryId: $0) } ?? .none }
		// A counted card has no purchases to follow until it keeps a balance.
		followsPurchases = card.map { $0.account == nil || $0.followsPurchases } ?? true
		switchEnvelopeID = card?.envelopeId
		accountID = card?.account?.id
		lastFour = card?.print.lastFour ?? ""
		nameOnCard = card?.print.nameOnCard ?? ""
		number = Detail(isSaved: card.map { workspace.cardSecrets.has(.number, on: $0.id) } ?? false)
		pin = Detail(isSaved: card.map { workspace.cardSecrets.has(.pin, on: $0.id) } ?? false)
		(expiryKind, expires) = Self.expiry(of: card)
		isMissingPicture = card?.hasPicture == true && look.picture == nil
	}

	private static func expiry(of card: WalletCard?) -> (ExpiryKind, Expiry) {
		guard let parts = card?.expiry?.split(separator: "-").map({ Int($0) }), parts.count > 1 else { return (.none, Expiry()) }
		return (parts.count == 2 ? .month : .day, Expiry(month: parts[1], day: parts.count == 2 ? nil : parts[2], year: parts[0]))
	}

	// MARK: What the form shows

	public var card: WalletCard? { if case .edit(let card) = purpose { card } else { nil } }
	public var isNew: Bool { purpose == .add }
	public var isEditing: Bool { card != nil }
	public var format: MoneyFormat { workspace.format }
	public var isFace: Bool { kind == .credit || kind == .debit }
	/// A gift card, or a transit card that keeps a balance.
	public var holdsMoney: Bool { kind == .gift || (kind == .transit && (counting == .asYouRide || isMakingCard)) }
	public var isMakingCard: Bool { if case .makeCard = purpose { true } else { false } }
	/// Switching how a transit card counts is a save of its own (TR-3.5).
	public var isSwitching: Bool {
		guard let card, card.kind == .transit else { return false }
		return (card.account == nil) != (counting == .whenLoaded)
	}

	public var title: String {
		switch purpose {
		case .add: WalletFormWords.addTitle
		case .edit(let card): WalletFormWords.editTitle(card.name)
		case .makeCard(_, let name): WalletFormWords.makeCardTitle(name, kind)
		}
	}

	public var saveTitle: String {
		switch purpose {
		case .add: WalletWords.addCard
		case .edit: WalletFormWords.saveButton
		case .makeCard: WalletFormWords.makeCardButton(kind)
		}
	}

	/// The name an account a card shares its balance with already goes by.
	public var sharedAccount: String? {
		guard isFace, isNew, cardOfNewAccount == nil, let accountID, workspace.cards.cards.contains(where: { $0.account?.id == accountID }) else { return nil }
		return accounts.first { $0.id == accountID }?.name
	}

	/// The card has an example name on it until it's given one.
	public var showsExampleName: Bool { name.allSatisfy(\.isWhitespace) }

	/// The words on the card as it will look.
	public var previewWords: WalletCardWords {
		previewWords(named: showsExampleName ? WalletFormWords.namePlaceholder(kind) : name.trimmingCharacters(in: .whitespaces))
	}

	/// What VoiceOver says for the card, which never says an example name is the card's.
	public var previewSpoken: String { previewWords(named: name.trimmingCharacters(in: .whitespaces)).spoken }

	private func previewWords(named shown: String) -> WalletCardWords {
		var preview = card ?? WalletCard(
			id: newID, kind: kind, name: shown, design: look.design, colorway: look.colorway, hasPicture: false, account: previewAccount, expiry: nil, expiryState: .none,
			print: print, envelopeId: nil, envelopeWorks: false, followsPurchases: followsPurchases, putAway: nil, offerPutAway: false, canRemove: false
		)
		preview.name = shown
		preview.print = print
		if expiry != card?.expiry { preview.expiryState = .none }
		if isSwitching { preview.account = counting == .whenLoaded ? nil : previewAccount }
		return WalletCardWords(preview, sharingWith: [], format: format)
	}

	private var previewAccount: WalletCardAccount? {
		if isFace {
			return accounts.first { $0.id == accountID }.map { WalletCardAccount(id: $0.id, name: $0.name, balance: $0.balance, shared: false, firstRow: nil, latestRow: nil, lastSpent: nil) }
		}
		guard holdsMoney else { return nil }
		return WalletCardAccount(id: newID, name: name, balance: madeCardBalance ?? typedBalance, shared: false, firstRow: nil, latestRow: nil, lastSpent: nil)
	}

	private var madeCardBalance: Int64? {
		guard case .makeCard(let id, _) = purpose else { return nil }
		return payingAccounts.first { $0.id == id }?.total
	}

	/// `envelope`, with the budget's own Gift cards envelope named as itself.
	public var shownEnvelope: WalletEnvelope? {
		if envelope == .giftCards, case .found(let id) = giftCards { return .existing(categoryId: id) }
		return envelope
	}

	/// The card's envelope when it isn't one to pick any more, so the form still says which it is.
	public var hiddenEnvelope: (id: String, name: String)? {
		guard isLoaded, let id = card?.envelopeId, !envelopes.contains(where: { $0.envelopes.contains { $0.id == id } }) else { return nil }
		return (id, envelopeName(id))
	}

	/// What the card's own envelope is called, for a choice that means the same one.
	public var cardEnvelopeName: String {
		guard let envelope else { return WalletFormWords.none }
		return switch envelope {
		case .none: WalletFormWords.none
		case .giftCards: envelopeID.map { envelopeName($0) } ?? WalletFormWords.giftCards
		case .existing(let id): envelopeName(id)
		}
	}

	/// The core won't put an account with a card number in its name in the Wallet.
	public var offersRename: Bool { problem != nil && isMakingCard && name.count(where: \.isNumber) >= 8 }

	public var asksBudgetSource: Bool { source.kind == .bought && envelope != WalletEnvelope.none && !source.isPaidByCardWithEnvelope(workspace.cards) }
	/// What the choice means. The way round money from before the budget is only for a card that starts keeping a balance.
	public var countingHelp: String {
		isSwitching && counting == .asYouRide ? "\(WalletFormWords.countTheMoneyHelp)\n\n\(WalletFormWords.switchToRidingOlderMoney)" : WalletFormWords.countTheMoneyHelp
	}

	/// What a first choice does that the row's own name doesn't say.
	public var envelopeCaption: String? {
		guard !isEditing, holdsMoney else { return nil }
		if envelope == WalletEnvelope.none { return WalletFormWords.setAsideNoneCaption }
		return isMakingCard ? WalletFormWords.setAsideExistingCaption : nil
	}

	public func envelopeName(_ id: String?) -> String {
		guard let id else { return SplitWords.toBudget }
		return envelopeNames[id] ?? WalletWords.goneEnvelope
	}

	public var canSave: Bool {
		guard workspace.readOnly == nil, !isSaving, envelope != nil || isFace else { return false }
		if isFace, accountID == nil { return false }
		return firstNeeded == nil
	}

	private var missing: LinesToRead.Missing? { workspace.readOnly == nil && isLoaded ? firstNeeded : nil }

	/// The first thing it still needs, from the top of the form.
	private var firstNeeded: LinesToRead.Missing? {
		if isSwitching { return switchEnvelopeID == nil && switchAmount != 0 ? .init(BillWords.chooseEnvelope) : nil }
		if let missing = missingAboveBalance { return missing }
		if isNew, holdsMoney, let missing = source.missing(asksBudget: asksBudgetSource && typedBalance > 0) { return missing }
		if envelope == nil, !isFace { return .init(BillWords.chooseEnvelope) }
		let parts = expires.unchosen(expiryKind)
		return parts.isEmpty ? nil : .init(WalletFormWords.finishExpiry(parts))
	}

	private var missingAboveBalance: LinesToRead.Missing? {
		if isNew, isFace, accountID == nil { return .init(WalletFormWords.chooseCardAccount) }
		return !isMakingCard && showsExampleName ? .init(WalletFormWords.enterCardName) : nil
	}

	/// Why it can't be saved, when that isn't said under an amount.
	public var generalProblem: String? { refusedAmount == nil ? problem : nil }
	public var balanceRefusal: String? { refusal(ofFee: false) }
	public var feeRefusal: String? { refusal(ofFee: true) }

	private func refusal(ofFee isFee: Bool) -> String? {
		guard let refusedAmount, refusedAmount.isFee == isFee, refusedAmount.balance == balance.text, refusedAmount.fee == source.fee.text else { return nil }
		return problem
	}

	private func noteRefusal(ofFee isFee: Bool) {
		refusedAmount = RefusedAmount(isFee: isFee, balance: balance.text, fee: source.fee.text)
	}

	// MARK: Changing it

	/// What both kinds have stays as typed.
	public func choose(_ kind: CardKind) {
		guard isNew, kind != self.kind else { return }
		if name == suggestedName { name = "" }
		suggestedName = nil
		let wasFace = isFace
		self.kind = kind
		// Exports leave out a gift or transit card's picture and keep a credit or debit card's, so one picked for either isn't used for the other.
		if isFace != wasFace, look.picture != nil { pickedLook = false }
		accountID = nil
		cardOfNewAccount = nil
		knownAccountIDs = nil
		accounts = []
		problem = nil
		envelope = defaultEnvelope
		suggestLook()
	}

	/// TR-3.5. A switch is one save by itself, so it shows the card as it's saved. Switching back returns what was typed.
	public func count(_ counting: Counting) {
		guard counting != self.counting else { return }
		self.counting = counting
		problem = nil
		guard let card else { return }
		guard isSwitching else {
			guard let typed = typedBeforeSwitching else { return }
			(name, look, envelope, expiryKind, expires) = (typed.name, typed.look, typed.envelope, typed.expiryKind, typed.expires)
			return
		}
		typedBeforeSwitching = Typed(name: name, look: look, envelope: envelope, expiryKind: expiryKind, expires: expires)
		name = card.name
		look = workspace.cards.look(of: card)
		envelope = card.envelopeId.map { .existing(categoryId: $0) } ?? WalletEnvelope.none
		(expiryKind, expires) = Self.expiry(of: card)
		switchAmount = card.account?.balance ?? 0
	}

	public func pick(_ look: CardLook) {
		self.look = look
		pickedLook = true
		isMissingPicture = false
	}

	public func choose(account: Account) {
		guard account.refusal == nil else { return }
		accountID = account.id
		cardOfNewAccount = nil
		if name.trimmingCharacters(in: .whitespaces).isEmpty || name == suggestedName {
			name = account.name
			suggestedName = account.name
		}
	}

	/// Picks an account made while the form was open. A credit card account comes with a card, so
	/// this one takes its place instead of being a second one.
	public func pickNewAccount() async {
		let known = knownAccountIDs
		knownAccountIDs = nil
		await load()
		guard let known, let account = accounts.first(where: { !known.contains($0.id) && $0.refusal == nil }) else { return }
		choose(account: account)
		cardOfNewAccount = workspace.cards.cards.first { $0.account?.id == account.id }
	}

	/// WAL-6.1: four digits and no more. Nothing of a longer paste is kept.
	public func typeLastFour(_ typed: String) {
		let digits = typed.filter { $0.isASCII && $0.isNumber }
		refusedPaste = typed.count > lastFour.count + 1 && digits.count > 4
		guard digits.count <= 4 else { return }
		lastFour = digits
	}

	private func suggestLook() {
		guard !pickedLook else { return }
		look = CardLook(design: suggestDesign(kind, Set(workspace.cards.cards.map(\.design))), colorway: 0, picture: nil)
	}

	private var defaultEnvelope: WalletEnvelope? {
		guard kind == .gift else { return WalletEnvelope.none }
		if case .several = giftCards { return nil }
		return .giftCards
	}

	// MARK: Reading

	public func load() async {
		generation += 1
		let generation = generation
		let kind = kind
		let today = WorkspaceModel.today()
		let isFace = isFace
		guard let month = Month(date: today) else { return }
		let read = await workspace.attempt { session in
			let choices = try await session.cardChoices()
			let list = try await session.accounts()
			let budget = try await session.budgetMonth(month, today: today)
			guard isFace else { return (choices, list, budget, [String: String]()) }
			let allowed = Set(kind == .credit ? choices.canHaveCredit : choices.canHaveDebit)
			var refusals: [String: String] = [:]
			for account in list.accounts where !account.closed && !allowed.contains(account.id) {
				refusals[account.id] = try await CardFormRefusal.line(for: account, kind: kind, in: session, today: today)
			}
			return (choices, list, budget, refusals)
		}
		guard generation == self.generation else { return }
		switch read {
		case .success(let (choices, list, budget, refusals)):
			failure = nil
			show(choices, list, refusals)
			show(budget)
			isLoaded = true
		case .failure(let error): failure = LoadFailure(error, loading: .options, after: failure)
		case nil: break
		}
	}

	private func show(_ budget: BudgetMonth) {
		let pickable = Set(pickableEnvelopes)
		envelopes = budget.groups.compactMap { $0.keeping { pickable.contains($0.id) } }
		envelopeNames = Dictionary(budget.groups.flatMap(\.envelopes).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
		incomeEnvelopes = budget.groups.filter(\.isIncome)
		if source.kind?.isIncome == true { suggestIncome() }
	}

	@ObservationIgnored private var pickableEnvelopes: [String] = []
	/// Every envelope's name, hidden ones included.
	private var envelopeNames: [String: String] = [:]

	private func show(_ choices: CardChoices, _ list: AccountList, _ refusals: [String: String]) {
		giftCards = choices.giftCards
		pickableEnvelopes = choices.envelopeIds
		if card == nil, envelope == nil { envelope = defaultEnvelope }
		let open = list.accounts.filter { !$0.closed }
		payingAccounts = open.filter { !$0.offBudget }
		guard isFace else { return }
		let allowed = Set(kind == .credit ? choices.canHaveCredit : choices.canHaveDebit)
		accounts = open.filter { allowed.contains($0.id) }.map { Account(id: $0.id, name: $0.name, refusal: nil, balance: $0.total) }
			+ open.compactMap { account in refusals[account.id].map { Account(id: account.id, name: account.name, refusal: $0, balance: account.total) } }
		knownAccountIDs = knownAccountIDs ?? Set(open.map(\.id))
	}

	public func suggestIncome() { source.suggestIncome(from: incomeEnvelopes) }

	private var envelopeID: String? {
		guard let envelope else { return nil }
		switch envelope {
		case .existing(let id): return id
		case .giftCards: if case .found(let id) = giftCards { return id } else { return nil }
		case .none: return nil
		}
	}

	/// What `refreshBudget` answers for, so the view asks again when one of them changes.
	public struct BudgetKey: Hashable {
		let source: CardMoneySource.Kind?
		let paidFrom: String?
		let envelope: WalletEnvelope?
		let amount: String
		let kind: CardKind
		let counting: Counting
	}

	public var budgetKey: BudgetKey { BudgetKey(source: source.kind, paidFrom: source.paidFromID, envelope: envelope, amount: balance.text, kind: kind, counting: counting) }

	public func refreshBudget() async {
		await newestRead { await self.readBudget(isOvertaken: $0) }
	}

	private func readBudget(isOvertaken: () -> Bool) async {
		let today = WorkspaceModel.today()
		let envelopeID = envelopeID
		if holdsMoney || isSwitching {
			let typed = await balance.peek() ?? 0
			if isOvertaken() { return }
			typedBalance = typed
		}
		if isSwitching, counting == .asYouRide {
			switchAmount = typedBalance
			return
		}
		if let card, card.account != nil, !isSwitching {
			await readEnvelopeChange(of: card, to: envelopeID, today: today, isOvertaken: isOvertaken)
			return
		}
		let amount = typedBalance
		guard isNew, holdsMoney, asksBudgetSource, amount > 0 else {
			source.suggestedBudget = nil
			return
		}
		let kind = kind
		let key = budgetKey
		let found = await workspace.report { try await $0.cardLoadSource(cardID: nil, kind: kind, envelopeID: envelopeID, amount: amount, date: today, today: today) }
		guard key == budgetKey, !isOvertaken() else { return }
		source.suggestedBudget = found ?? nil
	}

	private func readEnvelopeChange(of card: WalletCard, to envelopeID: String?, today: String, isOvertaken: () -> Bool) async {
		let envelope = envelope
		// A Gift cards envelope that would be made can't be asked about yet.
		guard envelopeID != card.envelopeId, envelopeID != nil || envelope == WalletEnvelope.none else {
			(envelopeChange, readEnvelope) = (nil, envelope)
			return
		}
		let moved = await workspace.report { try await $0.cardEnvelopeChange(cardID: card.id, envelopeID: envelopeID, today: today) }
		guard !isOvertaken(), envelope == self.envelope else { return }
		guard let moved else {
			(envelopeChange, readEnvelope) = (nil, .none)
			return
		}
		readEnvelope = envelope
		envelopeChange = moved.map {
			WalletFormWords.envelopeMoves(format.amount($0.amount), from: envelopeName($0.from.categoryId), to: envelopeName($0.to.categoryId))
		}
	}

	// MARK: Saving

	public var linesToRead: LinesToRead {
		var all = LinesToRead(
			warnings: ["envelopeChange": envelopeChange],
			notes: ["budgetFrom": isNew && holdsMoney && asksBudgetSource ? source.budgetNote { envelopeName($0.categoryId) } : nil]
		)
		all.missing = missing
		return all
	}

	/// The card's name once it's saved. `read` is what was on screen when they pressed Save.
	public func save(having read: LinesToRead) async -> String? {
		guard canSave || missing != nil, !isSaving, !isSaved else { return nil }
		isSaving = true
		defer { isSaving = false }
		guard let command = await write(having: read) else { return nil }
		if problem == WalletFormWords.amountNeeded, case .addCard(_, _, _, .storedValue(_, _, let load?, _, _)) = command { noteRefusal(ofFee: load.hasRefusedFee) }
		return isSaved ? name.trimmingCharacters(in: .whitespaces) : nil
	}

	/// The card as it stands, or `nil` when it can't be read or something on the form is new since `read`.
	private func ready(having read: LinesToRead) async -> WalletCommand? {
		let command = await workspace.checked({ await self.command() }, by: refreshBudget)
		// What the envelope moves couldn't be read, which has been said.
		guard let command, !isEnvelopeUnread, !linesToRead.stops(isSwitching ? read.with(linesToRead) : read) else { return nil }
		return command
	}

	/// Returns what it tried to write, once `isSaved` or `problem` says how that went.
	///
	/// With a number or PIN to save, asks for the card password first. Closing that keeps the form as it was typed.
	private func write(having read: LinesToRead) async -> WalletCommand? {
		(problem, refusedAmount) = (nil, nil)
		if !isSwitching, missingAboveBalance != nil {
			linesToRead.stops(read)
			return nil
		}
		let today = WorkspaceModel.today()
		while true {
			guard var command = await ready(having: read) else { return nil }
			let (number, pin) = isFace || isSwitching ? (CardDetailEdit.keep, .keep) : (number.edit, pin.edit)
			guard number != .keep || pin != .keep else {
				isSaved = await workspace.perform(.wallet(command: command, today: today), inline: { problem = $0 })
				return command
			}
			let needsPassword = [number, pin].contains { if case .save = $0 { true } else { false } }
			if needsPassword {
				guard await workspace.cardSecrets.unlock(toSave: true), let now = await ready(having: read) else { return nil }
				command = now
			}
			let saved = await workspace.change(inline: { problem = $0 }, wrote: { $0 }) { [command] session in
				do {
					_ = try await session.perform(command, number: number, pin: pin, today: today)
					return true
				} catch CardDetailsError.Locked {
					return false
				}
			}
			// They locked between the password and the save, so ask again.
			if saved == false, needsPassword { continue }
			if saved == true, case .edit(let card) = purpose { workspace.cardSecrets.mended(cardID: card.id) }
			isSaved = saved ?? false
			return command
		}
	}

	/// What saving a switch writes, in one sentence (TR-3.5).
	public var switchSummary: String? {
		guard isSwitching else { return nil }
		let envelope = envelopeName(switchEnvelopeID)
		let amount = format.amount(abs(switchAmount))
		if counting == .asYouRide {
			return switchAmount > 0 ? switchEnvelopeID.map { _ in WalletFormWords.switchToRidingSummary(amount, envelope: envelope) } : WalletFormWords.switchToRidingEmpty
		}
		if switchAmount == 0 { return WalletFormWords.switchToLoadingEmpty }
		guard switchEnvelopeID != nil else { return nil }
		return switchAmount > 0
			? WalletFormWords.switchToLoadingSummary(amount, envelope: envelope)
			: WalletFormWords.switchToLoadingShortSummary(amount, envelope: envelope)
	}

	private func switching(_ card: WalletCard) async -> WalletCommand? {
		guard counting == .asYouRide else {
			return .stopTracking(cardId: card.id, rowId: newID, seen: card.account?.balance ?? 0, categoryId: switchEnvelopeID)
		}
		guard let says = await balance.commit() else {
			problem = balance.problem
			return nil
		}
		return .startTracking(cardId: card.id, says: says, envelope: envelope ?? .none, followsPurchases: followsPurchases, categoryId: switchEnvelopeID)
	}

	private func command() async -> WalletCommand? {
		if let card, isSwitching { return await switching(card) }
		if let card {
			if isMissingPicture {
				guard let picture = await workspace.report({ try await $0.walletPicture(card.id) }) else { return nil }
				look.picture = picture
				isMissingPicture = false
			}
			return .editCard(cardId: card.id, edit: CardEdit(
				name: name, look: look, expiry: expiry, print: print, envelope: envelope ?? .none, followsPurchases: followsPurchases
			))
		}
		if let cardOfNewAccount {
			return .editCard(cardId: cardOfNewAccount.id, edit: CardEdit(name: name, look: look, expiry: expiry, print: print, envelope: .none, followsPurchases: false))
		}
		guard let new = await newCard() else { return nil }
		return .addCard(cardId: newID, look: look, expiry: expiry, card: new)
	}

	private func newCard() async -> NewCard? {
		if case .makeCard(let accountID, _) = purpose {
			return .existingAccount(kind: kind, accountId: accountID, envelope: envelope ?? .none, followsPurchases: followsPurchases)
		}
		if isFace {
			return accountID.map { .face(kind: kind, name: name, accountId: $0, print: print) }
		}
		guard holdsMoney else { return .counted(name: name, envelope: envelope ?? .none) }
		guard let amount = await balance.commit() else {
			problem = balance.problem
			return nil
		}
		var load: CardLoad?
		if source.kind == .bought {
			guard amount > 0 else {
				problem = WalletFormWords.amountNeeded
				noteRefusal(ofFee: false)
				return nil
			}
			// Save can be pressed before the core has said where the budget comes from.
			if asksBudgetSource, source.budget == nil { await refreshBudget() }
		}
		let answer = await source.answer(.saved)
		guard let answer, source.missing(asksBudget: asksBudgetSource && amount > 0) == nil else {
			problem = source.feeProblem
			return nil
		}
		if amount != 0 {
			load = CardLoad(amount: amount, date: WorkspaceModel.today(), source: answer, payee: nil, notes: nil)
		}
		return .storedValue(kind: kind, name: name, load: load, envelope: envelope ?? .none, followsPurchases: followsPurchases)
	}

	private var print: CardPrint {
		let name = nameOnCard.trimmingCharacters(in: .whitespaces)
		return CardPrint(lastFour: isFace && !lastFour.isEmpty ? lastFour : nil, nameOnCard: isFace && !name.isEmpty ? name : nil)
	}

	private var expiry: String? { expires.text(expiryKind) }
}

/// Why the core won't put a credit or debit card on an account, in the order someone would fix it.
/// The core has already said no. This only finds the fact to name (WAL-1.3, WAL-1.3a).
enum CardFormRefusal {
	static func line(for account: AccountDetail, kind: CardKind, in session: any BudgetSession, today: String) async throws -> String? {
		let cards = try await session.wallet(today: today).cards.filter { $0.account?.id == account.id }
		// A gift or transit card is never an account another card goes on, so it isn't listed.
		if cards.contains(where: { $0.kind == .gift || $0.kind == .transit }) { return nil }
		if let other = cards.first(where: { $0.kind != kind }) { return WalletFormWords.hasOtherKind(other.kind) }
		if try await !session.assetValues(account.id).isEmpty { return kind == .credit ? WalletFormWords.creditValues : WalletFormWords.debitValues }
		if try await session.loanTerms(account.id) != nil { return kind == .credit ? WalletFormWords.creditLoanDetails : WalletFormWords.debitLoanDetails }
		let type = try await session.accountType(account.id, today: today)
		if kind == .debit { return type.label == nil && type.balance < 0 ? WalletFormWords.debitOwes : WalletFormWords.debitLiabilityType }
		if account.offBudget { return WalletFormWords.creditOffBudget }
		return type.label == nil && type.balance > 0 ? WalletFormWords.creditHoldsMoney : WalletFormWords.creditAssetType
	}
}

extension EnvelopeGroup {
	/// This group with only some of its envelopes, or `nil` when none are left.
	func keeping(_ isKept: (EnvelopeRow) -> Bool) -> EnvelopeGroup? {
		var group = self
		group.envelopes = envelopes.filter(isKept)
		return group.envelopes.isEmpty ? nil : group
	}
}
