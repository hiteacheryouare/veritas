import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The launch logo's move onto the sidebar's lockup (design/motion.md, launch),
/// measured offscreen in a window that is never shown.
@MainActor
@Suite(.processGlobals)
struct LaunchSplashHandoffTests {
	static let window = CGRect(x: 0, y: 0, width: 1200, height: 760)
	static let sidebar = CGRect(
		x: 16, y: 40,
		width: VeritasLockup.width(capHeight: SidebarLockup.capHeight),
		height: VeritasLockup.height(capHeight: SidebarLockup.capHeight) + SidebarLockup.capHeight
	)

	private func pose(_ handoff: Double) -> LaunchSplashView.Pose {
		let capHeight = LaunchSplashView.capHeight(fitting: Self.window.size)
		return LaunchSplashView.pose(handoff: handoff, style: .appear, capHeight: capHeight, frame: Self.window, landing: .sidebar(Self.sidebar))
	}

	@Test func everyFrameOfTheMoveFollowsOnFromTheLastAndEndsOnTheLanding() {
		let capHeight = LaunchSplashView.capHeight(fitting: Self.window.size)
		let start = pose(0)
		#expect(start.scale == 1 && start.offset == .zero && start.white == 1 && start.backdrop == 1, "it starts where the clock left it")
		var previous = start
		for frame in 1...60 {
			let current = pose(Motion.morph.progress(at: Double(frame) / 60))
			let width = VeritasLockup.width(capHeight: capHeight)
			#expect(abs(current.scale - previous.scale) * width < 160, "frame \(frame): no jump in size")
			#expect(hypot(current.offset.width - previous.offset.width, current.offset.height - previous.offset.height) < 120, "frame \(frame): no jump in place")
			for (now, before) in [(current.white, previous.white), (current.accent, previous.accent), (current.smallCoin, previous.smallCoin)] {
				#expect(abs(now - before) < 0.45, "frame \(frame): no part pops in or out")
			}
			let coin = VeritasLockup.height(capHeight: capHeight) * current.scale
			if coin >= LaunchSplashView.fullCoinMinimum + 15 {
				#expect(current.smallCoin == 0, "frame \(frame): the small coin waits for the last stretch of the move")
			}
			previous = current
		}
		let end = pose(1)
		#expect(abs(VeritasLockup.width(capHeight: capHeight) * end.scale - Self.sidebar.width) < 0.01, "it ends at the sidebar lockup's size")
		#expect(end.offset == CGSize(width: Self.sidebar.midX - Self.window.midX, height: Self.sidebar.midY - Self.window.midY), "and on its centre")
		#expect(end.smallCoin == 1 && end.white == 0 && end.accent == 0, "drawing the sidebar's own small coin in the accent")
	}

	/// Ryan saw the logo jump at the end: the splash went when the spring
	/// finished logically, at its duration, while it was still 9 pt short and
	/// 14% too big, and the sidebar's still lockup appeared under it.
	@Test(.enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion makes the move a fade"))
	func theLogoLeavesOnlyOnceItHasSettledOnTheLanding() async throws {
		let suite = TestDefaults.suite("launch-splash-handoff")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.set(true, forKey: LaunchSplash.drawnOnKey)
		let splash = LaunchSplash(defaults: defaults, reduceMotion: false)
		splash.openFinished()
		let host = NSHostingView(rootView: LaunchSplashView(splash: splash, landing: .sidebar(Self.sidebar)))
		host.frame = Self.window
		let window = NSWindow(contentRect: Self.window, styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = host
		let changes = StageChanges(splash)
		let deadline = Date.now.addingTimeInterval(60)
		while splash.stage != .done, Date.now < deadline {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(splash.stage == .done)
		try #require(changes.times.count == 2, "playing, then handing off, then done")
		let handedOff = changes.times[0], done = changes.times[1]
		let distance = hypot(Self.sidebar.midX - Self.window.midX, Self.sidebar.midY - Self.window.midY)
		var settled = Motion.morph.duration
		while distance * (1 - Motion.morph.progress(at: settled)) > 0.5 { settled += 0.01 }
		#expect(done.timeIntervalSince(handedOff) >= settled, "the still lockup takes over within half a point of where the logo is")
	}

	@Test func theBudgetsWindowWaitsForTheLaunchClock() {
		#expect(!WorkspaceWindow.buildsWorkspace(during: .playing), "building it would stall the clock")
		for stage in [LaunchSplash.Stage.holding, .handingOff, .done] {
			#expect(WorkspaceWindow.buildsWorkspace(during: stage), "\(stage): the logo is still, or gone")
		}
		#expect(WorkspaceWindow.buildsWorkspace(during: nil), "no launch logo")
	}
}

/// When the stage changed, noted as it changes rather than by polling, which
/// can sleep past a stage while other tests hold the main actor.
@MainActor
private final class StageChanges {
	private(set) var times: [Date] = []
	private let splash: LaunchSplash

	init(_ splash: LaunchSplash) {
		self.splash = splash
		watch()
	}

	private func watch() {
		withObservationTracking { _ = splash.stage } onChange: { [weak self] in
			MainActor.assumeIsolated {
				self?.times.append(.now)
				Task { @MainActor in self?.watch() }
			}
		}
	}
}

/// The launch logo's ground is the person's accent, custom colors included.
@MainActor
@Suite(.processGlobals)
struct LaunchBackdropTests {
	@Test(arguments: [AccentChoice.preset(.amethyst), .preset(.matcha), .custom(RGBA(0x0b4f4a)), .custom(RGBA(0xfff3a0))], [NSAppearance.Name.aqua, .darkAqua])
	func theFirstFrameIsThePersonsAccent(accent: AccentChoice, appearance: NSAppearance.Name) throws {
		let before = AccentSelection.shared.choice
		defer { AccentSelection.shared.choice = before }
		AccentSelection.shared.choice = accent
		let host = NSHostingView(rootView: LaunchBackdrop().frame(width: 40, height: 400))
		host.frame.size = CGSize(width: 40, height: 400)
		host.appearance = NSAppearance(named: appearance)
		host.layoutSubtreeIfNeeded()
		let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: bitmap)
		let fill = accent.palette.fill.light
		for (y, share) in [(0, 1.0), (bitmap.pixelsHigh - 1, 0.5)] {
			let drawn = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB))
			for (channel, expected) in [(drawn.redComponent, fill.red), (drawn.greenComponent, fill.green), (drawn.blueComponent, fill.blue)] {
				#expect(abs(channel - expected * share) < 0.03, "\(accent) \(appearance.rawValue), row \(y): drew \(channel), not \(expected * share)")
			}
		}
	}
}
