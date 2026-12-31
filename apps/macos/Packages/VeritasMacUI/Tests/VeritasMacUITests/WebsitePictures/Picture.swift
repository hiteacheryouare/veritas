import AppKit
import PDFKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The website's pictures: drawn at 2x in light and dark, settled, cropped, and written
/// to apps/docs/src/assets/screenshots as `<name>-<appearance>.png`.
@MainActor
enum Picture {
	nonisolated enum Appearance: String, CaseIterable, Sendable {
		case light, dark

		var name: NSAppearance.Name { self == .light ? .aqua : .darkAqua }
	}

	/// The website's folder, or `VERITAS_PICTURES_FOLDER` for a trial run.
	static let folder = ProcessInfo.processInfo.environment["VERITAS_PICTURES_FOLDER"].map { URL(filePath: $0, directoryHint: .isDirectory) }
		?? URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../docs/src/assets/screenshots")
		.standardizedFileURL

	/// `VERITAS_PICTURES=all`, or a comma-separated list of names. Unset, no picture is drawn.
	static var asked: Set<String>? {
		guard let value = ProcessInfo.processInfo.environment["VERITAS_PICTURES"], !value.isEmpty else { return nil }
		return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
	}

	static func isAsked(_ name: String) -> Bool {
		guard let asked else { return false }
		return asked.contains("all") || asked.contains(name)
	}

	static let scale: CGFloat = 2

	/// Set by the on-screen step: `take` moves the view into a window the app makes key, and the window server
	/// draws it, glass included.
	static var onScreen = false

	enum Crop {
		case whole
		case rect(CGRect)
		/// The element with this accessibility identifier, and `margin` points around it.
		case element(String, margin: CGFloat = 0)
		/// The dialog card over the scrim, found where the drawing turns lighter than the scrim.
		case card

		@MainActor func rect(in view: NSView) throws -> CGRect {
			switch self {
			case .whole: view.bounds
			case .rect(let rect): rect
			case .element(let identifier, let margin): try Picture.frame(of: identifier, in: view).insetBy(dx: -margin, dy: -margin).intersection(view.bounds)
			case .card: view.bounds
			}
		}
	}

	/// A view in an invisible window, with the window's own background and tint, and the budget's envelope emoji and icons.
	static func stage(_ size: CGSize, identities: IdentityDirectory, @ViewBuilder content: () -> some View) -> TakeoverWindow {
		TakeoverWindow(size: size) {
			content()
				.environment(\.identities, identities)
				.background(.surfaceWindow)
				.veritasRootTint()
		}
	}

	/// Draws what `window` shows in each appearance and writes it, cropped, to the website's folder. `prepare` runs
	/// once the view is in the window it is drawn in, since moving it there can reset what a view opened.
	static func take(
		_ name: String, _ appearances: [Appearance], in window: TakeoverWindow, crop: Crop = .whole,
		prepare: (NSView) async throws -> Void = { _ in }
	) async throws {
		let shown = onScreen ? try await show(window.host) : nil
		defer { shown?.contentView = nil; shown?.close() }
		if shown != nil { await window.settle(1.5) }
		let drawing = shown ?? window.window
		try await prepare(window.host)
		ScreenPicture.useProcessDefaults()
		ScreenPicture.overlayScrollers(in: window.host)
		await window.settle(1)
		for appearance in appearances {
			drawing.appearance = NSAppearance(named: appearance.name)
			drawing.makeFirstResponder(nil)
			await window.settle(0.3)
			let rect = try crop.rect(in: window.host)
			var drawn = try await settled(window.host, in: rect)
			if let shown {
				drawn = try ScreenPicture.crop(try await ScreenPicture.capture(shown), to: rect)
			}
			if case .card = crop {
				try write(rounded(ScreenPicture.crop(drawn, to: try card(in: drawn)), radius: Radius.dialog), named: name, appearance)
			} else {
				try write(drawn, named: name, appearance)
			}
		}
	}

