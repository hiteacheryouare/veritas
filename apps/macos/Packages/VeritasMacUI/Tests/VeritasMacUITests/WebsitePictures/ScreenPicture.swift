import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Pictures of a real window on screen, for what only the window server draws: the sidebar's glass,
/// the window's frame and a popover's arrow. `VERITAS_PICTURES_ON_SCREEN=1` opens the windows, so it
/// runs only when the screen is free. The terminal needs Screen Recording for `screencapture`.
@MainActor
enum ScreenPicture {
	nonisolated static var isAsked: Bool { ProcessInfo.processInfo.environment["VERITAS_PICTURES_ON_SCREEN"] == "1" }

	/// Draws every tall page by scrolling and joining, as when `screencapture` clips one.
	nonisolated static var alwaysJoins: Bool { ProcessInfo.processInfo.environment["VERITAS_PICTURES_JOIN"] == "1" }

	nonisolated static let size = CGSize(width: 1_392, height: 1_012)

	@MainActor final class Stage {
		let window: NSWindow
		let workspace: WorkspaceModel
		let center = TakeoverCenter()

		init(_ workspace: WorkspaceModel, appearance: Picture.Appearance, defaults: UserDefaults, height: CGFloat = size.height) {
			self.workspace = workspace
			let size = CGSize(width: ScreenPicture.size.width, height: height)
			window = TallWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
			window.animationBehavior = .none
			window.isReleasedWhenClosed = false
			window.appearance = NSAppearance(named: appearance.name)
			let hosting = NSHostingController(rootView: TakeoverHost(center: center) {
				WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
			}
			.environment(ToastCenter())
			.veritasRootTint())
			hosting.sizingOptions = []
			window.contentViewController = hosting
			window.setContentSize(size)
			window.center()
		}

		func close() {
			window.orderOut(nil)
			window.close()
		}
	}

	/// Keeps a height the screen can't show, so a long page is drawn whole. The window server still draws all of it.
	private final class TallWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	/// Makes this process the active app and `window` its key and main window, so controls and the
	/// window's buttons draw as they do in use. The window ignores the pointer, so nothing under it hovers.
	static func bringForward(_ window: NSWindow) async throws {
		useProcessDefaults()
		keepPointerOut()
		window.ignoresMouseEvents = true
		window.acceptsMouseMovedEvents = false
		NSApp.setActivationPolicy(.regular)
		try await runApp()
		window.makeFirstResponder(nil)
		window.makeKeyAndOrderFront(nil)
		window.makeMain()
		NSApp.activate(ignoringOtherApps: true)
		for _ in 0..<60 where !(NSApp.isActive && window.isKeyWindow && window.isMainWindow) {
			try await Task.sleep(for: .milliseconds(50))
			if NSApp.isActive, !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
		}
		try #require(NSApp.isActive, "the test process is the active app")
		try #require(window.isKeyWindow && window.isMainWindow, "the picture's window is key and main")
		overlayScrollers(in: window.contentView)
		endHover(in: window)
	}

	private static var isPointerKeptOut = false

