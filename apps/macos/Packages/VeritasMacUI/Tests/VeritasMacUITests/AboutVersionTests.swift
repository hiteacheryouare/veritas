import AppKit
import SwiftUI
import Testing
@testable import VeritasMacUI

@MainActor
struct AboutVersionTests {
	@Test func anAlphaVersionFitsOnOneLineInTheAboutWindow() throws {
		let about = AboutView(icon: NSImage(), version: "1.0.0-alpha-4", build: "4")
		let drawn = try DrawnText.texts(in: about, size: CGSize(width: 340, height: 420))
		#expect(drawn.contains("Version 1.0.0-alpha-4 (4)"), "\(drawn)")
	}
}
