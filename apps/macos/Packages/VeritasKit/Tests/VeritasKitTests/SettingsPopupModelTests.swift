import Foundation
import Testing
@testable import VeritasKit

@MainActor
struct SettingsPopupModelTests {
	@Test func goingToSettingsOpensThePopupAndKeepsThePage() async {
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: AccountsFakeSession()), format: MoneyFormat())
		await workspace.reopen(directory: URL(filePath: "/tmp/budget"))
		workspace.go(to: .screen(.bills))
		workspace.go(to: .screen(.settings))
		#expect(workspace.isSettingsShown)
		#expect(workspace.destination == .screen(.bills))
	}
}
