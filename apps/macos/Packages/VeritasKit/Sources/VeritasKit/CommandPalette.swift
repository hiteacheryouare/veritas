import Foundation
import VeritasCore

public enum PaletteCommand: String, CaseIterable, Sendable {
	case addTransaction
	case moveMoney
	case addCard
	case newBill
	case newPaycheck
	case newScheduledTransaction
	case manageTags
	case connectAIApp
	case copySnapshot
	case pasteAIReply
	case reviewSuggestions
	case newBudget
	case openBudget
	case importActual
	case importYnab
	case importBankFile
	case importAppCsv
	case csvMappings
	case renameBudget
	case watchFolder
	case checkBudget
	case upgrade
	case closeBudget

	public var title: String {
		switch self {
		case .addTransaction: "Add Transaction"
		case .moveMoney: "Move Money"
		case .addCard: WalletWords.addCard
		case .newBill: "New Bill"
		case .newPaycheck: "New Paycheck"
		case .newScheduledTransaction: "New Scheduled Transaction"
		case .manageTags: "Manage Tags"
		case .connectAIApp: "Connect an AI App"
		case .copySnapshot: "Copy a Snapshot for an AI App"
		case .pasteAIReply: "Paste an AI Reply"
		case .reviewSuggestions: "Review Suggestions"
		case .newBudget: "New Budget"
		case .openBudget: "Open Budget"
		case .importActual: "Import from Actual"
		case .importYnab: "Import from YNAB"
		case .importBankFile: "Import a Bank File"
		case .importAppCsv: "Import a CSV from Another App"
		case .csvMappings: "Saved CSV Mappings"
		case .renameBudget: "Rename Budget"
		case .watchFolder: "Watch Budget Folder"
		case .checkBudget: "Check Budget for Problems"
		case .upgrade: "Upgrade to Veritas Features"
		case .closeBudget: "Close Budget"
		}
	}

	/// Other words that find the command: earlier titles and the names people
	/// reach for. Matching folds case, so a title that only changed casing needs none.
	public var keywords: [String] {
		switch self {
		case .moveMoney: ["Transfer"]
		case .addCard: [CardKind.gift, .transit, .credit, .debit].map(WalletWords.kind)
		case .newPaycheck: ["New Income"]
		case .newScheduledTransaction: ["Schedule a Payment", "One-Time Payment"]
		case .connectAIApp: ["MCP"]
		case .copySnapshot: ["Copy snapshot for AI", "Share with an AI", "Export for AI"]
		case .pasteAIReply: ["Paste a reply"]
		case .reviewSuggestions: ["Proposals"]
		case .watchFolder: ["Watch Folder for Copies"]
		case .checkBudget: ["Budget check", "Integrity report"]
		default: []
		}
	}

	public var isAboutTheBudgetFile: Bool {
		switch self {
		case .newBudget, .openBudget, .importActual, .importYnab, .importBankFile, .importAppCsv, .csvMappings,
			.renameBudget, .watchFolder, .checkBudget, .upgrade, .closeBudget:
			true
		default: false
		}
	}

	/// The sheet the command opens, when it opens one rather than going somewhere.
	public var sheet: WorkspaceSheet? {
		switch self {
		case .addTransaction: .addTransaction
		case .moveMoney: .moveMoney
		case .manageTags: .manageTags
		default: nil
		}
	}
}

public struct PaletteItem: Hashable, Identifiable, Sendable {
	public enum Target: Hashable, Sendable {
		case go(Destination)
		case card(id: String)
		case cardAction(id: String, CardMoneyModel.Action)
		case perform(PaletteCommand)
	}

	public let title: String
	public let detail: String?
	public let target: Target
	public var keywords: [String] = []
	/// An account that's a gift or transit card, which has the Wallet's symbol.
	public var isCard = false
	/// The title it's listed under, which finds it as well as its own.
	var under: String?

	public var id: Target { target }
}

/// Everything ⌘K can reach, and the matching for what's typed into it.
public struct PaletteIndex: Sendable {
	public let items: [PaletteItem]

