import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The launch in the app's own window: the real `WorkspaceWindow` reopening the
/// stub's budget under the logo. Ryan saw the logo flash and cut to the budget
/// because the window's swap from blank to budget replaced the logo's view, and
/// the old copy never heard where the sidebar's lockup was.
@MainActor
@Suite(.serialized, .processGlobals, .enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion makes the move a fade"))
struct LaunchHandoffInWindowTests {
	/// Drawn on at the first launch, faded up at every other, over one month and over as many as fit.
	@Test(arguments: [false, true], [0, 1])
	func theLogoFliesToTheSidebarsLockup(seen: Bool, months: Int) async throws {
		let suite = TestDefaults.suite("launch-handoff-window")
		let defaults = try #require(UserDefaults(suiteName: suite))
		let store = AppPreferences.store
		AppPreferences.store = defaults
		defer {
			AppPreferences.store = store
			defaults.removePersistentDomain(forName: suite)
		}
		defaults.set(seen, forKey: LaunchSplash.drawnOnKey)
		defaults.set(months, forKey: BudgetMonthCount.key)
		let splash = LaunchSplash(defaults: defaults, reduceMotion: false)
		let watch = LandingWatch(splash)
		let app = try await AppWindowProbe(width: 1280, splash: splash)
		defer { app.close() }
		let deadline = Date.now.addingTimeInterval(20)
		while splash.stage != .done || watch.finished == nil, Date.now < deadline {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(splash.stage == .done)

		let landing = try #require(splash.landing, "the logo knew where the sidebar's lockup was")
		#expect(abs(landing.width - VeritasLockup.width(capHeight: SidebarLockup.capHeight)) < 0.5)
		#expect(landing.maxX < Size.sidebar, "in the sidebar: \(landing)")
		let titlebar = app.window.frame.height - app.window.contentLayoutRect.maxY
		#expect(landing.minY >= titlebar, "where the lockup settled, under the title bar's \(titlebar), not where it passed through: \(landing)")

		let started = try #require(watch.started), finished = try #require(watch.finished)
		#expect(finished.timeIntervalSince(started) >= Motion.morph.duration, "the move played on screen rather than finishing at once")
	}
}

/// When the logo set off and when it was gone, noted as they change.
@MainActor
private final class LandingWatch {
	private(set) var started: Date?
	private(set) var finished: Date?

	init(_ splash: LaunchSplash) {
		withObservationTracking { _ = splash.landing } onChange: { [weak self] in
			MainActor.assumeIsolated { self?.started = .now }
		}
		watchStage(splash)
	}

	private func watchStage(_ splash: LaunchSplash) {
		withObservationTracking { _ = splash.stage } onChange: { [weak self] in
			MainActor.assumeIsolated {
				Task { @MainActor in
					if splash.stage == .done { self?.finished = .now } else { self?.watchStage(splash) }
				}
			}
		}
	}
}
