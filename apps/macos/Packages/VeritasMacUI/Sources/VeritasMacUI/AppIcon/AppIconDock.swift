import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// Puts the chosen app icon on the Dock while Veritas runs. macOS keeps showing
/// the bundle's icon in Finder and while Veritas is closed; there is no way for
/// a sandboxed app to change that. It re-applies at launch, when the choice,
/// the accent or the seasonal settings change, and when the system's
/// appearance flips, since the Dock follows the system's, not Veritas's.
@MainActor @Observable
final class AppIconDock {
	static let shared = AppIconDock()

	/// The system's appearance, which picks an icon's light or dark form.
	private(set) var systemIsDark = AppIconDock.readSystemIsDark()
	@ObservationIgnored private var applied: AppIconImage?
	@ObservationIgnored private var observers: [NSObjectProtocol] = []
	@ObservationIgnored private var clock: Task<Void, Never>?
	@ObservationIgnored private var pendingAccent: Task<Void, Never>?
	@ObservationIgnored var defaults: UserDefaults = AppPreferences.store

	func start() {
		guard observers.isEmpty else { return }
		observers.append(DistributedNotificationCenter.default().addObserver(forName: Self.themeChanged, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { AppIconDock.shared.systemAppearanceMayHaveChanged() }
		})
		observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { AppIconDock.shared.systemAppearanceMayHaveChanged() }
		})
		observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { AppIconDock.shared.applySoon() }
		})
		followAccent()
		clock = Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(60))
				self?.apply()
			}
		}
		apply()
	}

	/// What the Dock should show now.
	var current: AppIconImage {
		let snowCap = SeasonalState.resolve(budgetAge: nil, defaults: defaults).capsAppIcon(toggle: AppIconChoice.snowCapIsOn(defaults))
		return AppIconImage.resolve(AppIconChoice.stored(defaults), accent: AccentSelection.shared.choice, isDark: systemIsDark, snowCap: snowCap)
	}

	func apply() {
		let icon = current
		guard icon != applied else { return }
		let image = AppIconRenderer.dockImage(for: icon)
		guard image != nil || icon == .system else { return }
		applied = icon
		NSApplication.shared.applicationIconImage = image
	}

	private func systemAppearanceMayHaveChanged() {
		let isDark = Self.readSystemIsDark()
		if isDark != systemIsDark { systemIsDark = isDark }
		apply()
	}

	private func followAccent() {
		withObservationTracking {
			_ = AccentSelection.shared.choice
		} onChange: {
			Task { @MainActor in
				AppIconDock.shared.applySoon()
				AppIconDock.shared.followAccent()
			}
		}
	}

	/// The color panel writes a new custom accent on every drag step, so
	/// settings changes redraw the Dock only once they have held still this long.
	/// Clicks in the App icon picker apply at once.
	static let settleBeforeRedraw = Duration.milliseconds(300)

	private func applySoon() {
		pendingAccent?.cancel()
		pendingAccent = Task {
			try? await Task.sleep(for: Self.settleBeforeRedraw)
			guard !Task.isCancelled else { return }
			apply()
		}
	}

	static let themeChanged = Notification.Name("AppleInterfaceThemeChangedNotification")

	/// The system's own setting, not `NSApp.effectiveAppearance`, which follows Veritas's Appearance choice.
	static func readSystemIsDark() -> Bool {
		CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
		return (CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String) == "Dark"
	}
}

/// Turns an `AppIconImage` into pictures: the Dock tile, framed and capped the
/// way the Dock frames a bundled icon, and small tiles for Settings. Only the
/// Dock's own art is kept at full size, one icon at a time.
@MainActor
enum AppIconRenderer {
	static let tilePixels: CGFloat = 96
	private static var full: (key: String, image: NSImage)?
	private static var tiles: [String: NSImage] = [:]
	private static var customTiles: [Bool: (color: RGBA, image: NSImage)] = [:]

	static func dockImage(for icon: AppIconImage) -> NSImage? {
		guard icon != .system, let art = art(for: icon) else { return nil }
		let renderer = ImageRenderer(content: DockIconArt(art: Image(nsImage: art), cap: icon.hasSnowCap ? icon.coin : nil, pixelCell: icon.pixelCell, isDark: icon.isDark))
		renderer.scale = 1
		guard let image = renderer.cgImage else { return nil }
		return picture(image)
	}

	/// The edge-to-edge art at full size, which the Dock tile starts from.
	static func art(for icon: AppIconImage) -> NSImage? {
		guard let key = key(for: icon) else { return nil }
		if let full, full.key == key { return full.image }
		let made: NSImage?
		switch icon {
		case .system:
			made = nil
		case .bundled:
			made = icon.resource.flatMap(bundled)
		case .accent(let color, let isDark, _):
			made = accent(color, isDark: isDark, pixels: AppIconArt.canvas)
		}
		if let made { full = (key, made) }
		return made
	}

	/// The art at Settings' tile size, kept for every icon the picker shows.
	static func tile(for icon: AppIconImage) -> NSImage? {
		switch icon {
		case .system:
			return nil
		case .bundled:
			guard let key = icon.resource else { return nil }
			if let cached = tiles[key] { return cached }
			guard let image = bundled(key).flatMap(thumbnail) else { return nil }
			tiles[key] = image
			return image
		case .accent(let color, let isDark, _):
			if let cached = customTiles[isDark], cached.color == color { return cached.image }
			guard let image = accent(color, isDark: isDark, pixels: tilePixels) else { return nil }
			customTiles[isDark] = (color, image)
			return image
		}
	}

	private static func key(for icon: AppIconImage) -> String? {
		switch icon {
		case .system: nil
		case .bundled: icon.resource
		case .accent(let color, let isDark, _): "custom-\(color.hexString)-\(isDark)"
		}
	}

	private static func accent(_ color: RGBA, isDark: Bool, pixels: CGFloat) -> NSImage? {
		let renderer = ImageRenderer(content: AccentIconArt(palette: AccentChoice.custom(color).palette, isDark: isDark))
		renderer.scale = pixels / AppIconArt.canvas
		guard let image = renderer.cgImage else { return nil }
		return picture(image)
	}

	private static func bundled(_ name: String) -> NSImage? {
		guard let url = Bundle.module.url(forResource: name, withExtension: "heic", subdirectory: "AppIcons"),
			let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
		return picture(image)
	}

	private static func thumbnail(_ image: NSImage) -> NSImage? {
		let size = Int(tilePixels)
		var rect = CGRect(x: 0, y: 0, width: image.size.width, height: image.size.height)
		guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
			let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: source.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
		context.interpolationQuality = .high
		context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
		guard let small = context.makeImage() else { return nil }
		return picture(small)
	}

	/// A bitmap rep's pixel count is the image's own on any screen, which
	/// `NSImage(cgImage:size:)`'s snapshot rep didn't promise on CI's 1x display.
	private static func picture(_ image: CGImage) -> NSImage {
		let rep = NSBitmapImageRep(cgImage: image)
		rep.size = NSSize(width: image.width / 2, height: image.height / 2)
		let picture = NSImage(size: rep.size)
		picture.addRepresentation(rep)
		return picture
	}
}
