import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A segmented choice in the toolbar shows its selected segment on
/// `accent.fill`, like one in a page (design/components.md). The system's
/// toolbar segments ignore the tint and draw the selection in neutral glass.
/// Each segment is its own accessibility element on the segment that's drawn,
/// so VoiceOver's cursor, hit tests and UI-test clicks land where it shows.
@MainActor
@Suite(.serialized, .processGlobals)
struct ToolbarSegmentTintTests {
	private struct Toolbar<Item: View>: View {
		@ViewBuilder let item: () -> Item

		var body: some View {
			Color.clear
				.frame(width: 700, height: 200)
				.toolbar {
					ToolbarItem(placement: .principal) { item() }
				}
		}
	}

	private struct Pages: View {
		let model: WorkspaceModel

		var body: some View {
			if case .screen(let screen) = model.destination {
				SiblingSwitcher(model: model, current: screen)
			}
		}
	}

	private func window(_ item: @escaping () -> some View) -> NSWindow {
		let window = KeyWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 700, height: 260), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentViewController = NSHostingController(rootView: Toolbar(item: item))
		window.orderFront(nil)
		return window
	}

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	private func hue(_ color: NSColor) -> CGFloat {
		color.usingColorSpace(.sRGB)?.hueComponent ?? -1
	}

	private func isAccent(_ color: NSColor) -> Bool {
		guard let color = color.usingColorSpace(.sRGB), color.saturationComponent > 0.3 else { return false }
		let gap = abs(color.hueComponent - hue(ColorToken.accentFill.nsColor))
		return min(gap, 1 - gap) < 0.05
	}

	/// The toolbar band's render, and the span of window x the accent fill covers.
	private func accentSpan(in window: NSWindow, within band: ClosedRange<CGFloat>? = nil) throws -> (rep: NSBitmapImageRep, span: ClosedRange<CGFloat>?) {
		let frame = try #require(window.contentView?.superview)
		frame.layoutSubtreeIfNeeded()
		let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
		frame.cacheDisplay(in: frame.bounds, to: rep)
		let scale = CGFloat(rep.pixelsWide) / frame.bounds.width
		let rows = Int(52 * scale)
		var xs: [Int] = []
		for y in 0..<rows {
			for x in 0..<rep.pixelsWide where band?.contains(CGFloat(x) / scale) != false && rep.colorAt(x: x, y: y).map(isAccent) == true {
				xs.append(x)
			}
		}
		guard let low = xs.min(), let high = xs.max() else { return (rep, nil) }
		return (rep, CGFloat(low) / scale...CGFloat(high) / scale)
	}

	@Test func theSelectedSegmentTakesTheAccentFill() async throws {
		_ = NSApplication.shared
		defer { AccentSelection.shared.choice = .default }
		let model = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		let window = window { MagicMoneyTabs(model: model) }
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

	@Test func everyMagicMoneySegmentIsWhereItIsDrawn() async throws {
		let model = await workspace()
		let window = window { MagicMoneyTabs(model: model) }
		defer { window.close() }
		try await expectSegments(MagicMoneyTab.allCases.map { tab in (tab.title, { model.magicMoneyTab == tab }) }, in: window)
	}

	@Test func billsAndRulesAreWhereTheyAreDrawn() async throws {
		let model = await workspace()
		model.go(to: .screen(.bills))
		let window = window { Pages(model: model) }
		defer { window.close() }
		let pages = Screen.bills.siblings
		try #require(pages.count == 2)
		try await expectSegments(pages.map { page in (page.title, { model.destination == .screen(page) }) }, in: window)
	}

	@Test func billsListAndTimelineAreWhereTheyAreDrawn() async throws {
		let workspace = await workspace()
		let model = BillsModel(workspace: workspace)
		await model.load()
		let window = KeyWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1100, height: 260), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		let hosting = NSHostingController(rootView: BillsScreen(workspace: workspace, model: model))
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(NSSize(width: 1100, height: 260))
		window.orderFront(nil)
		defer { window.close() }
		let timeline = { ConfirmButtonPressTests.element("bills.timeline", in: window) != nil }
		try await expectSegments([("List", { timeline() == false }), ("Timeline", { timeline() == true })], in: window)
	}

	/// For each segment, last to first so each press moves the selection: an
	/// accessibility press selects it, its frame sits over the fill that's then
	/// drawn, and a hit test at the fill's centre finds it.
	private func expectSegments(_ segments: [(title: String, isSelected: () -> Bool)], in window: NSWindow) async throws {
		_ = NSApplication.shared
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let titles = segments.map(\.title)
		var found: [String: NSObject] = [:]
		for _ in 0..<150 where found.count < titles.count {
			try await Task.sleep(for: .milliseconds(20))
			_ = window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: 350, y: 240)))
			found = buttons(titles, in: window)
		}
		try #require(found.count == titles.count, "every segment is in the accessibility tree: \(found.keys.sorted())")

		for segment in segments.reversed() {
			let element = try #require(found[segment.title])
			_ = element.perform(NSSelectorFromString("accessibilityPerformPress"))
			var waited = 0
			while !segment.isSelected(), waited < 100 {
				try await Task.sleep(for: .milliseconds(20))
				waited += 1
			}
			#expect(segment.isSelected(), "pressing \(segment.title) selects it")

			let (inWindow, drawn) = try await settledSpan(in: window, under: element, among: Array(found.values))
			let span = try #require(drawn, "the selected segment is drawn on the accent")
			#expect(isSelectedTrait(element), "\(segment.title) reads as selected")
			#expect(span.contains(inWindow.midX), "\(segment.title)'s frame \(inWindow.minX)...\(inWindow.maxX) is centred on its drawn segment \(span)")
			#expect(inWindow.minX <= span.lowerBound + 1 && inWindow.maxX >= span.upperBound - 1, "\(segment.title)'s frame covers its drawn segment \(span): \(inWindow.minX)...\(inWindow.maxX)")

			let centre = window.convertPoint(toScreen: CGPoint(x: (span.lowerBound + span.upperBound) / 2, y: window.frame.height - 26))
			let hit = window.accessibilityHitTest(centre) as? NSObject
			#expect(label(ofSelfOrAncestor: hit) == segment.title, "a hit test at \(segment.title)'s centre finds it, not \(String(describing: label(ofSelfOrAncestor: hit)))")
		}
	}

	/// The segment's frame and the accent's span once the fill has finished
	/// moving under it. The capsule fades across, so a look mid-fade sees both
	/// segments lit. Trailing toolbar items move when the window's width
	/// changes, so every look measures the segments again.
	private func settledSpan(in window: NSWindow, under element: NSObject, among segments: [NSObject]) async throws -> (frame: NSRect, span: ClosedRange<CGFloat>?) {
		let end = ContinuousClock.now + .seconds(30)
		var look = try accentLook(in: window, under: element, among: segments)
		while ContinuousClock.now < end {
			if let span = look.span, look.frame.minX <= span.lowerBound + 1, look.frame.maxX >= span.upperBound - 1 { break }
			try await Task.sleep(for: .milliseconds(20))
			look = try accentLook(in: window, under: element, among: segments)
		}
		return look
	}

	private func accentLook(in window: NSWindow, under element: NSObject, among segments: [NSObject]) throws -> (frame: NSRect, span: ClosedRange<CGFloat>?) {
		let frames = try segments.map { window.convertFromScreen(try #require($0.value(forKey: "accessibilityFrame") as? NSRect)) }
		let band = (frames.map(\.minX).min() ?? 0) - 2...(frames.map(\.maxX).max() ?? 0) + 2
		let frame = window.convertFromScreen(try #require(element.value(forKey: "accessibilityFrame") as? NSRect))
		return (frame, try accentSpan(in: window, within: band).span)
	}

	private func buttons(_ titles: [String], in root: Any, depth: Int = 0) -> [String: NSObject] {
		guard depth < 30 else { return [:] }
		var found: [String: NSObject] = [:]
		if ["AXButton", "AXRadioButton"].contains(ConfirmButtonPressTests.attribute("AXRole", of: root) as? String),
		   let title = ConfirmButtonPressTests.attribute("AXTitle", of: root) as? String, titles.contains(title),
		   let element = root as? NSObject {
			found[title] = element
		}
		for child in ConfirmButtonPressTests.attribute("AXChildren", of: root) as? [Any] ?? [] {
			found.merge(buttons(titles, in: child, depth: depth + 1)) { first, _ in first }
		}
		return found
	}

	private func isSelectedTrait(_ element: NSObject) -> Bool {
		(element.value(forKey: "accessibilitySelected") as? Bool) == true
	}

	private func label(ofSelfOrAncestor element: NSObject?) -> String? {
		var current = element
		for _ in 0..<4 {
			guard let node = current else { return nil }
			if ["AXButton", "AXRadioButton"].contains(ConfirmButtonPressTests.attribute("AXRole", of: node) as? String) {
				return ConfirmButtonPressTests.attribute("AXTitle", of: node) as? String
			}
			current = node.value(forKey: "accessibilityParent") as? NSObject
		}
		return nil
	}
}
