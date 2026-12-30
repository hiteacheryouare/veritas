import AppKit
import SwiftUI
import Testing
import VeritasDesign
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
}
