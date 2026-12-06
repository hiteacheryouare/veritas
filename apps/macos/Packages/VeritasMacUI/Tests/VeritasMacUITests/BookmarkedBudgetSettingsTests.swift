import Foundation
import Testing
import VeritasKit
@testable import VeritasMacUI

struct BookmarkedBudgetSettingsTests {
	@Test func forgettingABudgetDropsItsSettingsAndLeavesAnotherBudgetsAlone() throws {
		let suite = "veritas-settings-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = BookmarkedBudgetSettings(defaults: defaults)
		let gone = URL(filePath: "/tmp/budgets/gone", directoryHint: .isDirectory)
		let kept = URL(filePath: "/tmp/budgets/kept", directoryHint: .isDirectory)
		var packet = StatementPacket.standard()
		packet.addPreface()
		for budget in [gone, kept] {
			settings.setBackupSchedule(.weekly, for: budget)
			settings.setCollapsedGroups(["housing"], for: budget)
			settings.setPins([.goal(id: "g")], for: budget)
			settings.setStatementPacket(packet, for: budget, year: 2026)
		}

		settings.forget(gone)

		#expect(settings.backupSchedule(for: gone) == .off)
		#expect(settings.collapsedGroups(for: gone).isEmpty)
		#expect(settings.pins(for: gone).isEmpty)
		#expect(settings.statementPacket(for: gone, year: 2026) == nil)
		#expect(settings.backupSchedule(for: kept) == .weekly)
		#expect(settings.collapsedGroups(for: kept) == ["housing"])
		#expect(settings.pins(for: kept) == [.goal(id: "g")])
		#expect(settings.statementPacket(for: kept, year: 2026) == packet)
	}
}
