import Testing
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

	@Test func theCurrencyIsFoundByItsNameOrAMoneyWord() {
		for query in ["currency", "euro", "symbol"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "budget.currency" }, Comment(rawValue: query))
		}
	}

	@Test func everyWordHasToMatch() {
		#expect(SettingsCatalog.search("daily nonsense", groups: SettingsGroup.allCases).isEmpty)
	}

	@Test func aGroupNameOpensTheGroup() {
		let results = SettingsCatalog.search("actual", groups: SettingsGroup.allCases)
		#expect(results.first == SettingsResult(group: .actual, title: "Actual", target: nil))
	}

	@Test func wordsMatchAtTheirStartSoAIDoesNotFindDaily() {
		let results = SettingsCatalog.search("ai", groups: SettingsGroup.allCases)
		#expect(results.first?.group == .assistant)
		#expect(!results.contains { $0.target == "snapshots.daily" })
	}

	@Test func hiddenGroupsAreNotSearched() {
		let groups = SettingsGroup.allCases.filter { $0 != .assistant }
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

	@Test func workingCopiesAreFoundByStorageAndByRemoving() {
		for query in ["storage", "remove", "disk space"] {
			#expect(SettingsCatalog.search(query, groups: SettingsGroup.allCases).contains { $0.target == "storage.list" || $0.group == .storage }, Comment(rawValue: query))
		}
	}
}
