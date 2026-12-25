import Foundation
import Testing
import VeritasKit
@testable import VeritasMacUI

/// The backup-failed and snapshot notices' Show Settings opens Settings on
/// Backups at the control the notice is about, not on the first pane.
@MainActor
struct BackupNoticeSettingsTests {
	@Test func showSettingsLandsInBackups() async throws {
		for target in [WorkspaceView.backupNoticeTarget, WorkspaceView.snapshotNoticeTarget] {
			let entry = try #require(SettingsCatalog.entries().first { $0.target == target }, "\(target) is a control Settings can open")
			#expect(entry.group == .backups, "\(target)")

			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.showSettings(target: target)
			#expect(workspace.isSettingsShown, "\(target)")
			#expect(workspace.settingsTarget == target)
		}
	}
}
