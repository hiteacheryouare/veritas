import AppKit
import SwiftUI
import Testing

/// A window that is never shown, for reading what VoiceOver would say on a Mac with nobody at it.
@MainActor
final class UnshownWindow {
	let window: NSWindow
	let host: NSView

	init(size: CGSize, @ViewBuilder content: () -> some View) {
		host = NSHostingView(rootView: content().frame(width: size.width, height: size.height))
		window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		window.contentView = host
	}

	func close() { window.close() }

	/// SwiftUI builds its accessibility nodes only for an assistive app, which announces itself with this attribute.
	func element(_ identifier: String) async throws -> NSObject { try await Self.element(identifier, in: host) }

	static func element(_ identifier: String, in host: NSView) async throws -> NSObject {
		let window = try #require(host.window)
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		for _ in 0..<250 {
			host.layoutSubtreeIfNeeded()
			_ = window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: host.bounds.midX, y: host.bounds.midY)))
			if let found = ConfirmButtonPressTests.element(identifier, in: host) { return found }
			try await Task.sleep(for: .milliseconds(20))
		}
		return try #require(nil, "\(identifier) is in the accessibility tree")
	}
}