	/// Moves `host` into a borderless window on screen and makes it key in the active app.
	/// Borderless, so a view taller than the screen keeps its size.
	static func show(_ host: NSView) async throws -> NSWindow {
		host.window?.contentView = nil
		let shown = Shown(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		shown.animationBehavior = .none
		shown.isReleasedWhenClosed = false
		shown.contentView = host
		shown.center()
		try await ScreenPicture.bringForward(shown)
		return shown
	}

	private final class Shown: NSWindow {
		override var canBecomeKey: Bool { true }
		override var canBecomeMain: Bool { true }
	}

	/// Draws `view` until two draws in a row match, so what it loads by itself is in it.
	static func settled(_ view: NSView, in rect: CGRect? = nil) async throws -> NSBitmapImageRep {
		let rect = rect ?? view.bounds
		var last: Data?
		for turn in 0..<40 {
			view.layoutSubtreeIfNeeded()
			let bitmap = try draw(view, in: rect)
			let now = bitmap.tiffRepresentation
			if now == last || turn == 39 { return bitmap }
			last = now
			try await Task.sleep(for: .milliseconds(200))
		}
		preconditionFailure("the last turn returns")
	}

	static func draw(_ view: NSView, in rect: CGRect) throws -> NSBitmapImageRep {
		let bitmap = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: Int((rect.width * scale).rounded()),
			pixelsHigh: Int((rect.height * scale).rounded()),
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		))
		bitmap.size = rect.size
		view.cacheDisplay(in: rect, to: bitmap)
		return bitmap
	}

	static func write(_ bitmap: NSBitmapImageRep, named name: String, _ appearance: Appearance) throws {
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let png = try #require(bitmap.representation(using: .png, properties: [:]))
		try png.write(to: folder.appending(path: "\(name)-\(appearance.rawValue).png"))
	}

	/// The dialog card's frame in points: scanning out from the middle, the card is where the
	/// drawing is lighter than the scrim in the corner. Its shadow is darker, so it's left out.
	static func card(in bitmap: NSBitmapImageRep) throws -> CGRect {
		func brightness(_ x: Int, _ y: Int) -> CGFloat {
			guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return 0 }
			return (color.redComponent + color.greenComponent + color.blueComponent) / 3
		}
		let scrim = brightness(2, 2)
		func lifted(_ x: Int, _ y: Int) -> Bool { brightness(x, y) - scrim > 0.04 }
		let (width, height) = (bitmap.pixelsWide, bitmap.pixelsHigh)
		let midX = width / 2
		let top = try #require((0..<height).first { lifted(midX, $0) }, "a card is drawn")
		let bottom = try #require((0..<height).last { lifted(midX, $0) })
		let midY = (top + bottom) / 2
		let left = try #require((0..<width).first { lifted($0, midY) })
		let right = try #require((0..<width).last { lifted($0, midY) })
		return CGRect(x: CGFloat(left), y: CGFloat(top), width: CGFloat(right - left + 1), height: CGFloat(bottom - top + 1)).applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
	}

	/// Clears what lies outside the corners of a surface drawn with `.rect(cornerRadius:)`.
	static func rounded(_ bitmap: NSBitmapImageRep, radius: CGFloat) throws -> NSBitmapImageRep {
		let image = try #require(bitmap.cgImage)
		let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
		let context = try canvas(width: image.width, height: image.height)
		context.addPath(RoundedRectangle(cornerRadius: radius * scale, style: .continuous).path(in: bounds).cgPath)
		context.clip()
		context.draw(image, in: bounds)
		let rounded = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
		rounded.size = bitmap.size
		return rounded
	}

	static func canvas(width: Int, height: Int) throws -> CGContext {
		let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		return try #require(CGContext(
			data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
			space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		))
	}

	/// A view at `width` and the height it asks for.
	static func fitted(width: CGFloat, identities: IdentityDirectory, @ViewBuilder content: () -> some View) -> TakeoverWindow {
		let view = content()
		let probe = NSHostingView(rootView: view.frame(width: width).veritasRootTint())
		return stage(CGSize(width: width, height: probe.fittingSize.height), identities: identities) { view.frame(width: width) }
	}

	/// Pages of a PDF side by side, each `height` points tall, as one light picture.
	static func pages(_ data: Data, _ indices: [Int], height: CGFloat, gap: CGFloat = 16) throws -> NSBitmapImageRep {
		let pdf = try #require(PDFDocument(data: data))
		let pages = try indices.map { index in try #require(pdf.page(at: index < 0 ? pdf.pageCount + index : index), "page \(index)") }
		let widths = pages.map { page in
			let box = page.bounds(for: .mediaBox)
			return (box.width * height / box.height).rounded()
		}
		let size = CGSize(width: widths.reduce(0, +) + gap * CGFloat(pages.count - 1), height: height)
		let bitmap = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
			bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		))
		bitmap.size = size
		let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
		var x: CGFloat = 0
		for (page, width) in zip(pages, widths) {
			let box = page.bounds(for: .mediaBox)
			context.saveGState()
			context.translateBy(x: x, y: 0)
			context.scaleBy(x: width / box.width, y: height / box.height)
			context.translateBy(x: -box.minX, y: -box.minY)
			context.setFillColor(.white)
			context.fill(box)
			page.draw(with: .mediaBox, to: context)
			context.restoreGState()
			context.setStrokeColor(CGColor(gray: 0, alpha: 0.15))
			context.setLineWidth(1)
			context.stroke(CGRect(x: x, y: 0, width: width, height: height).insetBy(dx: 0.5, dy: 0.5))
			x += width + gap
		}
		return bitmap
	}

	/// Where the element with `identifier` sits in `view`, in the view's own coordinates, ready for `settled(_:in:)`.
	static func frame(of identifier: String, in view: NSView) throws -> CGRect {
		let window = try #require(view.window)
		let element = try #require(try element(identifier, in: view), "\(identifier) is on screen")
		let screen = try #require((element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue, "\(identifier) has a frame")
		let inWindow = window.convertFromScreen(screen)
		return view.convert(inWindow, from: nil)
	}

	/// Opens the disclosure `button` unless `content`, which it holds, already shows.
	static func disclose(_ button: String, showing content: String, in view: NSView) async throws {
		guard try element(content, in: view) == nil else { return }
		let disclosure = try #require(try element(button, in: view), "\(button) is on screen")
		_ = disclosure.perform(NSSelectorFromString("accessibilityPerformPress"))
		for _ in 0..<100 {
			if try element(content, in: view) != nil { return }
			try await Task.sleep(for: .milliseconds(50))
		}
		Issue.record("\(button) shows \(content)")
	}

	private static func element(_ identifier: String, in view: NSView) throws -> NSObject? {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		let window = try #require(view.window)
		_ = window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: view.bounds.midX, y: view.bounds.midY)))
		return ConfirmButtonPressTests.element(identifier, in: view)
	}
}
