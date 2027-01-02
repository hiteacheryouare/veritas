import Foundation
import VeritasKit

enum SettingsGroup: String, CaseIterable, Identifiable {
	case appearance
	case sidebar
	case budget
	case dates
	case nudges
	case backups
	case importExport
	case magicMoney

	var id: String { rawValue }

	var symbol: String {
		switch self {
		case .appearance: "paintpalette"
		case .sidebar: "sidebar.left"
		case .budget: "tray.full"
		case .dates: "calendar"
		case .nudges: "party.popper"
		case .backups: "externaldrive"
		case .importExport: "arrow.left.arrow.right"
		case .magicMoney: MagicMoneyWords.symbol
		}
	}

	var title: String {
		switch self {
		case .appearance: "Appearance"
		case .sidebar: "Sidebar"
		case .budget: "Budget screen"
		case .dates: "Dates & numbers"
		case .nudges: "Celebrations & nudges"
		case .backups: "Backups"
		case .importExport: "Import & export"
		case .magicMoney: MagicMoneyWords.title
		}
	}

	var summary: String {
		switch self {
		case .appearance: "Light, dark or match the system, the accent color, the app icon and the seasonal touches."
		case .sidebar: "Which sections show, their order, and the screen a budget opens on."
		case .budget: "The month it opens on, its columns, row density, groups and hidden envelopes."
		case .dates: "Currency, number format, date format, the first day of the week and the fiscal year."
		case .nudges: "Medals, postmarks, punched gift cards, bill reminders, how much help the screens show, and the tour."
		case .backups: "Backup folder, schedule, snapshots, and the budgets this Mac keeps a copy of."
		case .importExport: "Bring a budget in from another app, or save this one in another format."
		case .magicMoney: "Whether AI apps on this Mac can read this budget."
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

	/// The symbol's two controls only exist while the budget has a currency, and the folder's row while its folder can be watched.
	static func entries(format: MoneyFormat = MoneyFormat(), hasCurrency: Bool = true, hasFolder: Bool = true) -> [SettingsEntry] { [
		SettingsEntry(group: .backups, title: "Backup folder", keywords: "location directory path choose where save copy", target: "backups.folder"),
		SettingsEntry(group: .backups, title: "Default backup folder", keywords: "location directory path choose where every budget all", target: "backups.defaultFolder"),
		SettingsEntry(group: .backups, title: "Backup schedule", keywords: "frequency automatic daily weekly off often", target: "backups.schedule"),
		SettingsEntry(group: .backups, title: "Last backup", keywords: "when date time recent latest", target: "backups.last"),
		SettingsEntry(group: .backups, title: "Back Up Now", keywords: "run manual save copy export", target: "backups.now"),
		SettingsEntry(group: .backups, title: "Hourly snapshots", keywords: "retention keep history how many", target: "snapshots.hourly"),
		SettingsEntry(group: .backups, title: "Daily snapshots", keywords: "retention keep history how many", target: "snapshots.daily"),
		SettingsEntry(group: .backups, title: "Monthly snapshots", keywords: "retention keep history how many", target: "snapshots.monthly"),
		SettingsEntry(group: .backups, title: "Days to keep snapshots taken before changes", keywords: "retention operation undo history delete prune", target: "snapshots.operationDays"),
		SettingsEntry(group: .backups, title: "Restore a snapshot", keywords: "roll back undo revert previous version recover", target: "snapshots.list"),
		SettingsEntry(group: .backups, title: "Budgets on this Mac", keywords: "storage working copies budgets files disk space size delete remove finder location path", target: "backups.budgets"),
		SettingsEntry(group: .backups, title: BackupWords.Storage.watchTitle, keywords: "sync icloud dropbox drive shared second another mac copies conflict watching", target: "backups.watchFolder"),
		SettingsEntry(group: .importExport, title: "Import from Actual", keywords: "open load bring migrate budget file zip", target: "importExport.actual"),
		SettingsEntry(group: .importExport, title: "Import from YNAB", keywords: "open load bring migrate budget file plan register csv", target: "importExport.ynab"),
		SettingsEntry(group: .importExport, title: "Import a bank file", keywords: "ofx qif qfx statement transactions download", target: "importExport.bankFile"),
		SettingsEntry(group: .importExport, title: "Import a CSV from another app", keywords: "mint monarch copilot spreadsheet transactions", target: "importExport.appCsv"),
		SettingsEntry(group: .importExport, title: "CSV mappings", keywords: "columns saved presets map", target: "importExport.mappings"),
		SettingsEntry(group: .importExport, title: "Export to Actual", keywords: "save send budget file leave zip", target: "importExport.exportActual"),
		SettingsEntry(group: .importExport, title: "Export as YNAB CSV", keywords: "save send leave plan register", target: "importExport.exportYnab"),
		SettingsEntry(group: .importExport, title: "Export as OFX", keywords: "save send bank quicken money", target: "importExport.exportOfx"),
		SettingsEntry(group: .importExport, title: "Export as CSV", keywords: "save spreadsheet excel numbers zip", target: "importExport.exportCsv"),
		SettingsEntry(group: .importExport, title: "Export as JSON", keywords: "save data developer machine readable", target: "importExport.exportJson"),
		SettingsEntry(group: .appearance, title: "Appearance", keywords: "theme light dark mode system color night", target: "appearance.mode"),
		SettingsEntry(group: .appearance, title: "Accent", keywords: "color colour tint theme indigo cerulean pine graphite", target: "appearance.accent"),
		SettingsEntry(group: .appearance, title: AppIconWords.title, keywords: "dock icon logo", target: "appearance.appIcon"),
		SettingsEntry(group: .appearance, title: AppIconWords.searchTitle(.veritas), keywords: "app dock icon logo standard default match accent", target: AppIconCategory.veritas.settingsTarget),
		SettingsEntry(group: .appearance, title: AppIconWords.searchTitle(.pictures), keywords: "app dock icon pixel ledger night deposit receipt envelope", target: AppIconCategory.pictures.settingsTarget),
		SettingsEntry(group: .appearance, title: AppIconWords.searchTitle(.coins), keywords: "app dock icon coin penny copper nickel dime quarter half golden dollar", target: AppIconCategory.coins.settingsTarget),
		SettingsEntry(group: .appearance, title: AppIconWords.searchTitle(.bankNotes), keywords: "app dock icon bank note banknote bill cash money uv dollar euro pound sterling yen rupee franc swiss australian us kingfisher bird river ship wave swan wattle dandelion torch quill eagle blossom fort arch", target: AppIconCategory.bankNotes.settingsTarget),
		SettingsEntry(group: .appearance, title: SeasonalWords.masterTitle, keywords: "seasonal holiday frost snowflake december christmas tree hanukkah dreidel eid crescent winter spring summer season coin new year july 4 independence firework fireworks autumn fall leaves halloween pumpkin wrapped ribbon month end corner birthday anniversary decoration", target: "appearance.seasonal"),
		SettingsEntry(group: .appearance, title: SeasonalWords.pretendTitle, keywords: "advanced pretend date day seasonal preview test december halloween autumn new year birthday", target: "appearance.pretend"),
		SettingsEntry(group: .sidebar, title: "Sidebar sections", keywords: "hide show order reorder move rearrange navigation", target: "sidebar.sections"),
		SettingsEntry(group: .sidebar, title: "Start on", keywords: "start screen open opens first home default launch landing", target: "sidebar.startScreen"),
		SettingsEntry(group: .budget, title: "Open on", keywords: "month default current last viewed remember start", target: "budget.defaultMonth"),
		SettingsEntry(group: .budget, title: "Show the Spent column", keywords: "columns activity spending hide", target: "budget.showsSpent"),
		SettingsEntry(group: .budget, title: "Show progress bars", keywords: "columns drain bars hide visual", target: "budget.showsBars"),
		SettingsEntry(group: .budget, title: "Dense rows", keywords: "compact tight spacing size small smaller row height density", target: "layout.dense"),
		SettingsEntry(group: .budget, title: "Start with groups collapsed", keywords: "fold collapse expand groups closed", target: "budget.groupsCollapsed"),
		SettingsEntry(group: .budget, title: "Show hidden envelopes", keywords: "hide archive reveal visible", target: "budget.hidden"),
		SettingsEntry(group: .dates, title: "Currency", keywords: "money symbol dollar euro yen pound code format ofx", target: "budget.currency"),
		SettingsEntry(group: .dates, title: "Number format", keywords: "decimal comma dot period thousands separator grouping digits apostrophe space indian lakh format", target: "budget.numberFormat"),
		SettingsEntry(group: .dates, title: "Hide decimal places", keywords: "decimal fraction cents round whole numbers format", target: "budget.hideDecimals"),
		SettingsEntry(group: .dates, title: "Symbol position", keywords: "currency symbol before after left right side sign format", target: "budget.symbolPosition"),
		SettingsEntry(group: .dates, title: "Add space between amount and symbol", keywords: "currency symbol gap spacing padding format", target: "budget.symbolSpace"),
		SettingsEntry(group: .dates, title: "Date format", keywords: "day month year order iso slash write", target: "dates.format"),
		SettingsEntry(group: .dates, title: "First day of the week", keywords: "week start monday sunday saturday calendar", target: "dates.weekStart"),
		SettingsEntry(group: .dates, title: "Fiscal year starts in", keywords: "fiscal financial year start month reports quarter", target: "dates.fiscalYear"),
		SettingsEntry(group: .nudges, title: celebrateTitle(format: format), keywords: "ring check weave woven lines animation motion zero assigned celebration", target: "budget.celebrate"),
		SettingsEntry(group: .nudges, title: Celebrations.monthCoveredTitle, keywords: "glow drain bar overspent covered month celebration animation", target: "nudges.monthCovered"),
		SettingsEntry(group: .nudges, title: Celebrations.goalReachedTitle, keywords: "goal reached target ring medal celebration animation", target: "nudges.goalReached"),
		SettingsEntry(group: .nudges, title: Celebrations.loanPaidOffTitle, keywords: "loan debt paid off postmark bill celebration animation", target: "nudges.loanPaidOff"),
		SettingsEntry(group: .nudges, title: Celebrations.giftCardSpentTitle, keywords: "gift card spent used up empty punch punched holes celebration animation", target: "nudges.giftCardSpent"),
		SettingsEntry(group: .nudges, title: "Bill reminders", keywords: "remind me about bills payments scheduled transactions due soon upcoming missed notification banner reminder nudge", target: "nudges.bills"),
		SettingsEntry(group: .nudges, title: "Explanations and hints", keywords: "help experience beginner new expert tips explain what's this info hint frequency", target: "nudges.experience"),
		SettingsEntry(group: .nudges, title: "Show Tour", keywords: "walkthrough guide coach marks help intro replay tutorial", target: "nudges.tour"),
		SettingsEntry(group: .nudges, title: "Reset All Hints", keywords: "tour coach marks tips first time show again onboarding", target: "nudges.hints"),
		SettingsEntry(group: .magicMoney, title: MagicMoneyWords.accessToggle, keywords: "magic money ai assistant apps claude chatgpt mcp share access connect read", target: "magicMoney.access")
	].filter { hasCurrency || !($0.target == "budget.symbolPosition" || $0.target == "budget.symbolSpace") }
	.filter { hasFolder || $0.target != "backups.watchFolder" } }

	/// Every word of the query has to start a word in an entry's title, keywords or group.
	/// Groups match on their own name and summary too, and open to their top.
	static func search(_ query: String, groups: [SettingsGroup], format: MoneyFormat = MoneyFormat(), hasCurrency: Bool = true, hasFolder: Bool = true) -> [SettingsResult] {
		let words = fold(query).split(separator: " ").map(String.init)
		guard !words.isEmpty else { return [] }
		let shown = Set(groups)
		let groupHits = groups.filter { group in
			let haystack = fold("\(group.title) \(group.summary)").split(separator: " ")
			return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
		}
		.map { SettingsResult(group: $0, title: $0.title, target: nil) }
		let entryHits = entries(format: format, hasCurrency: hasCurrency, hasFolder: hasFolder).filter { entry in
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
