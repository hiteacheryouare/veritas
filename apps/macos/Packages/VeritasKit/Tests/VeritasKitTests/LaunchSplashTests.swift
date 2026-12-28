import Foundation
import Testing
import VeritasTestSupport
@testable import VeritasKit

/// The launch logo's order of events (design/motion.md, launch): it never
/// hands off before both its animation and the reopen have finished.
@MainActor
struct LaunchSplashTests {
	let suite = TestDefaults.suite("veritas-launch-splash-tests")

	private func defaults() throws -> UserDefaults {
		let defaults = try #require(UserDefaults(suiteName: suite))
		defaults.removePersistentDomain(forName: suite)
		return defaults
	}

	@Test func theFirstLaunchOnAMacDrawsOnAndLaterOnesDont() throws {
		let defaults = try defaults()
		let first = LaunchSplash(defaults: defaults, reduceMotion: false)
		#expect(first.style == .drawOn)
		first.animationFinished()
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .appear)
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .appear)
		defaults.removePersistentDomain(forName: suite)
	}

	@Test func quittingDuringTheDrawOnKeepsItForTheNextLaunch() throws {
		let defaults = try defaults()
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .drawOn)
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .drawOn, "the first never finished")
		defaults.removePersistentDomain(forName: suite)
	}

	@Test func skippingTheDrawOnUsesItUp() throws {
		let defaults = try defaults()
		LaunchSplash(defaults: defaults, reduceMotion: false).skip()
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .appear)
		defaults.removePersistentDomain(forName: suite)
	}

	@Test func theFadeAndTheLaterLogoNeverWriteTheFlag() throws {
		let defaults = try defaults()
		let fade = LaunchSplash(defaults: defaults, reduceMotion: true)
		fade.animationFinished()
		#expect(!defaults.bool(forKey: LaunchSplash.drawnOnKey))
		defaults.removePersistentDomain(forName: suite)
	}

	@Test func reduceMotionFadesAndKeepsTheDrawOnForLater() throws {
		let defaults = try defaults()
		#expect(LaunchSplash(defaults: defaults, reduceMotion: true).style == .fade)
		#expect(LaunchSplash(defaults: defaults, reduceMotion: false).style == .drawOn, "the first launch without Reduce Motion still draws on")
		#expect(LaunchSplash(defaults: defaults, reduceMotion: true).style == .fade)
		defaults.removePersistentDomain(forName: suite)
	}

	@Test func aReopenSlowerThanTheAnimationHoldsTheLogo() throws {
		let splash = LaunchSplash(defaults: try defaults(), reduceMotion: false)
		#expect(splash.stage == .playing)
		splash.animationFinished()
		#expect(splash.stage == .holding, "the empty state never shows while the budget opens")
		#expect(splash.isShown)
		splash.openFinished()
		#expect(splash.stage == .handingOff)
		splash.handoffFinished()
		#expect(splash.stage == .done)
		#expect(!splash.isShown)
	}

	@Test func aReopenFasterThanTheAnimationWaitsForIt() throws {
		let splash = LaunchSplash(defaults: try defaults(), reduceMotion: false)
		splash.openFinished()
		#expect(splash.stage == .playing, "the animation plays out")
		splash.handoffFinished()
		#expect(splash.stage == .playing, "a stray handoff callback changes nothing")
		splash.animationFinished()
		#expect(splash.stage == .handingOff)
	}

	@Test func aClickSkipsStraightToTheWindow() throws {
		let splash = LaunchSplash(defaults: try defaults(), reduceMotion: false)
		splash.openFinished()
		splash.skip()
		#expect(splash.stage == .done, "no handoff after a skip")
		splash.animationFinished()
		#expect(splash.stage == .done)
	}

	@Test func aSkipWhileTheBudgetOpensHoldsUntilItHas() throws {
		let splash = LaunchSplash(defaults: try defaults(), reduceMotion: false)
		splash.skip()
		#expect(splash.stage == .holding)
		splash.openFinished()
		#expect(splash.stage == .done)
	}

	@Test func aSkipDuringTheHandoffEndsIt() throws {
		let splash = LaunchSplash(defaults: try defaults(), reduceMotion: false)
		splash.animationFinished()
		splash.openFinished()
		#expect(splash.stage == .handingOff)
		splash.skip()
		#expect(splash.stage == .done)
	}
}
