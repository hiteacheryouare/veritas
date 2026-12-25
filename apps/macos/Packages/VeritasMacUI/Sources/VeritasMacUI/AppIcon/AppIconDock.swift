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
			MainActor.assumeIsolated { AppIconDock.shared.apply() }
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
		applied = icon
		NSApplication.shared.applicationIconImage = AppIconRenderer.dockImage(for: icon)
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
				AppIconDock.shared.apply()
				AppIconDock.shared.followAccent()
			}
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
/// way the Dock frames a bundled icon, and the bare art for Settings' tiles.
@MainActor
enum AppIconRenderer {
	private static var art: [String: NSImage] = [:]

	static func dockImage(for icon: AppIconImage) -> NSImage? {
		guard icon != .system, let art = art(for: icon) else { return nil }
		let renderer = ImageRenderer(content: DockIconArt(art: Image(nsImage: art), cap: icon.hasSnowCap ? icon.coin : nil))
		renderer.scale = 1
		guard let image = renderer.cgImage else { return nil }
		return NSImage(cgImage: image, size: NSSize(width: AppIconArt.canvas / 2, height: AppIconArt.canvas / 2))
	}

	/// The edge-to-edge art for an icon, as the Dock tile and Settings' tiles start from.
	static func art(for icon: AppIconImage) -> NSImage? {
		switch icon {
		case .system:
			return nil
		case .bundled:
			return icon.resource.flatMap(bundled)
		case .accent(let color, let isDark, _):
			let key = "custom-\(color.hexString)-\(isDark)"
			if let cached = art[key] { return cached }
			let renderer = ImageRenderer(content: AccentIconArt(palette: AccentChoice.custom(color).palette, isDark: isDark))
			renderer.scale = 1
			guard let image = renderer.cgImage else { return nil }
			let made = NSImage(cgImage: image, size: NSSize(width: AppIconArt.canvas / 2, height: AppIconArt.canvas / 2))
			art[key] = made
			return made
		}
	}

	static func bundled(_ name: String) -> NSImage? {
		if let cached = art[name] { return cached }
		guard let url = Bundle.module.url(forResource: name, withExtension: "heic", subdirectory: "AppIcons"), let image = NSImage(contentsOf: url) else { return nil }
		art[name] = image
		return image
	}
}
