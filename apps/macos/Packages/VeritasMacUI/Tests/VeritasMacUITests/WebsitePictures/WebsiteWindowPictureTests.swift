import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The pictures that need a real window on screen: the app's own window, one per picture and appearance,
/// and the views with an accent button or a switch, one window each.
/// `VERITAS_PICTURES_ON_SCREEN=1 VERITAS_PICTURES=all swift test --filter WebsiteWindowPictureTests`.
/// Without `VERITAS_PICTURES_ON_SCREEN` it opens nothing and only prints what it would open.
@MainActor
@Suite(.serialized, .processGlobals)
struct WebsiteWindowPictureTests {
	struct Window: Sendable, CustomTestStringConvertible {
		let name: String
		let screen: Screen
		var appearances: [Picture.Appearance] = [.light, .dark]
		var prepare: @MainActor @Sendable (ScreenPicture.Stage) async throws -> Void = { _ in }

		var testDescription: String { name }
	}

	nonisolated static let windows: [Window] = [
		Window(name: "window", screen: .budget),
		Window(name: "wallet", screen: .wallet),
		Window(name: "accounts", screen: .accounts),
		Window(name: "bills", screen: .bills),
		Window(name: "bills-calendar", screen: .bills) { stage in
			try await stage.choose(segment: 1, of: "bills.view")
			_ = try await stage.element("bills.calendar")
		},
		Window(name: "automations", screen: .automations),
		Window(name: "dashboard", screen: .reports),
		Window(name: "net-profit", screen: .netProfit),
		Window(name: "sankey", screen: .sankey),
		Window(name: "palette", screen: .budget, appearances: [.light]) { stage in
			stage.workspace.isPaletteShown = true
			try await stage.settle()
			let field = try #require(stage.window.firstResponder as? NSTextView, "the palette's field has the keys")
			field.insertText("sav", replacementRange: field.selectedRange())
		}
	]

	/// One window at a time; about ten seconds each, from the trial runs of the views and a margin for the app's own.
	static func plan() -> (windows: Int, minutes: Int) {
		let asked = { (name: String) in Picture.asked == nil || Picture.isAsked(name) }
		let count = windows.filter { asked($0.name) }.map(\.appearances.count).reduce(0, +)
			+ WebsitePictures.drawnOnScreen.filter { asked($0.name) }.count
		return (count, max(1, Int((Double(count) * 10 / 60).rounded(.up))))
	}

	@Test func whatItOpens() {
		let (count, minutes) = Self.plan()
		print("The on-screen step opens \(count) windows, one at a time, in about \(minutes) minutes. Nothing else should use the screen until it ends.")
	}

	@Test(.enabled(if: ScreenPicture.isAsked), arguments: WebsitePictures.drawnOnScreen)
	func view(_ picture: WebsitePicture) async throws {
		guard Picture.isAsked(picture.name) else { return }
		Picture.onScreen = true
		defer { Picture.onScreen = false }
		try await picture.take()
	}

	@Test(.enabled(if: ScreenPicture.isAsked), arguments: windows)
	func picture(_ window: Window) async throws {
		guard Picture.isAsked(window.name) else { return }
		let appearances = try #require(WebsitePictures.onScreen[window.name])
		try await PictureHousehold.open { workspace in
			for appearance in appearances {
				let suite = TestDefaults.suite("veritas-website-window")
				let defaults = try #require(UserDefaults(suiteName: suite))
				defer { defaults.removePersistentDomain(forName: suite) }
				workspace.go(to: .screen(window.screen))
				let stage = ScreenPicture.Stage(workspace, appearance: appearance, defaults: defaults)
				defer { stage.close() }
				try await ScreenPicture.bringForward(stage.window)
				try await stage.settle()
				try await window.prepare(stage)
				try await stage.settle()
				ScreenPicture.overlayScrollers(in: stage.window.contentView)
				try await stage.settle()
				try await Task.sleep(for: .milliseconds(300))
				try Picture.write(try await ScreenPicture.capture(stage.window), named: window.name, appearance)
			}
		}
	}
}

extension ScreenPicture.Stage {
	/// Waits until two draws of the window's content in a row match.
	func settle() async throws {
		let content = try #require(window.contentView)
		_ = try await Picture.settled(content)
	}

	/// Presses segment `index` of the segmented control `identifier`, as VoiceOver would.
	func choose(segment index: Int, of identifier: String) async throws {
		let found = try await element(identifier)
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let segments = ConfirmButtonPressTests.attribute("AXChildren", of: found) as? [NSObject] ?? []
		try #require(segments.indices.contains(index), "\(identifier) has a segment \(index)")
		_ = segments[index].perform(NSSelectorFromString("accessibilityPerformPress"))
	}

	/// The element with accessibility identifier `identifier`, waiting up to five seconds for it to appear.
	func element(_ identifier: String) async throws -> NSObject {
		let frame = try #require(window.contentView?.superview)
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		var found: NSObject?
		for _ in 0..<100 where found == nil {
			found = ConfirmButtonPressTests.element(identifier, in: frame)
			if found == nil { try await Task.sleep(for: .milliseconds(50)) }
		}
		return try #require(found, "\(identifier) is in the window")
	}
}
