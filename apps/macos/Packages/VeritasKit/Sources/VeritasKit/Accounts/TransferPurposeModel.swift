import Foundation
import Observation
import VeritasCore

/// The envelopes a transfer can be filed under, and which hold each kind.
struct PurposeChoices: Sendable {
	let envelopes: [EnvelopeGroup]
	let debt: KindTarget
	let savings: KindTarget

	static func read(_ session: any BudgetSession, today: String = WorkspaceModel.today()) async throws -> PurposeChoices {
		PurposeChoices(
			envelopes: try await session.budgetMonth(Month(date: today) ?? Month(year: 2026, month: 1), today: today).groups.filter { !$0.hidden },
			debt: try await session.kindTarget(.debtPrincipal), savings: try await session.kindTarget(.savings)
		)
	}
}

/// R-XFER-4's question for money leaving the budget and LN-17's for money
/// coming in, and the envelope the answer files the on-budget side under (CLS-4.1).
@MainActor
@Observable
public final class TransferPurposeModel {
	public enum Answer: String, CaseIterable, Hashable, Sendable {
		case debt
		case saving
		case other

		public func title(incoming: Bool) -> String {
			switch self {
			case .debt: incoming ? "Loan or debt" : "Loan or debt payment"
			case .saving: incoming ? "Savings or investments" : "Saving or investing"
			case .other: "Something else"
			}
		}

		init(_ purpose: MoneyPurpose) {
			switch purpose {
			case .debt: self = .debt
			case .savings: self = .saving
			case .other: self = .other
			}
		}

		var kind: CategoryKind? {
			switch self {
			case .debt: .debtPrincipal
			case .saving: .savings
			case .other: nil
			}
		}
	}

	public struct Choice: Hashable, Identifiable, Sendable {
		public let id: String
		public let name: String
		public let group: String
	}

	/// What saving asks the user to agree to first (CLS-4.1).
	public struct Confirmation: Hashable, Sendable {
		public let title: String
		public let message: String?
		public let action: String
	}

	public var answer: Answer? {
		didSet {
			guard answer != oldValue else { return }
			selectOnly()
			asking = nil
			createsEnvelope = false
			newEnvelopeName = answer == .saving ? "Savings" : "Loan Principal"
			reclassifies = nil
		}
	}
	public private(set) var categoryID: String?
	/// The hidden or archived envelope the answer shows again instead of making
	/// a second one (CLS-4.1). Saving revives it through the core.
	public private(set) var revival: HiddenCategoryMatch?
	/// No envelope has the kind yet, so the answer makes one (CLS-4.1).
	public var createsEnvelope = false
	public var newEnvelopeName = ""
	/// How many earlier transactions change meaning when an existing envelope takes the kind (CLS-3.3).
	public private(set) var reclassifies: UInt64?
	public private(set) var debt: KindTarget = .none
	public private(set) var savings: KindTarget = .none
	public private(set) var envelopes: [EnvelopeGroup] = []
	/// Where a new envelope would go (CLS-4.1).
	public private(set) var plan: KindCategoryPlan?

	/// The envelopes of each kind have been read. Until then nothing counts as an answer.
	public private(set) var isLoaded = false
	/// What an envelope just picked changes, while the core is being asked.
	private var asking: UUID?

