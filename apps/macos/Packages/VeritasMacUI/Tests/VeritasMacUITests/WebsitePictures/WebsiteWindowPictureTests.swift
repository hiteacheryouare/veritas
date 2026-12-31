import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The pictures that need a real window on screen: the app's own window, one per picture and appearance,
/// and the views with an accent button or a switch, one window each.
/// `.github/scripts/websitePictures.sh <folder>`, which also checks every planned picture was written.
/// Without `VERITAS_PICTURES_ON_SCREEN` it opens nothing and only prints what it would open.
@MainActor
@Suite(.serialized, .processGlobals)
struct WebsiteWindowPictureTests {
	enum Cut: Sendable {
		case whole
		/// The page without the sidebar, ending below its last content.
		case page
		case palette
	}

	struct Window: Sendable, CustomTestStringConvertible {
		let name: String
		let screen: Screen
		var appearances: [Picture.Appearance] = [.light, .dark]
		var cut = Cut.page
		var height = ScreenPicture.size.height
		/// The day the app is told it is, for a report that opens on the current month.
		var today = PictureHousehold.today
		var prepare: @MainActor @Sendable (ScreenPicture.Stage) async throws -> Void = { _ in }

		var testDescription: String { name }
	}

	/// Taller than any page, so nothing is below the fold; each picture is cut to its content.
	nonisolated static let roomForAPage: CGFloat = 2_400

	nonisolated static let windows: [Window] = [
		Window(name: "window", screen: .budget, cut: .whole, height: 1_082) { stage in
			try await stage.fitSidebar()
		},
		Window(name: "wallet", screen: .wallet, height: roomForAPage),
		Window(name: "accounts", screen: .accounts, height: roomForAPage) { _ in
			AppPreferences.store.set(true, forKey: DetailsKind.clearing.storageKey)
		},
		Window(name: "bills", screen: .bills, height: roomForAPage),
		Window(name: "bills-calendar", screen: .bills, height: roomForAPage) { stage in
			for _ in 0..<3 {
				try await stage.choose(segment: 1, of: "bills.view")
				try await stage.settle()
				try await Task.sleep(for: .seconds(1))
				if try await stage.element("bills.calendar", within: 1) != nil { return }
			}
			Issue.record("the Bills calendar stays shown")
		},
		Window(name: "automations", screen: .automations, height: roomForAPage),
		Window(name: "dashboard", screen: .reports, height: roomForAPage),
		Window(name: "net-profit", screen: .netProfit, today: "2026-11-30"),
		Window(name: "sankey", screen: .sankey, today: "2026-11-30"),
		Window(name: "palette", screen: .budget, appearances: [.light], cut: .palette) { stage in
			stage.workspace.isPaletteShown = true
			try await stage.settle()
			let field = try #require(stage.window.firstResponder as? NSTextView, "the palette's field has the keys")
			field.insertText("sav", replacementRange: field.selectedRange())
		}
	]

	/// One window at a time; about ten seconds each, from the trial runs of the views and a margin for the app's own.
	static func plan() -> (windows: Int, minutes: Int, files: [String]) {
		let asked = { (name: String) in Picture.asked == nil || Picture.isAsked(name) }
		let windows = windows.filter { asked($0.name) }
		let views = WebsitePictures.drawnOnScreen.filter { asked($0.name) }
		let count = windows.map(\.appearances.count).reduce(0, +) + views.count
		let files = windows.flatMap { window in window.appearances.map { "\(window.name)-\($0.rawValue).png" } }
			+ views.flatMap { view in view.appearances.map { "\(view.name)-\($0.rawValue).png" } }
		return (count, max(1, Int((Double(count) * 10 / 60).rounded(.up))), files)
	}

	/// With `VERITAS_PICTURES_EXPECTED`, also lists the files the run will write, so websitePictures.sh can check
	/// from outside that a run which ended early didn't pass.
	@Test func whatItOpens() throws {
		let (count, minutes, files) = Self.plan()
		print("The on-screen step opens \(count) windows, one at a time, in about \(minutes) minutes. Nothing else should use the screen until it ends.")
		if let path = ProcessInfo.processInfo.environment["VERITAS_PICTURES_EXPECTED"] {
			try files.map { $0 + "\n" }.joined().write(toFile: path, atomically: true, encoding: .utf8)
		}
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
			defer { AppPreferences.store.removeObject(forKey: DetailsKind.clearing.storageKey) }
			AppClock.pin(day: window.today)
			defer { AppClock.pin(day: PictureHousehold.today) }
			try await AppClock.$override.withValue(AppClock(day: window.today)) {
				for appearance in appearances {
					try await Self.draw(window, appearance, of: workspace)
				}
			}
		}
	}

	private static func draw(_ window: Window, _ appearance: Picture.Appearance, of workspace: WorkspaceModel) async throws {
		let suite = TestDefaults.suite("veritas-website-window")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		workspace.go(to: .screen(window.screen))
		let stage = ScreenPicture.Stage(workspace, appearance: appearance, defaults: defaults, height: window.height)
		defer { stage.close() }
		try await ScreenPicture.bringForward(stage.window)
		try await stage.settle()
		try await window.prepare(stage)
		try await stage.settle()
		try await stage.rest()
		let isTallPage = window.cut == .page && window.height > ScreenPicture.size.height
		let bitmap = isTallPage ? try await stage.captureTallPage() : try await ScreenPicture.capture(stage.window)
		try Picture.write(try stage.cut(bitmap, to: window.cut), named: window.name, appearance)
	}
}

extension ScreenPicture.Stage {
	/// Waits until two draws of the window's content in a row match.
	func settle() async throws {
		let content = try #require(window.contentView)
		_ = try await Picture.settled(content)
	}

