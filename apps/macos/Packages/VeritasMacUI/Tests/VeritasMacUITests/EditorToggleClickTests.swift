import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A report editor's toggle is where accessibility says it is, so VoiceOver's cursor and a
/// click on that spot both reach the box.
@MainActor
@Suite(.serialized, .processGlobals)
struct EditorToggleClickTests {
	@Observable final class Flag {
		var isOn = true
	}

	@Test func aClickWhereAccessibilityPutsTheToggleFlipsIt() async throws {
		let flag = Flag()
		let window = TakeoverWindow(size: CGSize(width: 420, height: 120)) {
			EditorToggle("Show the balance", identifier: "probe.toggle", isOn: Binding(get: { flag.isOn }, set: { flag.isOn = $0 }))
				.frame(width: 360)
				.padding()
		}
		defer { window.close() }
		await window.settle(0.3)
		let element = try #require(try await ConfirmButtonPressTests.find("probe.toggle", in: window) as? any NSAccessibilityElementProtocol)
		let frame = element.accessibilityFrame()
		#expect(frame.width < 60, "the toggle's own frame, not its row: \(frame)")
		window.click(try await window.middle(of: "probe.toggle"))
		#expect(await window.until(5) { !flag.isOn }, "a click there turns it off")
	}

	@Test func aClickOnFollowsTheMonthFlipsIt() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let dashboard = DashboardModel(workspace: workspace)
			await dashboard.load()
			let card = try #require(dashboard.sheet?.cards.first { $0.kind == .spending })
			let editor = CardEditorModel(workspace: workspace, card: card, kind: .spending)
			await editor.load()
			#expect(editor.config.spending?.live ?? true, "the stub's Spending card follows the month")
			let window = TakeoverWindow(size: CGSize(width: Size.dialogLarge, height: Size.dialogLargeHeight)) {
				CardEditor(model: editor, reports: []) { _ in true }
			}
			defer { window.close() }
			await window.settle(0.5)
			let element = try #require(try await ConfirmButtonPressTests.find("cardEditor.live", in: window) as? any NSAccessibilityElementProtocol)
			#expect(element.accessibilityFrame().width < 60, "the switch's own frame, not its row: \(element.accessibilityFrame())")
			window.click(try await window.middle(of: "cardEditor.live"))
			#expect(await window.until(5) { editor.config.spending?.live == false }, "a click there stops it following the month")
		}
	}
}