	/// SwiftUI reads where the pointer is when a view appears, so a row under the real pointer opens hovered. This
	/// process alone is told the pointer is far off screen; the real pointer doesn't move.
	static func keepPointerOut() {
		guard !isPointerKeptOut else { return }
		isPointerKeptOut = true
		if let real = class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.mouseLocation)),
		   let away = class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.pictureMouseLocation)) {
			method_exchangeImplementations(real, away)
		}
		if let real = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.mouseLocationOutsideOfEventStream)),
		   let away = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.pictureMouseLocation)) {
			method_exchangeImplementations(real, away)
		}
	}

	private static var isRunningApp = false

	/// A view under the pointer draws as hovered whatever the window ignores, and a titled window this size can't
	/// open clear of the pointer on a laptop screen. Telling each tracking area the pointer has left ends the hover
	/// without moving the real pointer.
	static func endHover(in window: NSWindow) {
		let outside = NSPoint(x: -200, y: -200)
		let now = ProcessInfo.processInfo.systemUptime
		guard
			let moved = NSEvent.mouseEvent(
				with: .mouseMoved, location: outside, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber,
				context: nil, eventNumber: 0, clickCount: 0, pressure: 0
			),
			let exited = NSEvent.enterExitEvent(
				with: .mouseExited, location: outside, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber,
				context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
			)
		else { return }
		for view in views(in: window.contentView) {
			for area in view.trackingAreas {
				guard let owner = area.owner as? NSResponder else { continue }
				if area.options.contains(.mouseMoved) { owner.mouseMoved(with: moved) }
				if area.options.contains(.mouseEnteredAndExited) { owner.mouseExited(with: exited) }
			}
		}
	}

	private static func views(in view: NSView?) -> [NSView] {
		guard let view else { return [] }
		return [view] + view.subviews.flatMap(views)
	}

	/// A test process never runs AppKit's event loop, so macOS's activation never reaches it, and any event that
	/// arrives stops Swift's own main loop, which ends the process without a result. Running AppKit's loop, as an
	/// app does, handles both: the tests' main-actor work then runs inside it, and the process ends when they do.
	private static func runApp() async throws {
		guard !isRunningApp else { return }
		isRunningApp = true
		RunLoop.main.perform { NSApp.run() }
		for _ in 0..<60 where !NSApp.isRunning { try await Task.sleep(for: .milliseconds(50)) }
		try #require(NSApp.isRunning, "AppKit's event loop is running")
	}

	/// Overlay scroll bars for this process only, the way a trackpad Mac shows them. The Mac's own setting is untouched.
	static func useProcessDefaults() {
		UserDefaults.standard.setVolatileDomain(["AppleShowScrollBars": "WhenScrolling"], forName: UserDefaults.argumentDomain)
		NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
	}

	static func overlayScrollers(in view: NSView?) {
		guard let view else { return }
		if let scroll = view as? NSScrollView, scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
		view.subviews.forEach(overlayScrollers)
	}

	/// What the window server shows of `window`, at the display's scale, without its shadow.
	static func capture(_ window: NSWindow) async throws -> NSBitmapImageRep {
		try #require(window.backingScaleFactor == Picture.scale, "the window is on a Retina display")
		let file = URL.temporaryDirectory.appending(path: "veritas-picture-\(UUID().uuidString).png")
		defer { try? FileManager.default.removeItem(at: file) }
		let process = Process()
		process.executableURL = URL(filePath: "/usr/sbin/screencapture")
		process.arguments = ["-x", "-o", "-l", String(window.windowNumber), file.path(percentEncoded: false)]
		try process.run()
		process.waitUntilExit()
		try #require(process.terminationStatus == 0, "screencapture exited \(process.terminationStatus)")
		let data = try Data(contentsOf: file)
		let bitmap = try #require(NSBitmapImageRep(data: data))
		try #require(bitmap.pixelsWide == Int(window.frame.width * Picture.scale), "screencapture drew the window; without Screen Recording it draws only the desktop")
		return bitmap
	}

	/// The rows of a capture of `window`, in pixels from its top, that are above and below its screen.
	static func offScreenRows(of window: NSWindow) -> [Range<Int>] {
		guard let screen = window.screen ?? NSScreen.main else { return [] }
		let height = Int(window.frame.height * Picture.scale)
		let above = min(height, Int(max(0, window.frame.maxY - screen.frame.maxY) * Picture.scale))
		let below = min(height, Int(max(0, screen.frame.minY - window.frame.minY) * Picture.scale))
		return [0..<above, (height - below)..<height]
	}

	/// The window with any popover over it drawn in place, since each popover is a window of its own.
	static func captureWithPopovers(_ window: NSWindow) async throws -> NSBitmapImageRep {
		let base = try await capture(window)
		let popovers = NSApp.windows.filter { $0.isVisible && $0 !== window && $0.frame.intersects(window.frame) && $0.level >= window.level }
		guard !popovers.isEmpty else { return base }
		let context = try Picture.canvas(width: base.pixelsWide, height: base.pixelsHigh)
		let baseImage = try #require(base.cgImage)
		context.draw(baseImage, in: CGRect(x: 0, y: 0, width: base.pixelsWide, height: base.pixelsHigh))
		for popover in popovers {
			let image = try await capture(popover)
			let origin = CGPoint(x: (popover.frame.minX - window.frame.minX) * Picture.scale, y: (popover.frame.minY - window.frame.minY) * Picture.scale)
			let popoverImage = try #require(image.cgImage)
			context.draw(popoverImage, in: CGRect(origin: origin, size: CGSize(width: image.pixelsWide, height: image.pixelsHigh)))
		}
		let composed = try #require(context.makeImage())
		let composite = NSBitmapImageRep(cgImage: composed)
		composite.size = window.frame.size
		return composite
	}

	/// The window right of the sidebar, ending a page margin below the last thing drawn in it.
	static func page(of bitmap: NSBitmapImageRep) throws -> NSBitmapImageRep {
		let height = CGFloat(bitmap.pixelsHigh) / Picture.scale
		let end = min(height, try lastContent(of: bitmap, rightOf: Size.sidebar) + Spacing.s6)
		return try crop(bitmap, to: CGRect(x: Size.sidebar, y: 0, width: CGFloat(bitmap.pixelsWide) / Picture.scale - Size.sidebar, height: end))
	}

	/// The lowest point, from the top, where the page differs from the background in its margin. The window's
	/// edge and round corners are left out.
	private static func lastContent(of bitmap: NSBitmapImageRep, rightOf sidebar: CGFloat) throws -> CGFloat {
		let image = try #require(bitmap.cgImage)
		let context = try Picture.canvas(width: image.width, height: image.height)
		context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
		let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
		let pixel = { (x: Int, y: Int, channel: Int) in Int(pixels[y * context.bytesPerRow + x * 4 + channel]) }
		let scale = Int(Picture.scale)
		let (left, right) = (Int(sidebar + Spacing.s3) * scale, image.width - Int(Spacing.s5) * scale)
		let bottom = image.height - Int(Spacing.s2) * scale
		let margin = (x: Int(sidebar + Spacing.s2) * scale, y: bottom)
		let background = (0..<3).map { pixel(margin.x, margin.y, $0) }
		let row = stride(from: bottom, through: 0, by: -1).first { y in
			(left..<right).contains { x in (0..<3).contains { abs(pixel(x, y, $0) - background[$0]) > 3 } }
		}
		return CGFloat(try #require(row, "the page has something on it") + 1) / Picture.scale
	}

	/// `rect` in the window's points, top-left origin.
	static func crop(_ bitmap: NSBitmapImageRep, to rect: CGRect) throws -> NSBitmapImageRep {
		let pixels = CGRect(x: rect.minX * Picture.scale, y: rect.minY * Picture.scale, width: rect.width * Picture.scale, height: rect.height * Picture.scale)
		let image = try #require(bitmap.cgImage?.cropping(to: pixels.integral))
		let cropped = NSBitmapImageRep(cgImage: image)
		cropped.size = rect.size
		return cropped
	}
}

extension NSEvent {
	@objc fileprivate class var pictureMouseLocation: NSPoint { NSPoint(x: -10_000, y: -10_000) }
}

extension NSWindow {
	@objc fileprivate var pictureMouseLocation: NSPoint { NSPoint(x: -10_000, y: -10_000) }
}
