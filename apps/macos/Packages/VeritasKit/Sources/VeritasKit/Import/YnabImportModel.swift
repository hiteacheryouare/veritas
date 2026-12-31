import Foundation
import Observation
import VeritasCore

/// File, "Import from YNAB…": a YNAB export becomes a new budget. The core reads
/// the files again on every call and decides every row. This model keeps what the
/// user chose and sends it back. Nothing is saved from here: the save step comes next.
@MainActor
@Observable
public final class YnabImportModel: Identifiable {
	public enum Step: Int, CaseIterable, Equatable { case basics, accounts, categories, review }

	public private(set) var step = Step.basics
	public var name = YnabWords.defaultName
	public private(set) var currencies: [CurrencyOption] = []
	public private(set) var currencyCode = ""
	public private(set) var numberStyle = NumberStyle.commaDot
	public private(set) var dateOrder: CsvDateFormat?
	public private(set) var confirmCurrency = false
	public private(set) var accountKinds: [String: NewAccountKind] = [:]
	public private(set) var income = YnabIncomeAnswer.unanswered
	public private(set) var paymentChoices: [YnabSource: Bool] = [:]
	public private(set) var hidden: Set<YnabSource> = []
	public private(set) var incomeGroupName = "Income"
	public private(set) var incomeCategoryName = "Income"
	public private(set) var preview: YnabPreview?
	public private(set) var problem: String?
	public private(set) var isLoading = false
	public private(set) var isStale = false
	public private(set) var isCreating = false
	public let fileNames: [String]

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let library: any BudgetLibrary
	@ObservationIgnored private let files: [YnabFile]
	@ObservationIgnored private let readToday: () -> String
	@ObservationIgnored private let debounce: Duration
	@ObservationIgnored private let answered: (@MainActor (YnabRequest, String) async -> Void)?
	@ObservationIgnored private let cancelled: (@MainActor () -> Void)?
	@ObservationIgnored private var refreshTask: Task<Void, Never>?
	@ObservationIgnored private var generation = 0

	public init(
		workspace: WorkspaceModel,
		library: any BudgetLibrary,
		files: [YnabFile],
		today: @autoclosure @escaping () -> String = WorkspaceModel.today(),
		debounce: Duration = .milliseconds(200),
		answered: (@MainActor (YnabRequest, String) async -> Void)? = nil,
		cancelled: (@MainActor () -> Void)? = nil
	) {
		self.workspace = workspace
		self.library = library
		self.files = files
		readToday = today
		self.debounce = debounce
		self.answered = answered
		self.cancelled = cancelled
		fileNames = files.map(\.name)
	}

	public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

	public var format: MoneyFormat {
		let option = currencies.first { $0.code == currencyCode }
		return MoneyFormat(
			NumberFormat(currency: currencyCode.isEmpty ? nil : currencyCode, style: numberStyle, hideDecimals: false),
			currency: option.map {
				Currency(code: $0.code, name: $0.name, symbol: $0.symbol, decimalPlaces: $0.decimalPlaces, numberFormat: $0.numberStyle, symbolFirst: true)
			}
		)
	}

	// MARK: Loading and the basics

	public func load() async {
		do {
			currencies = try await library.currencies()
		} catch {
			problem = message(for: error)
			return
		}
	}

	/// There is no default: nothing is read until the user picks one (YNAB-3.1). It also picks the number style the currency usually uses, which the user can change after.
	public func choose(currency code: String) {
		guard let currency = currencies.first(where: { $0.code == code }) else { return }
		currencyCode = currency.code
		numberStyle = currency.numberStyle
		confirmCurrency = false
		changed()
	}

	public func choose(numberStyle style: NumberStyle) {
		numberStyle = style
		confirmCurrency = false
		changed()
	}

	public func choose(dateOrder order: CsvDateFormat) {
		dateOrder = order
		changed()
	}

	public func confirmDifferentCurrency() {
		confirmCurrency = true
		changed()
	}

	// MARK: Steps

	public func back() {
		guard let previous = Step(rawValue: step.rawValue - 1) else { return }
		step = previous
		problem = nil
	}

	public func next() {
		guard canContinue, let following = Step(rawValue: step.rawValue + 1) else { return }
		step = following
		problem = nil
	}

	public var blockers: [YnabBlocker] { preview?.blockers ?? [] }

	public var refusedRows: [CsvRefusal] { preview?.refused ?? [] }

	/// IMP-8.4, one line per warning and account, in the wording the core gives.
	public var accountWarnings: [String] {
		(preview?.accounts ?? []).flatMap { line in line.warnings.map { "\(line.name): \($0)" } }
	}

	public var canContinue: Bool {
		guard preview != nil, !isStale, !isLoading, !isCreating else { return false }
		switch step {
		case .basics:
			return !name.trimmingCharacters(in: .whitespaces).isEmpty
				&& currencies.contains { $0.code == currencyCode }
				&& !blockers.contains { $0.stopsBasics }
		case .accounts:
			return !blockers.contains { if case .accountTypes = $0 { true } else { false } }
		case .categories:
			return !blockers.contains { $0.stopsCategories }
		case .review:
			return false
		}
	}

	public var canCreate: Bool {
		guard step == .review, let preview, !isStale, !isLoading, !isCreating, workspace.phase != .working else { return false }
		return preview.blockers.isEmpty && preview.summary.imported > 0
	}

	// MARK: Accounts

	public func setKind(_ kind: NewAccountKind?, for account: String) {
		accountKinds[account] = kind
		changed()
	}

	/// Sets only the lines the core proposes a type for, which is a credit card from evidence (YNAB-4.3).
	public func acceptSuggested() {
		guard let preview else { return }
		for line in preview.accounts where accountKinds[line.name] == nil {
			if let proposed = line.proposed { accountKinds[line.name] = proposed }
		}
		changed()
	}

