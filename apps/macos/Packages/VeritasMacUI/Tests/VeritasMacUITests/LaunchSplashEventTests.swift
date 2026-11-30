import AppKit
import Testing
import VeritasDesign
@testable import VeritasMacUI

@MainActor
struct LaunchSplashEventTests {
	private func window() -> NSWindow {
		NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
	}

	@Test func aClickInAnotherWindowIsNotTheSplashsToSwallow() {
		let covered = window()
		#expect(LaunchSplashView.covers(covered, splashWindow: covered))
		#expect(!LaunchSplashView.covers(window(), splashWindow: covered), "a second window, a sheet or an alert")
		#expect(!LaunchSplashView.covers(nil, splashWindow: covered))
		#expect(!LaunchSplashView.covers(covered, splashWindow: nil), "before the window is known nothing is swallowed")
	}

	@Test func theSidebarLandingSwapsToTheSmallCoinBeforeTheFullCoinGoesUnder33() {
		let sidebarCap: CGFloat = 13
		#expect(LaunchSplashView.landsBelowFullCoin(sidebarCap))
		#expect(!LaunchSplashView.landsBelowFullCoin(36), "the empty state's lockup keeps the full coin")
		#expect(LaunchSplashView.smallCoinShare(coinDiameter: 120) == 0)
		#expect(LaunchSplashView.smallCoinShare(coinDiameter: 33) == 1)
		var diameter: CGFloat = 200
		while diameter >= 33 {
			let share = LaunchSplashView.smallCoinShare(coinDiameter: diameter)
			#expect(share < 1 || diameter == 33 || diameter < 48, "the swap finishes only as the coin reaches the minimum")
			diameter -= 1
		}
		#expect(LaunchSplashView.smallCoinShare(coinDiameter: 20) == 1, "below the minimum only the small coin shows")
	}
}
