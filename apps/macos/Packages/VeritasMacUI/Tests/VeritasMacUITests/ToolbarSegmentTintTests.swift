import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A segmented choice in the toolbar shows its selected segment on
/// `accent.fill`, like one in a page (design/components.md). The system's
/// toolbar segments ignore the tint and draw the selection in neutral glass.
@MainActor
@Suite(.serialized)
struct ToolbarSegmentTintTests {
	private struct Toolbar: View {
		let model: WorkspaceModel

		var body: some View {
			Color.clear
				.frame(width: 700, height: 200)
				.toolbar {
					ToolbarItem(placement: .principal) { MagicMoneyTabs(model: model) }
				}
		}
	}

	private func window(_ model: WorkspaceModel) -> NSWindow {
		let window = KeyWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 700, height: 260), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentViewController = NSHostingController(rootView: Toolbar(model: model))
		window.orderFront(nil)
		return window
	}

	private func hue(_ color: NSColor) -> CGFloat {
		color.usingColorSpace(.sRGB)?.hueComponent ?? -1
	}

	@Test func theSelectedSegmentTakesTheAccentFill() async throws {
		_ = NSApplication.shared
		defer { AccentSelection.shared.choice = .default }
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		let window = window(model)
		defer { window.close() }
		let frame = try #require(window.contentView?.superview)
		for choice in [AccentChoice.preset(.bubblegum), .preset(.matcha)] {
			AccentSelection.shared.choice = choice
			try await Task.sleep(for: .milliseconds(300))
			frame.layoutSubtreeIfNeeded()
			let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
			frame.cacheDisplay(in: frame.bounds, to: rep)
			var strongest: (saturation: CGFloat, hue: CGFloat) = (0, 0)
			let toolbarRows = rep.pixelsHigh * 52 / Int(frame.bounds.height)
			for y in 0..<toolbarRows {
				for x in 0..<rep.pixelsWide {
					guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.saturationComponent > strongest.saturation else { continue }
					strongest = (color.saturationComponent, color.hueComponent)
				}
			}
			let want = hue(ColorToken.accentFill.nsColor)
			let gap = abs(strongest.hue - want)
			#expect(strongest.saturation > 0.3 && min(gap, 1 - gap) < 0.05, "\(choice): the toolbar's strongest color is hue \(strongest.hue), saturation \(strongest.saturation); the accent fill's hue is \(want)")
		}
	}

	@Test func voiceOverAndUITestsStillFindARadioGroup() async throws {
		_ = NSApplication.shared
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		let window = window(model)
		defer { window.close() }
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		func radios(in root: Any, depth: Int = 0) -> [String] {
			guard depth < 30 else { return [] }
			let own = ConfirmButtonPressTests.attribute("AXRole", of: root) as? String == "AXRadioButton"
				? [ConfirmButtonPressTests.attribute("AXTitle", of: root) as? String ?? ""] : []
			return own + (ConfirmButtonPressTests.attribute("AXChildren", of: root) as? [Any] ?? []).flatMap { radios(in: $0, depth: depth + 1) }
		}
		var found: [String] = []
		for _ in 0..<100 where found.count < MagicMoneyTab.allCases.count {
			try await Task.sleep(for: .milliseconds(20))
			found = radios(in: window)
		}
		#expect(found.count == MagicMoneyTab.allCases.count, "the segments read as radio buttons: \(found)")
	}
}
