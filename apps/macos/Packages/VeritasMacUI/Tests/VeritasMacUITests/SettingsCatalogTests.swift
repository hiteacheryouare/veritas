import Testing
import VeritasKit
@testable import VeritasMacUI

struct SettingsCatalogTests {
	@Test func aSynonymFindsTheControl() {
		let results = SettingsCatalog.search("dark mode", groups: SettingsGroup.allCases)
		#expect(results.first?.target == "appearance.mode")
	}

	@Test func theAccentIsFoundByItsNameOrAColor() {
		for query in ["accent", "colour", "cerulean"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "appearance.accent" }, Comment(rawValue: query))
		}
	}

	@Test func theAppIconIsFoundByItsNameOrTheDock() {
		for query in ["app icon", "dock"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "appearance.appIcon" }, Comment(rawValue: query))
		}
	}

	@Test(arguments: [("standard icon", AppIconCategory.veritas), ("receipt icon", .pictures), ("penny", .coins), ("bank note", .bankNotes), ("kingfisher", .bankNotes)])
	func anIconIsFoundInItsCategory(_ query: String, _ category: AppIconCategory) {
		#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).first?.target == category.settingsTarget)
	}

	@Test func theCurrencyIsFoundByItsNameOrAMoneyWord() {
		for query in ["currency", "euro", "symbol"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "budget.currency" }, Comment(rawValue: query))
		}
	}

	@Test(arguments: [("working copies", "backups.budgets"), ("remind me about bills", "nudges.bills")])
	func aRenamedControlIsStillFoundByItsEarlierName(_ query: String, _ target: String) {
		#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == target })
	}

	@Test func tagsAreFoundByTheirNameOrAHashtag() {
		#expect(SettingsCatalog.search("tags", groups: SettingsGroup.allCases).first == SettingsResult(group: .tags, title: TagWords.title, target: nil))
		#expect(SettingsCatalog.search("hashtag", groups: SettingsGroup.allCases).map(\.target) == ["tags.add", "tags.more"])
		#expect(SettingsGroup.tags.target == WorkspaceModel.tagsSettings)
	}

	@Test func everyWordHasToMatch() {
		#expect(SettingsCatalog.search("daily nonsense", groups: SettingsGroup.allCases).isEmpty)
	}

	@Test func aGroupNameOpensTheGroup() {
		let results = SettingsCatalog.search("import export", groups: SettingsGroup.allCases)
		#expect(results.first == SettingsResult(group: .importExport, title: "Import & export", target: nil))
	}

	@Test func wordsMatchAtTheirStartSoAIDoesNotFindDaily() {
		let results = SettingsCatalog.search("ai", groups: SettingsGroup.allCases)
		#expect(results.first?.group == .magicMoney)
		#expect(!results.contains { $0.target == "snapshots.daily" })
	}

	@Test func hiddenGroupsAreNotSearched() {
		let groups = SettingsGroup.allCases.filter { $0 != .magicMoney }
		#expect(SettingsCatalog.search("assistant", groups: groups).isEmpty)
	}

	@Test func searchIgnoresCaseAndAccents() {
		#expect(SettingsCatalog.search("RÉTENTION", groups: SettingsGroup.allCases).contains { $0.target == "snapshots.hourly" })
	}

	@Test func theNumberFormatIsFoundByWhatItChanges() {
		for query in ["decimal", "comma", "thousands", "separator", "format"] {
			let targets = SettingsCatalog.search(query, groups: SettingsGroup.allCases).map(\.target)
			#expect(targets.contains("budget.numberFormat"), Comment(rawValue: query))
		}
		#expect(SettingsCatalog.search("hide decimal", groups: SettingsGroup.allCases).first?.target == "budget.hideDecimals")
	}

	@Test func theSymbolControlsAreFoundWhileTheBudgetHasACurrency() {
		for query in ["symbol", "symbol position", "space symbol"] {
			let targets = SettingsCatalog.search(query, groups: SettingsGroup.allCases).map(\.target)
			#expect(targets.contains("budget.symbolPosition") || targets.contains("budget.symbolSpace"), Comment(rawValue: query))
		}
		#expect(SettingsCatalog.search("symbol position", groups: SettingsGroup.allCases).contains { $0.target == "budget.symbolPosition" })
		#expect(SettingsCatalog.search("add space", groups: SettingsGroup.allCases).contains { $0.target == "budget.symbolSpace" })
	}

	@Test func theSymbolControlsAreNotOfferedWithoutACurrency() {
		let targets = SettingsCatalog.search("symbol", groups: SettingsGroup.allCases, hasCurrency: false).map(\.target)
		#expect(!targets.contains("budget.symbolPosition"))
		#expect(!targets.contains("budget.symbolSpace"))
		#expect(targets.contains("budget.currency"))
	}

	@Test func everyEntryTargetIsUnique() {
		let targets = SettingsCatalog.entries().map(\.target)
		#expect(Set(targets).count == targets.count)
	}

	@Test func workingCopiesAreFoundByStorageAndByRemovingUnderBackups() {
		for query in ["storage", "remove", "disk space"] {
			let hit = SettingsCatalog.search(query, groups: SettingsGroup.allCases).first { $0.target == "backups.budgets" }
			#expect(hit?.group == .backups, Comment(rawValue: query))
		}
	}

	@Test func theFoldersRowIsFoundWhileItsShown() {
		for query in ["watch folder", "icloud", "another mac"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "backups.watchFolder" }, Comment(rawValue: query))
			#expect(!SettingsCatalog.search(query, groups: SettingsGroup.allCases, hasFolder: false).contains { $0.target == "backups.watchFolder" }, Comment(rawValue: query))
		}
	}

	@Test func pretendItsIsFoundUnderAppearanceByItsOldPaneToo() {
		for query in ["pretend", "advanced", "seasonal preview"] {
			let hit = SettingsCatalog.search(query, groups: SettingsGroup.allCases).first { $0.target == "appearance.pretend" }
			#expect(hit?.group == .appearance, Comment(rawValue: query))
		}
	}

	@Test func everyImporterAndExporterIsFoundUnderImportAndExport() {
		let cases: [(String, String)] = [
			("actual", "importExport.actual"), ("ynab", "importExport.ynab"), ("ofx", "importExport.bankFile"),
			("qif", "importExport.bankFile"), ("mint", "importExport.appCsv"), ("export json", "importExport.exportJson"),
			("export ofx", "importExport.exportOfx")
		]
		for (query, target) in cases {
			let hit = SettingsCatalog.search(query, groups: SettingsGroup.allCases).first { $0.target == target }
			#expect(hit?.group == .importExport, Comment(rawValue: query))
		}
	}

	@Test func eachNewAreaIsFoundByWhatPeopleCallIt() {
		let cases: [(String, String)] = [
			("reorder", "sidebar.sections"), ("start screen", "sidebar.startScreen"), ("last viewed", "budget.defaultMonth"),
			("spent column", "budget.showsSpent"), ("collapse", "budget.groupsCollapsed"), ("monday", "dates.weekStart"),
			("iso", "dates.format"), ("fiscal", "dates.fiscalYear"), ("confetti", "budget.celebrate"),
			("bill reminder", "nudges.bills"), ("beginner", "nudges.experience")
		]
		for (query, target) in cases {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == target }, Comment(rawValue: query))
		}
	}
}