	public init(accounts: [SidebarAccount], cards: [WalletCard] = [], format: MoneyFormat, canEdit: Bool = true) {
		let commands = PaletteCommand.allCases.map {
			PaletteItem(title: $0.title, detail: $0 == .addTransaction ? "⌘N" : nil, target: .perform($0), keywords: $0.keywords)
		}
		let everyday = commands.filter { if case .perform(let command) = $0.target { !command.isAboutTheBudgetFile } else { false } }
		let budgetFile = commands.filter { !everyday.contains($0) }
		let screens = Screen.allCases.map {
			PaletteItem(title: $0.title, detail: nil, target: .go(.screen($0)), keywords: $0.keywords)
		}
		let registers = CombinedRegister.allCases.map {
			PaletteItem(title: $0.title, detail: nil, target: .go(.combined($0)))
		}
		let named = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
		// A card that goes by its account's name is found on the account's own item.
		let (own, shared) = cards.reduce(into: (own: [WalletCard](), shared: [WalletCard]())) { split, card in
			if let account = card.account, named[account.id] == card.name { split.shared.append(card) } else { split.own.append(card) }
		}
		func withAction(_ item: PaletteItem, _ card: WalletCard?) -> [PaletteItem] {
			guard canEdit, let card, let action = card.mainAction else { return [item] }
			let title = action.menuTitle(for: card.kind).replacing("…", with: "")
			return [item, PaletteItem(title: title, detail: card.name, target: .cardAction(id: card.id, action), keywords: item.keywords, under: item.title)]
		}
		let accountItems = accounts.flatMap { account in
			let faces = shared.filter { $0.account?.id == account.id }
			return withAction(PaletteItem(
				title: account.name, detail: format.amount(account.balance), target: .go(.account(id: account.id)),
				keywords: faces.map { WalletWords.kind($0.kind) },
				isCard: cards.contains { $0.account?.id == account.id && ($0.kind == .gift || $0.kind == .transit) }
			), faces.first)
		}
		let cardItems = own.flatMap {
			withAction(PaletteItem(title: $0.name, detail: WalletWords.kindTitle($0.kind), target: .card(id: $0.id), keywords: [WalletWords.kind($0.kind)]), $0)
		}
		items = everyday + screens + registers + accountItems + cardItems + budgetFile
	}

	/// Title prefix first, then the start of any word, then anywhere in the title,
	/// then every typed word starting a word of the title, then the same for a keyword.
	/// Ties keep the index's order.
	public func results(for query: String) -> [PaletteItem] {
		let needle = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
		guard !needle.isEmpty else { return items }
		return items.enumerated()
			.compactMap { offset, item in Self.rank(of: needle, in: item).map { (rank: $0, offset: offset, item: item) } }
			.sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
			.map(\.item)
	}

	private static func rank(of needle: String, in item: PaletteItem) -> Int? {
		[item.title, item.under].compactMap(\.self).compactMap { rank(of: needle, titled: $0, keywords: item.keywords) }.min()
	}

	private static func rank(of needle: String, titled title: String, keywords: [String]) -> Int? {
		let haystack = fold(title)
		if haystack.hasPrefix(needle) { return 0 }
		if words(haystack).contains(where: { $0.hasPrefix(needle) }) { return 1 }
		if haystack.contains(needle) { return 2 }
		if everyWordStartsAWord(of: needle, in: haystack) { return 3 }
		if keywords.contains(where: { everyWordStartsAWord(of: needle, in: fold($0)) }) { return 4 }
		return nil
	}

	private static func everyWordStartsAWord(of needle: String, in haystack: String) -> Bool {
		let typed = words(needle), candidates = words(haystack)
		return !typed.isEmpty && typed.allSatisfy { word in candidates.contains { $0.hasPrefix(word) } }
	}

	private static func words(_ text: String) -> [Substring] {
		text.split { !$0.isLetter && !$0.isNumber }
	}

	private static func fold(_ text: String) -> String {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
	}
}
