import Foundation

enum SettingsGroup: String, CaseIterable, Identifiable {
	case backups
	case actual
	case appearance
	case assistant

	var id: String { rawValue }

	var emoji: String {
		switch self {
		case .backups: "💾"
		case .actual: "🔄"
		case .appearance: "🎨"
		case .assistant: "🤖"
		}
	}

	var title: String {
		switch self {
		case .backups: "Backups"
		case .actual: "Actual"
		case .appearance: "Appearance"
		case .assistant: "AI"
		}
	}

	var summary: String {
		switch self {
		case .backups: "Backup folder, schedule and snapshots."
		case .actual: "Import from and export to Actual."
		case .appearance: "Light, dark or match the system, and the accent color."
		case .assistant: "Let the assistant answer questions about your budget."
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
	static let entries: [SettingsEntry] = [
		SettingsEntry(group: .backups, title: "Backup folder", keywords: "location directory path choose where save copy", target: "backups.folder"),
		SettingsEntry(group: .backups, title: "Backup schedule", keywords: "frequency automatic daily hourly weekly often", target: "backups.schedule"),
		SettingsEntry(group: .backups, title: "Last backup", keywords: "when date time recent latest", target: "backups.last"),
		SettingsEntry(group: .backups, title: "Back up now", keywords: "run manual save copy export", target: "backups.now"),
		SettingsEntry(group: .backups, title: "Hourly snapshots", keywords: "retention keep history how many", target: "snapshots.hourly"),
		SettingsEntry(group: .backups, title: "Daily snapshots", keywords: "retention keep history how many", target: "snapshots.daily"),
		SettingsEntry(group: .backups, title: "Monthly snapshots", keywords: "retention keep history how many", target: "snapshots.monthly"),
		SettingsEntry(group: .backups, title: "Days to keep snapshots taken before changes", keywords: "retention operation undo history delete prune", target: "snapshots.operationDays"),
		SettingsEntry(group: .backups, title: "Restore a snapshot", keywords: "roll back undo revert previous version recover", target: "snapshots.list"),
		SettingsEntry(group: .actual, title: "Import from Actual", keywords: "open load bring migrate budget file", target: "actual.import"),
		SettingsEntry(group: .actual, title: "Export to Actual", keywords: "save send budget file leave", target: "actual.export"),
		SettingsEntry(group: .appearance, title: "Appearance", keywords: "theme light dark mode system color night", target: "appearance.mode"),
		SettingsEntry(group: .appearance, title: "Accent", keywords: "color colour tint theme indigo cerulean pine graphite", target: "appearance.accent"),
		SettingsEntry(group: .assistant, title: "Answer questions about your budget", keywords: "assistant chat ai llm model on off enable", target: "assistant.toggle")
	]

	/// Every word of the query has to start a word in an entry's title, keywords or group.
	/// Groups match on their own name and summary too, and open to their top.
	static func search(_ query: String, groups: [SettingsGroup]) -> [SettingsResult] {
		let words = fold(query).split(separator: " ").map(String.init)
		guard !words.isEmpty else { return [] }
		let shown = Set(groups)
		let groupHits = groups.filter { group in
			let haystack = fold("\(group.title) \(group.summary)").split(separator: " ")
			return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
		}
		.map { SettingsResult(group: $0, title: $0.title, target: nil) }
		let entryHits = entries.filter { entry in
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