	public var hasSuggestions: Bool {
		preview?.accounts.contains { $0.proposed != nil && accountKinds[$0.name] == nil } == true
	}

	// MARK: Categories

	public func setIncomeGroupName(_ text: String) {
		incomeGroupName = text
		changed()
	}

	public func setIncomeCategoryName(_ text: String) {
		incomeCategoryName = text
		changed()
	}

	public func answerIncome(_ answer: YnabIncomeAnswer) {
		income = answer
		changed()
	}

	/// What the line will do: the user's choice, else what the core selected.
	public func leavesOut(_ line: YnabCategoryLine) -> Bool {
		paymentChoices[line.source] ?? (line.placement == .notImported)
	}

	public func setLeavesOut(_ line: YnabCategoryLine, _ leaves: Bool) {
		paymentChoices[line.source] = leaves
		changed()
	}

	public func setHidden(_ source: YnabSource, _ hide: Bool) {
		if hide { hidden.insert(source) } else { hidden.remove(source) }
		changed()
	}

	public var paymentLines: [YnabCategoryLine] {
		preview?.categories.filter { $0.paymentStructure || $0.paymentProposal } ?? []
	}

	public var inactiveLines: [YnabCategoryLine] {
		preview?.categories.filter { $0.noActivity && $0.placement != .notImported && $0.placement != .notCreated } ?? []
	}

	// MARK: Asking the core

	private func changed() {
		guard !currencyCode.isEmpty else { return }
		generation += 1
		isStale = true
		problem = nil
		refreshTask?.cancel()
		let wait = debounce
		refreshTask = Task { [weak self] in
			try? await Task.sleep(for: wait)
			guard !Task.isCancelled else { return }
			await self?.refreshPreview()
		}
	}

	/// Waits for the recount after the last change.
	public func settle() async {
		await refreshTask?.value
		if isStale { await refreshPreview() }
	}

	private var today: String { readToday() }

	private var request: YnabRequest {
		return YnabRequest(
			files: files,
			format: NumberFormat(currency: currencyCode.isEmpty ? nil : currencyCode, style: numberStyle, hideDecimals: false),
			dateOrder: dateOrder,
			confirmCurrency: confirmCurrency,
			accountTypes: accountKinds.sorted { $0.key < $1.key }.map { YnabAccountType(account: $0.key, kind: $0.value) },
			income: income,
			payment: paymentChoices.map { YnabPaymentChoice(source: $0.key, notImported: $0.value) },
			hidden: hidden.sorted { ($0.group, $0.category) < ($1.group, $1.category) },
			incomeGroupName: incomeGroupName.trimmingCharacters(in: .whitespaces),
			incomeCategoryName: incomeCategoryName.trimmingCharacters(in: .whitespaces),
			today: today
		)
	}

	private func refreshPreview() async {
		guard !currencies.isEmpty, !currencyCode.isEmpty else { return }
		generation += 1
		let mine = generation
		isLoading = true
		problem = nil
		defer { if mine == generation { isLoading = false } }
		do {
			let shown = try await library.ynabPreview(request)
			guard mine == generation else { return }
			preview = shown
			adopt(shown)
			isStale = false
		} catch {
			guard mine == generation else { return }
			problem = message(for: error)
		}
	}

	/// Keeps the user's choices through a recount. An income answer for a category the question no longer lists is asked again (YNAB-4.2).
	private func adopt(_ shown: YnabPreview) {
		guard !shown.blockers.contains(where: \.readsNothing) else { return }
		let accounts = Set(shown.accounts.map(\.name))
		accountKinds = accountKinds.filter { accounts.contains($0.key) }
		switch income {
		case .unanswered, .noneOfThese:
			break
		case .pick(let source):
			if shown.incomeQuestion?.candidates.contains(source) != true { income = .unanswered }
		}
		let sources = Set(shown.categories.map(\.source))
		hidden = hidden.filter { sources.contains($0) }
		paymentChoices = paymentChoices.filter { sources.contains($0.key) }
	}

	// MARK: Create

	/// Closes this sheet and hands on the answers, for the budget to be read and saved.
	public func create() async {
		guard canCreate else { return }
		isCreating = true
		defer { isCreating = false }
		let (request, name) = (request, name.trimmingCharacters(in: .whitespaces))
		workspace.ynabImport = nil
		if let answered { await answered(request, name) } else { await workspace.startImport(ofYnab: request, named: name) }
	}

	/// Closes the sheet with nothing created.
	public func cancel() {
		refreshTask?.cancel()
		workspace.ynabImport = nil
		cancelled?()
	}

	private func message(for error: any Error) -> String {
		if case FfiError.Internal = error { return YnabWords.bug }
		return switch ErrorPresentation(error, during: .importingYnab) {
		case .inline(let text): text
		case .alert(let alert): [alert.title + ".", alert.message].compactMap(\.self).joined(separator: " ")
		default: YnabWords.unreadable
		}
	}
}

extension YnabBlocker {
	/// Everything the first step answers: how the files are read and what the budget uses.
	var stopsBasics: Bool {
		switch self {
		case .dateOrder, .decimalMark, .nothingReadable, .currency: true
		case .accountTypes, .income, .names: false
		}
	}

	/// A preview with one of these has read no rows, so it lists no accounts or categories and says nothing about the user's choices.
	var readsNothing: Bool {
		switch self {
		case .dateOrder, .decimalMark, .nothingReadable: true
		case .currency, .accountTypes, .income, .names: false
		}
	}

	var stopsCategories: Bool {
		switch self {
		case .income, .names: true
		default: false
		}
	}
}