	/// What the core asks about these two accounts.
	public private(set) var question: TransferQuestion?
	@ObservationIgnored private var preselected: Answer?
	@ObservationIgnored private var preselectedCategory: String?
	/// The budget's `changeCount` when the envelopes were read.
	@ObservationIgnored private var loadedAt = 0

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, categoryID: String? = nil) {
		self.workspace = workspace
		self.categoryID = categoryID
	}

	/// The envelope the transfer is already filed under, when editing one.
	public func restore(_ categoryID: String) {
		select(categoryID)
	}

	/// A recorded transfer's own envelope, which stands until the person changes it.
	func open(on categoryID: String) {
		guard answer == nil else { return }
		answer = Self.answer(for: categoryID, debt: debt, savings: savings)
		select(categoryID)
	}

	/// Asks and suggests nothing, taking back what `ask` had filled in.
	func askUnanswered(_ question: TransferQuestion) {
		if answer != nil, answer == preselected { answer = nil }
		preselected = nil
		self.question = question
	}

	/// The money comes into the budget.
	public var incoming: Bool { question?.incoming == true }

	public var title: String { incoming ? "Where is this money from?" : "What is this money for?" }

	/// Something else can't be income when the money is borrowed.
	public var borrowedCaption: String? {
		incoming && question?.borrowed == true && answer == .other ? "Borrowed money isn't income, so income envelopes aren't listed." : nil
	}

	/// The income envelope a deposit moves out of, until another income envelope is picked.
	public var leavesWarning: String? {
		guard let question, let envelope = question.leaves, !isIncome(categoryID) else { return nil }
		return question.borrowed
			? "Borrowed money isn't income, so this deposit moves out of \(endWithPeriod(envelope))"
			: "Money from \(question.outsideName) isn't income, so this deposit moves out of \(endWithPeriod(envelope))"
	}

	/// Opens on the core's answer, and keeps one the person gave while the money still goes the same way.
	public func ask(_ question: TransferQuestion) {
		let turned = self.question.map { $0.incoming != question.incoming } ?? false
		let isSameAccount = self.question?.outsideAccountId == question.outsideAccountId
		self.question = question
		let opens = question.answer.map(Answer.init)
		guard turned || answer == nil || answer == preselected else { return }
		// The same answer with another envelope is the person's.
		if !turned, isSameAccount, answer != nil, answer == opens, categoryID != preselectedCategory { return }
		preselected = opens
		guard let opens else {
			if turned { answer = nil }
			return
		}
		answer = opens
		if let category = question.categoryId { select(category) }
		preselectedCategory = categoryID
	}

	/// What the person answered. The core's own answer, or an envelope that's the only one there is, isn't theirs.
	var edits: [AnyHashable?] {
		let isOurs = answer == nil || (answer == preselected && categoryID == preselectedCategory) || categoryID != nil && categoryID == fixedEnvelope?.id
		return [answer == preselected ? nil : answer, isOurs ? nil : categoryID ?? "", createsEnvelope ? newEnvelopeName : nil]
	}

	private func isIncome(_ categoryID: String?) -> Bool {
		all.contains { $0.id == categoryID && $0.isIncome }
	}

	/// The answer's envelope, when there's no other.
	private func selectOnly() {
		switch target {
		case .one(let id)?: select(id)
		case .oneHidden(let match)?, .oneArchived(let match)?: select(match.categoryId)
		default: select(nil)
		}
	}

	private func select(_ categoryID: String?) {
		self.categoryID = categoryID
		revival = revivals.first { $0.categoryId == categoryID }
	}

	public func load(envelopes: [EnvelopeGroup]) async {
		guard let debt = await workspace.report({ try await $0.kindTarget(.debtPrincipal) }),
			let savings = await workspace.report({ try await $0.kindTarget(.savings) })
		else { return }
		load(PurposeChoices(envelopes: envelopes, debt: debt, savings: savings))
	}

	/// Reads the envelopes again when the budget has changed since, so what's shown again or restored is asked about as it is now.
	func refreshChoices() async {
		let now = workspace.changeCount
		guard isLoaded, loadedAt != now, let month = Month(date: WorkspaceModel.today()), let budget = await workspace.budgetMonth(month) else { return }
		await load(envelopes: budget.groups.filter { !$0.hidden })
		loadedAt = now
		guard createsEnvelope, let kind = answer?.kind, let found = await workspace.report({ try await $0.kindCategoryPlan(kind) }) else { return }
		plan = found
	}

	func load(_ choices: PurposeChoices) {
		envelopes = choices.envelopes
		debt = choices.debt
		savings = choices.savings
		if answer == nil, let categoryID {
			answer = Self.answer(for: categoryID, debt: debt, savings: savings)
			select(categoryID)
		} else if !isLoaded, answer != nil, !createsEnvelope {
			if let categoryID { select(categoryID) } else { selectOnly() }
		}
		// It's shown as the only envelope there is, so it's the one that's saved.
		if isLoaded, !createsEnvelope, case .one(let only)? = target, categoryID != only { select(only) }
		revival = revivals.first { $0.categoryId == categoryID }
		if !isLoaded { loadedAt = workspace.changeCount }
		isLoaded = true
	}

	var target: KindTarget? {
		switch answer {
		case .debt: debt
		case .saving: savings
		case .other, nil: nil
		}
	}

	/// The envelope the answer files under, when there's only one.
	public var fixedEnvelope: Choice? {
		guard case .one(let id) = target else { return nil }
		return all.first { $0.id == id }?.choice
	}

	/// What the envelope menu offers for the answer, besides `revivals`.
	public var choices: [Choice] {
		switch target {
		case .several(let ids): all.filter { ids.contains($0.id) }.map(\.choice)
		case .one: []
		case .none?, .oneHidden?, .oneArchived?, .severalHidden?, nil:
			all.filter { listed in (!listed.isIncome || offersIncome) && !revivals.contains { $0.categoryId == listed.id } }.map(\.choice)
		}
	}

	private var offersIncome: Bool {
		incoming && answer == .other && question?.incomeOffered == true
	}

	/// The hidden and archived envelopes of the answer's kind, offered first
	/// when no visible one has it (CLS-4.1).
	public var revivals: [HiddenCategoryMatch] {
		switch target {
		case .oneHidden(let match)?, .oneArchived(let match)?: [match]
		case .severalHidden(let matches)?: matches
		case .none?, .one?, .several?, nil: []
		}
	}

	/// "Old Car Loan in Debt (hidden)", as the envelope menu lists a revival (CLS-4.1).
	public static func label(_ match: HiddenCategoryMatch) -> String {
		"\(match.name) in \(match.groupName) (\(match.archived ? "archived" : "hidden"))"
	}

	/// A lone hidden envelope is shown again rather than duplicated. An
	/// archived one may be replaced under a free name (CLS-4.1).
	public var canCreateEnvelope: Bool {
		switch target {
		case .none?, .oneArchived?, .severalHidden?: true
		case .oneHidden?, .one?, .several?, nil: false
		}
	}

	/// No visible envelope has the answer's kind, so one is chosen, shown
	/// again or made.
	public var needsKind: Bool {
		switch target {
		case .none?, .oneHidden?, .oneArchived?, .severalHidden?: true
		case .one?, .several?, nil: false
		}
	}

	public var isAnswered: Bool {
		guard isLoaded, asking == nil, answer != nil else { return false }
		if createsEnvelope { return !newEnvelopeName.trimmingCharacters(in: .whitespaces).isEmpty }
		return categoryID != nil
	}

	public func choose(_ categoryID: String?) async {
		select(categoryID)
		createsEnvelope = false
		reclassifies = nil
		asking = nil
		guard needsKind, revival == nil, let categoryID, let kind = answer?.kind else { return }
		let mine = UUID()
		asking = mine
		let count = await workspace.report { try await $0.kindChangePreview(categoryID, kind: kind) }
		guard asking == mine else { return }
		asking = nil
		reclassifies = count
		if count == nil { select(nil) }
	}

	public func chooseNewEnvelope() async {
		select(nil)
		createsEnvelope = true
		reclassifies = nil
		asking = nil
		guard let kind = answer?.kind else { return }
		let mine = UUID()
		asking = mine
		let found = await workspace.report { try await $0.kindCategoryPlan(kind) }
		guard asking == mine else { return }
		asking = nil
		plan = found
		if found == nil { createsEnvelope = false }
	}

	/// Asked before saving when the new envelope's group is hidden; the
	/// answer is the only way it's shown again.
	public var unhidePrompt: String? {
		guard createsEnvelope, let plan, plan.groupIsHidden else { return nil }
		let name = newEnvelopeName.trimmingCharacters(in: .whitespaces)
		return "Your group \"\(plan.groupName)\" is hidden. Show it again and add \"\(name)\" to it?"
	}

	/// Asked before saving: reviving the chosen envelope, or showing the new
	/// one's hidden group. Cancel writes nothing.
	public var confirmation: Confirmation? {
		if let revival {
			let title = revival.archived
				? "Restore \"\(revival.name)\" and use it?"
				: "Show \"\(revival.name)\" again and use it?"
			let message = revival.groupIsHidden ? "Its group \"\(revival.groupName)\" is hidden and will be shown again too." : nil
			return Confirmation(title: title, message: message, action: revival.archived ? "Restore and Use" : "Show and Use")
		}
		return unhidePrompt.map { Confirmation(title: $0, message: nil, action: "Show Group and Add") }
	}

	/// Asks for the part of the answer that isn't there.
	var missingAnswer: String {
		if createsEnvelope { return "Enter a name for the new envelope." }
		guard answer == nil else { return BillWords.chooseEnvelope }
		return incoming ? "Choose where this money is from." : "Choose what this money is for."
	}

	/// What to read, or agree to, before the answer is saved.
	public var linesToRead: LinesToRead {
		var all = LinesToRead(warnings: ["purpose.leaves": leavesWarning], notes: [
			"purpose.confirmation": confirmation.map { .init($0, says: [$0.title, $0.message].compactMap(\.self).joined(separator: " ")) },
			"purpose.envelope": answer == nil || createsEnvelope || revival != nil ? nil : .filled(categoryID, WalletFormWords.envelope, categoryID.flatMap(name(of:)))
		])
		if isLoaded, asking == nil, !isAnswered { all.missing = .init(missingAnswer) }
		return all
	}

	public func name(of categoryID: String) -> String? {
		all.first { $0.id == categoryID }?.name
	}

	/// What the answer does to an envelope before the transaction is filed
	/// under it: makes one, shows one again, or gives one the kind.
	var envelopeChange: EnvelopeChange? {
		guard let kind = answer?.kind else { return nil }
		if createsEnvelope {
			return .createKind(kind: kind, name: newEnvelopeName.trimmingCharacters(in: .whitespaces), unhideGroup: unhidePrompt != nil)
		}
		if let revival { return .revive(kind: kind, categoryId: revival.categoryId) }
		if needsKind, let categoryID { return .setKind(categoryId: categoryID, kind: kind) }
		return nil
	}

	/// The answer for a payment that's already there, which gets its envelope and nothing else (RC-4.2).
	func filing(_ transactionID: String) -> Command? {
		(envelopeChange ?? categoryID.map { .existing(categoryId: $0) }).map { .fileTransaction(transactionId: transactionID, envelope: $0) }
	}

	/// Joins two rows already there, with the deposit in the answer's envelope (LN-17).
	func linking(_ transactionIDs: [String]) -> Command {
		.makeTransfer(transactionIds: transactionIDs, envelope: envelopeChange ?? categoryID.map { .existing(categoryId: $0) })
	}

	/// Saves the on-budget side under the answer's envelope as one command,
	/// so a refused save writes nothing and one undo takes back both.
	func command(saving draft: TransactionDraft, editing transactionID: String?) -> Command {
		if let envelopeChange {
			return .saveTransactionWithEnvelope(envelope: envelopeChange, transactionId: transactionID, transaction: draft)
		}
		var filed = draft
		filed.categoryId = categoryID
		return transactionID.map { .editTransaction(transactionId: $0, transaction: filed) } ?? .addTransaction(transaction: filed)
	}

	private struct Listed {
		let id: String
		let name: String
		let group: String
		let isIncome: Bool
		var choice: Choice { Choice(id: id, name: name, group: group) }
	}

	private var all: [Listed] {
		envelopes.filter { !$0.hidden }.flatMap { group in
			group.envelopes.filter { !$0.hidden }.map { Listed(id: $0.id, name: $0.name, group: group.name, isIncome: group.isIncome) }
		}
	}

	private static func answer(for categoryID: String, debt: KindTarget, savings: KindTarget) -> Answer {
		func holds(_ target: KindTarget) -> Bool {
			switch target {
			case .one(let id): id == categoryID
			case .several(let ids): ids.contains(categoryID)
			case .none, .oneHidden, .oneArchived, .severalHidden: false
			}
		}
		if holds(debt) { return .debt }
		if holds(savings) { return .saving }
		return .other
	}
}
