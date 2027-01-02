import AppKit
import Testing
import VeritasDesign
@testable import VeritasMacUI

@MainActor
@Suite(.serialized, .processGlobals)
struct AccentCaretTests {
	@Test func aFieldIsStyledAsItTakesTheKeysAndAgainWhenTheAccentChanges() async throws {
		_ = NSApplication.shared
		defer { AccentSelection.shared.choice = .default }
		AccentSelection.shared.choice = .preset(.graphite)
		AccentTint.install()
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		let note = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
		window.contentView?.addSubview(note)
		window.makeFirstResponder(note)
		NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
		#expect(rgb(note.insertionPointColor) == rgb(ColorToken.accent.nsColor), "styled before anything is typed")

		let graphite = note.insertionPointColor
		window.makeFirstResponder(nil)
		AccentSelection.shared.choice = .default
		for _ in 0..<100 where note.insertionPointColor == graphite {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(rgb(note.insertionPointColor) == rgb(ColorToken.accent.nsColor), "a note editor that lost the keys is restyled too")
	}

	private func rgb(_ color: NSColor?) -> [Int] {
		guard let color = color?.usingColorSpace(.sRGB) else { return [] }
		return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
	}
}
