import Foundation
import VeritasKit

enum SettingsGroup: String, CaseIterable, Identifiable {
	case appearance
	case budget
	case layout
	case nudges
	case backups
	case storage
	case actual
	case assistant
	case advanced

	var id: String { rawValue }

	var symbol: String {
		switch self {
		case .appearance: "paintpalette"
		case .budget: "tray.full"
		case .layout: "rectangle.3.group"
		case .nudges: "bell"
		case .backups: "externaldrive"
		case .storage: "internaldrive"
		case .actual: "arrow.left.arrow.right"
		case .assistant: "sparkles"
		case .advanced: "gearshape.2"
		}
	}

	var title: String {
		switch self {
		case .appearance: "Appearance"
		case .budget: "Budget behavior"
		case .layout: "Screens & layout"
		case .nudges: "Notifications & nudges"
		case .backups: "Backups"
		case .storage: "Storage"
		case .actual: "Actual"
		case .assistant: "AI"
		case .advanced: "Advanced"
		}
	}

	var summary: String {
		switch self {
		case .budget: "Currency, number format, hidden envelopes and the celebration at $0."
		case .layout: "Dense rows."
		case .nudges: "Replay the tour."
		case .backups: "Backup folder, schedule and snapshots."
		case .storage: "The budget copies this Mac keeps, and removing them."
		case .actual: "Import from and export to Actual."
		case .appearance: "Light, dark or match the system, and the accent color."
		case .assistant: "Let the assistant answer questions about your budget, and let other AI apps read it."
		case .advanced: "Bring back the first-time hints and coach marks."
		}
	}
}

/// One control a search can land on. `target` is the id the control's row carries.
struct SettingsEntry: Identifiable {
	let group: SettingsGroup
	let title: String
	let keywords: String
	let target: String

	var id: String { target }
}

struct SettingsResult: Identifiable, Equatable {
	let group: SettingsGroup
	let title: String
	let target: String?

	var id: String { target ?? "group.\(group.rawValue)" }
}

enum SettingsCatalog {
	static func celebrateTitle(format: MoneyFormat) -> String {
		"Celebrate when To Budget reaches \(format.currency(0))"
	}

	/// The symbol's two controls only exist while the budget has a currency.
	static func entries(format: MoneyFormat = MoneyFormat(), hasCurrency: Bool = true) -> [SettingsEntry] { [
		SettingsEntry(group: .backups, title: "Backup folder", keywords: "location directory path choose where save copy", target: "backups.folder"),
		SettingsEntry(group: .backups, title: "Default backup folder", keywords: "location directory path choose where every budget all", target: "backups.defaultFolder"),
		SettingsEntry(group: .backups, title: "Backup schedule", keywords: "frequency automatic daily weekly off often", target: "backups.schedule"),
		SettingsEntry(group: .backups, title: "Last backup", keywords: "when date time recent latest", target: "backups.last"),
		SettingsEntry(group: .backups, title: "Back up now", keywords: "run manual save copy export", target: "backups.now"),
		SettingsEntry(group: .backups, title: "Hourly snapshots", keywords: "retention keep history how many", target: "snapshots.hourly"),
		SettingsEntry(group: .backups, title: "Daily snapshots", keywords: "retention keep history how many", target: "snapshots.daily"),
		SettingsEntry(group: .backups, title: "Monthly snapshots", keywords: "retention keep history how many", target: "snapshots.monthly"),
		SettingsEntry(group: .backups, title: "Days to keep snapshots taken before changes", keywords: "retention operation undo history delete prune", target: "snapshots.operationDays"),
		SettingsEntry(group: .backups, title: "Restore a snapshot", keywords: "roll back undo revert previous version recover", target: "snapshots.list"),
		SettingsEntry(group: .storage, title: "Working copies on this Mac", keywords: "budgets files disk space size delete remove finder location path", target: "storage.list"),
		SettingsEntry(group: .actual, title: "Import from Actual", keywords: "open load bring migrate budget file", target: "actual.import"),
		SettingsEntry(group: .actual, title: "Export to Actual", keywords: "save send budget file leave", target: "actual.export"),
		SettingsEntry(group: .appearance, title: "Appearance", keywords: "theme light dark mode system color night", target: "appearance.mode"),
		SettingsEntry(group: .appearance, title: "Accent", keywords: "color colour tint theme indigo cerulean pine graphite", target: "appearance.accent"),
		SettingsEntry(group: .budget, title: "Currency", keywords: "money symbol dollar euro yen pound code format ofx", target: "budget.currency"),
		SettingsEntry(group: .budget, title: "Number format", keywords: "decimal comma dot period thousands separator grouping digits apostrophe space indian lakh format", target: "budget.numberFormat"),
		SettingsEntry(group: .budget, title: "Hide decimal places", keywords: "decimal fraction cents round whole numbers format", target: "budget.hideDecimals"),
		SettingsEntry(group: .budget, title: "Symbol position", keywords: "currency symbol before after left right side sign format", target: "budget.symbolPosition"),
		SettingsEntry(group: .budget, title: "Add space between amount and symbol", keywords: "currency symbol gap spacing padding format", target: "budget.symbolSpace"),
		SettingsEntry(group: .budget, title: celebrateTitle(format: format), keywords: "confetti animation burst motion zero assigned party", target: "budget.celebrate"),
		SettingsEntry(group: .budget, title: "Show hidden envelopes", keywords: "hide archive reveal visible", target: "budget.hidden"),
		SettingsEntry(group: .layout, title: "Dense rows", keywords: "compact tight spacing size small smaller row height", target: "layout.dense"),
		SettingsEntry(group: .nudges, title: "Show tour", keywords: "walkthrough guide coach marks help intro replay tutorial", target: "nudges.tour"),
		SettingsEntry(group: .advanced, title: "Reset all hints", keywords: "tour coach marks tips first time show again onboarding", target: "advanced.hints"),
		SettingsEntry(group: .assistant, title: "Answer questions about your budget", keywords: "assistant chat ai llm model on off enable", target: "assistant.toggle"),
		SettingsEntry(group: .assistant, title: "Let AI apps on this Mac read this budget", keywords: "other ai apps claude chatgpt mcp bridge share access connect read", target: "assistant.bridge")
	].filter { hasCurrency || !($0.target == "budget.symbolPosition" || $0.target == "budget.symbolSpace") } }

	/// Every word of the query has to start a word in an entry's title, keywords or group.
	/// Groups match on their own name and summary too, and open to their top.
	static func search(_ query: String, groups: [SettingsGroup], format: MoneyFormat = MoneyFormat(), hasCurrency: Bool = true) -> [SettingsResult] {
		let words = fold(query).split(separator: " ").map(String.init)
		guard !words.isEmpty else { return [] }
		let shown = Set(groups)
		let groupHits = groups.filter { group in
			let haystack = fold("\(group.title) \(group.summary)").split(separator: " ")
			return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
		}
		.map { SettingsResult(group: $0, title: $0.title, target: nil) }
		let entryHits = entries(format: format, hasCurrency: hasCurrency).filter { entry in
			guard shown.contains(entry.group) else { return false }
			let haystack = fold("\(entry.title) \(entry.keywords) \(entry.group.title)").split(separator: " ")
			return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
		}
		.map { SettingsResult(group: $0.group, title: $0.title, target: $0.target) }
		return groupHits + entryHits
	}

	private static func fold(_ text: String) -> String {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
			.trimmingCharacters(in: .whitespaces)
	}
}