	/// Leaves the window as it looks with nothing happening to it.
	func rest() async throws {
		ScreenPicture.overlayScrollers(in: window.contentView)
		ScreenPicture.endHover(in: window)
		try await settle()
		try await Task.sleep(for: .seconds(1.5))
	}

	/// The whole tall window, or, when `screencapture` loses what's off the screen, its page scrolled and joined.
	func captureTallPage() async throws -> NSBitmapImageRep {
		if !ScreenPicture.alwaysJoins {
			let bitmap = try await ScreenPicture.capture(window)
			let height = Int(window.frame.height * Picture.scale)
			let image = try #require(bitmap.cgImage)
			guard ScrollAndJoin.isClipped(image, height: height, offScreen: ScreenPicture.offScreenRows(of: window)) else { return bitmap }
			print("screencapture clipped the window, so its page is scrolled and joined")
		}
		return try await scrollAndJoin()
	}

	/// Shrinks the window onto the screen, then captures its page a screenful at a time.
	private func scrollAndJoin() async throws -> NSBitmapImageRep {
		window.setContentSize(ScreenPicture.size)
		window.center()
		try await settle()
		let content = try #require(window.contentView)
		let scroll = try #require(
			TakeoverWindow.views(in: content, of: NSScrollView.self)
				.filter { $0.convert($0.bounds, to: nil).midX > Size.sidebar }
				.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height },
			"the page scrolls"
		)
		scroll.hasVerticalScroller = false
		let clip = scroll.contentView
		try #require(clip.isFlipped, "the page scrolls down from its top")
		func scrollTo(_ y: CGFloat) {
			let bounds = NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size)
			clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
			scroll.reflectScrolledClipView(clip)
		}
		scrollTo(-ScreenPicture.size.height)
		try await rest()

		// The page passes under the glass toolbar, which blurs a little below itself, and the window's corners are round.
		let frame = scroll.convert(scroll.bounds, to: nil)
		let toolbar = max(scroll.contentInsets.top, frame.maxY - window.contentLayoutRect.maxY, 0) + Spacing.s4
		let top = window.frame.height - frame.maxY + toolbar
		let bottom = min(window.frame.height - frame.minY - scroll.contentInsets.bottom, window.frame.height - Spacing.s6)
		let step = (bottom - top).rounded(.down)
		try #require(step > 0, "the page shows below the toolbar")

		func slice(scrolled: CGFloat) async throws -> ScrollAndJoin.Slice {
			let image = try #require(try await ScreenPicture.capture(window).cgImage)
			return ScrollAndJoin.Slice(image: image, scrolled: Int((scrolled * Picture.scale).rounded()))
		}
		let start = clip.bounds.minY
		var slices = [try await slice(scrolled: 0)]
		while slices.count < 20 {
			let before = clip.bounds.minY
			scrollTo(before + step)
			guard clip.bounds.minY - before >= 1 else { break }
			try await rest()
			slices.append(try await slice(scrolled: clip.bounds.minY - start))
		}
		try #require(slices.count < 20, "the page ends")

		let rows = Int((top * Picture.scale).rounded())..<Int((bottom * Picture.scale).rounded())
		let joined = NSBitmapImageRep(cgImage: try #require(ScrollAndJoin.join(slices, page: rows), "the slices join"))
		joined.size = CGSize(width: CGFloat(joined.pixelsWide) / Picture.scale, height: CGFloat(joined.pixelsHigh) / Picture.scale)
		return joined
	}

	func cut(_ bitmap: NSBitmapImageRep, to cut: WebsiteWindowPictureTests.Cut) throws -> NSBitmapImageRep {
		switch cut {
		case .whole: return bitmap
		case .page: return try ScreenPicture.page(of: bitmap)
		case .palette:
			let content = try #require(window.contentView)
			let palette = try Picture.frame(of: "palette", in: content)
			return try Picture.rounded(ScreenPicture.crop(bitmap, to: palette), radius: Radius.dialog)
		}
	}

	/// Grows the window until the sidebar shows every row above Settings without scrolling.
	func fitSidebar() async throws {
		let content = try #require(window.contentView)
		let list = try #require(
			TakeoverWindow.views(in: content, of: NSTableView.self).first { $0.convert($0.bounds, to: content).minX < Size.sidebar },
			"the sidebar has its list"
		)
		let scroll = try #require(list.enclosingScrollView)
		let rows = list.rect(ofRow: list.numberOfRows - 1).maxY + scroll.contentInsets.top + scroll.contentInsets.bottom
		let hidden = rows - scroll.frame.height
		guard hidden > 0 else { return }
		window.setContentSize(CGSize(width: ScreenPicture.size.width, height: content.frame.height + hidden))
		try await settle()
	}

	/// Presses segment `index` of the segmented control `identifier`, as VoiceOver would.
	func choose(segment index: Int, of identifier: String) async throws {
		let found = try #require(try await element(identifier), "\(identifier) is in the window")
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let segments = ConfirmButtonPressTests.attribute("AXChildren", of: found) as? [NSObject] ?? []
		try #require(segments.indices.contains(index), "\(identifier) has a segment \(index)")
		_ = segments[index].perform(NSSelectorFromString("accessibilityPerformPress"))
	}

	/// The element with accessibility identifier `identifier`, waiting up to `seconds` for it to appear.
	func element(_ identifier: String, within seconds: Double = 5) async throws -> NSObject? {
		let frame = try #require(window.contentView?.superview)
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		var found: NSObject?
		for _ in 0..<Int(seconds * 20) where found == nil {
			found = ConfirmButtonPressTests.element(identifier, in: frame)
			if found == nil { try await Task.sleep(for: .milliseconds(50)) }
		}
		return found
	}
}
