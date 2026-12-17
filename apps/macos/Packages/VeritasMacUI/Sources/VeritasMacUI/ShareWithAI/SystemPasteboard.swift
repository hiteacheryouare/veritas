import AppKit
import VeritasKit

struct SystemPasteboard: TextPasteboard {
	func copy(_ text: String) {
		let pasteboard = NSPasteboard.general
		pasteboard.clearContents()
		pasteboard.setString(text, forType: .string)
	}

	func text() -> String? {
		NSPasteboard.general.string(forType: .string)
	}
}
