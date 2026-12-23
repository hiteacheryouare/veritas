import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class SparkleTitle {
	var marker: String?
	var isPreview = false
	var isStill = false
	var isWindowActive = true
	let log = EffectLog()
}

private struct SparkleHost: View {
	let title: SparkleTitle

	var body: some View {
		NewYearSparkle(marker: title.marker, isPreview: title.isPreview, isStill: title.isStill)
			.environment(\.controlActiveState, title.isWindowActive ? .key : .inactive)
			.frame(width: 160, height: 40)
			.environment(\.effectStarted) { title.log.started.append($0) }
	}
}

@MainActor
@Observable
private final class HeaderSeason {
	var state = SeasonalState.none
	var isWindowActive = true
	var isStill = false
	let log = EffectLog()
	/// Each marker as it stood when an effect started.
	var markersAtStart: [OneTimeEffect: [String: String]] = [:]
}

/// A one-time seasonal effect plays from the moment its layer turns on, not
/// from when the sidebar header first appeared: a window open since the
/// afternoon still sees the New Year's fireworks at six, and Thanksgiving
/// week's leaves still fall when the week starts with the window open.
/// Whether an effect started is read from `effectStarted`, and whether it may
/// play again from its stored marker, so a runner that misses a short burst on
/// screen still gets the right answer.
@MainActor
@Suite(.serialized)
struct SeasonalTimingTests {
	private static let size = CGSize(width: 252, height: 80)
	private static let lockup = CGPoint(x: 60, y: 30)
	private static let markers = [
		"seasonal.fireworksShown", "seasonal.fireworksPreviewed", "seasonal.leavesFell", "seasonal.leavesPreviewed",
		"seasonal.birthdayShown", "seasonal.birthdayPreviewed", "seasonal.januarySparkled", "seasonal.januarySparklePreviewed",
	]
	/// Longer than the fireworks' whole burst.
	private static let headerUpFor: Duration = .seconds(Motion.Duration.fireworks + 0.6)
	private static let patience = EffectLog.patience

	private struct Header: View {
		let season: HeaderSeason

		var body: some View {
			SeasonalHeaderLayer(state: season.state, lockupCenter: SeasonalTimingTests.lockup, isStill: season.isStill)
				.environment(\.controlActiveState, season.isWindowActive ? .key : .inactive)
				.environment(\.effectStarted) { effect in
					season.log.started.append(effect)
					season.markersAtStart[effect] = SeasonalTimingTests.storedMarkers()
				}
				.frame(width: SeasonalTimingTests.size.width, height: SeasonalTimingTests.size.height)
		}
	}

	@Test func fireworksStartWhenTheNewYearStartsInAHeaderThatOpenedEarlier() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			#expect(season.log.started.isEmpty)
			season.state = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027)
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 }, "the burst never starts")
		}
	}

	@Test func fireworksDrawInAHeaderThatOpensOnTheNewYear() async throws {
		var drew = false
		for _ in 0..<5 where !drew {
			try await withHeader(SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027)) { season, host in
				#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 })
				drew = await Self.inksWithin(.seconds(Motion.Duration.fireworks), host)
			}
		}
		#expect(drew, "the fireworks never drew in five tries")
	}

	@Test func leavesStartAboveTheHeaderWhenThanksgivingWeekStartsInAHeaderThatOpenedEarlier() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			season.state = SeasonalState(layers: [.autumnLeaves], budgetAge: nil)
			Self.settle(host)
			#expect(Self.inked(host) == 0, "the leaves are already partway down the header the moment the week starts")
		}
	}

	@Test func leavesStartAboveAHeaderThatOpensInThanksgivingWeek() async throws {
		try await withHeader(SeasonalState(layers: [.autumnLeaves], budgetAge: nil)) { _, host in
			#expect(Self.inked(host) == 0)
		}
	}

	@Test func aBurstWaitingInAnInactiveWindowIsNotMarkedShownUntilItPlays() async throws {
		let newYear = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
		try await withHeader(newYear, isWindowActive: false) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			#expect(season.log.started.isEmpty)
			#expect(Self.inked(host) == 0)
			#expect(Self.string("seasonal.fireworksShown") == nil, "a launch in the background never uses up the burst")
			InputIdle.shared.touch()
			season.isWindowActive = true
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 }, "the burst plays once the window is active")
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "nothing keeps drawing once the burst is done")
		}
	}

	@Test func aNewYearShownOnTheEveningOfDecember31IsNotShownAgainOnJanuary1() async throws {
		let januaryFirst = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
		try await withHeader(januaryFirst, planted: ["seasonal.fireworksShown": "2027"]) { season, host in
			#expect(januaryFirst.marker(for: .newYear) == Self.string("seasonal.fireworksShown"), "already shown, so not due")
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty)
		}
	}

	private static let newYearsEve = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31")
	private static let newYearsDay = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
	private static let birthday = SeasonalState(layers: [.budgetBirthday], budgetAge: 1, day: "2027-03-10")

	@Test func leavesFallLandAndHoldStillWhenThanksgivingWeekStartsMidSession() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: .seconds(0.5))
			season.state = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-23")
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 }, "the leaves never start")
			#expect(season.markersAtStart[.leaves]?["seasonal.leavesFell"] == nil, "the fall isn't recorded before the leaves land")
			#expect(await Self.inksWithin(Self.patience, host), "a leaf comes into the header")
			#expect(await Self.recorded("seasonal.leavesFell", "2026-11-23", within: .seconds(Leaves.landing) + Self.patience))
			Self.settle(host)
			let rows = Self.inkedRows(host)
			#expect(!rows.isEmpty, "the leaves stay on the header once they land")
			#expect(rows.allSatisfy { $0 >= 0.5 }, "they rest along the bottom edge, rows \(rows)")
			let landed = Self.picture(host)
			try await Task.sleep(for: .milliseconds(400))
			Self.settle(host)
			#expect(Self.picture(host) == landed, "nothing moves once the leaves have landed")
		}
	}

	@Test func leavesThatFellTodayAreAlreadyRestingInAHeaderOpenedLater() async throws {
		let thanksgiving = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-26")
		try await withHeader(.none, planted: ["seasonal.leavesFell": "2026-11-26"]) { _, _ in
			try await reopenedHeader(thanksgiving) { again, host in
				let rows = Self.inkedRows(host)
				#expect(!rows.isEmpty && rows.allSatisfy { $0 >= 0.5 }, "rows \(rows)")
				#expect(again.log.started.isEmpty)
			}
		}
	}

	@Test func theBirthdayBurstPlaysWhenTheBirthdayArrivesMidSessionAndOnlyOnce() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: .seconds(0.5))
			season.state = Self.birthday
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 1 }, "the burst plays")
			#expect(Self.string("seasonal.birthdayShown") == "2027-03-10")
			#expect(await Self.clears(host, within: Self.patience), "the burst ends")
			#expect(season.log.started == [.confetti], "one birthday, one burst")
			try await reopenedHeader(Self.birthday) { again, host in
				#expect(Self.birthday.marker(for: .budgetBirthday) == Self.string("seasonal.birthdayShown"), "already shown, so not due")
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "a second window the same day stays quiet")
			}
		}
	}

	@Test func aBirthdayInABackgroundWindowWaitsUntilTheWindowIsActive() async throws {
		try await withHeader(Self.birthday, isWindowActive: false) { season, host in
			try await Task.sleep(for: .seconds(1))
			#expect(season.log.started.isEmpty)
			#expect(Self.string("seasonal.birthdayShown") == nil, "a launch in the background never uses up the burst")
			InputIdle.shared.touch()
			season.isWindowActive = true
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 1 }, "the burst plays once the window is active")
			#expect(Self.string("seasonal.birthdayShown") == "2027-03-10")
		}
	}

	@Test func underReduceMotionNoBurstPlaysAndNoneIsUsedUp() async throws {
		try await withHeader(.none, isStill: true) { season, host in
			season.state = SeasonalState(layers: [.newYear, .budgetBirthday], budgetAge: 1, newYear: 2027, day: "2027-01-01")
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty)
			#expect(Self.inked(host) == 0)
			#expect(Self.string("seasonal.fireworksShown") == nil)
			#expect(Self.string("seasonal.birthdayShown") == nil)
		}
	}

	@Test func theNewYearPlayedOnDecember31sEveningStaysQuietWhenMidnightPasses() async throws {
		try await withHeader(Self.newYearsEve) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 })
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = Self.newYearsDay
			#expect(Self.newYearsDay.marker(for: .newYear) == Self.string("seasonal.fireworksShown"), "already shown, so not due")
			await EffectLog.letRun(host)
			#expect(season.log.count(.fireworks) == 1, "midnight doesn't start a second burst")
			try await reopenedHeader(Self.newYearsDay) { again, host in
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "nor does opening the app on January 1")
			}
		}
	}

	@Test func aPretendNewYearDoesNotUseUpTheRealOne() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(pretend) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 }, "the preview plays")
			#expect(await Self.recorded("seasonal.fireworksPreviewed", "pretend 2027", within: Self.patience))
			#expect(Self.string("seasonal.fireworksShown") == nil)
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = Self.newYearsEve
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 2 }, "the real New Year still plays")
		}
	}

	@Test func aNewYearThatBecomesDueDuringAPreviewPlaysOnceThePreviewEnds() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(pretend) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 }, "the preview plays")
			Self.settle(host)
			season.state = Self.newYearsEve
			#expect(await Self.recorded("seasonal.fireworksPreviewed", "pretend 2027", within: Self.patience))
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 2 }, "the real New Year follows the preview")
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience))
			#expect(season.log.count(.fireworks) == 2)
		}
	}

	@Test func aPreviewBetweenTheEveAndTheDayDoesNotReplayTheRealNewYear() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(Self.newYearsEve) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 })
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = pretend
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 2 }, "the preview plays")
			#expect(await Self.recorded("seasonal.fireworksPreviewed", "pretend 2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			#expect(Self.newYearsDay.marker(for: .newYear) == Self.string("seasonal.fireworksShown"), "the real New Year is still used up")
			try await reopenedHeader(Self.newYearsDay) { again, host in
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "so January 1 stays quiet")
			}
		}
	}

	private static let thanksgiving = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-26")
	private static let pretendThanksgiving = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-26", isPretend: true)
	private static let pretendBirthday = SeasonalState(layers: [.budgetBirthday], budgetAge: 1, day: "2027-03-10", isPretend: true)
	private static let landed: Duration = .seconds(Leaves.landing) + patience

	@Test func aPretendLeafFallDoesNotUseUpTheRealOne() async throws {
		try await withHeader(Self.pretendThanksgiving) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 }, "the preview falls")
			#expect(await Self.recorded("seasonal.leavesPreviewed", "pretend 2026-11-26", within: Self.landed))
			#expect(Self.string("seasonal.leavesFell") == nil)
			season.state = Self.thanksgiving
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 2 }, "the real leaves still fall")
		}
	}

	@Test func leavesThatComeDueDuringAPreviewFallOnceThePreviewLands() async throws {
		try await withHeader(Self.pretendThanksgiving) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 }, "the preview falls")
			Self.settle(host)
			season.state = Self.thanksgiving
			#expect(await Self.recorded("seasonal.leavesPreviewed", "pretend 2026-11-26", within: Self.landed))
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 2 }, "the real leaves follow the preview")
			#expect(await Self.recorded("seasonal.leavesFell", "2026-11-26", within: Self.landed))
			await EffectLog.letRun(host)
			#expect(season.log.count(.leaves) == 2)
		}
	}

	@Test func aLeafPreviewAfterTheLeavesFellDoesNotMakeThemFallAgain() async throws {
		try await withHeader(Self.thanksgiving) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 })
			#expect(await Self.recorded("seasonal.leavesFell", "2026-11-26", within: Self.landed))
			season.state = Self.pretendThanksgiving
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 2 }, "the preview falls")
			#expect(await Self.recorded("seasonal.leavesPreviewed", "pretend 2026-11-26", within: Self.landed))
			#expect(Self.thanksgiving.marker(for: .autumnLeaves) == Self.string("seasonal.leavesFell"), "the real fall is still used up")
			try await reopenedHeader(Self.thanksgiving) { again, host in
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "so a window opened later shows them resting")
			}
		}
	}

	@Test func aPretendBirthdayDoesNotUseUpTheRealOne() async throws {
		try await withHeader(Self.pretendBirthday) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 1 }, "the preview plays")
			#expect(Self.string("seasonal.birthdayPreviewed") == "pretend 2027-03-10")
			#expect(Self.string("seasonal.birthdayShown") == nil)
			season.state = Self.birthday
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 2 }, "the real birthday still plays")
			#expect(Self.string("seasonal.birthdayShown") == "2027-03-10")
		}
	}

	@Test func aBirthdayPreviewAfterTheRealOneDoesNotReplayIt() async throws {
		try await withHeader(Self.birthday) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 1 })
			season.state = Self.pretendBirthday
			#expect(await EffectLog.until(host) { season.log.count(.confetti) == 2 }, "the preview plays")
			#expect(Self.birthday.marker(for: .budgetBirthday) == Self.string("seasonal.birthdayShown"), "the real birthday is still used up")
			try await reopenedHeader(Self.birthday) { again, host in
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "so a second window the same day stays quiet")
			}
		}
	}

	@Test func januarysSparklePlaysOncePerNewYearWhenItsTitleComesUpMidSession() async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		let idleLimit = InputIdle.shared.limit
		InputIdle.shared.limit = .seconds(3600)
		defer { InputIdle.shared.limit = idleLimit }
		InputIdle.shared.touch()
		let title = SparkleTitle()
		let (window, host) = Self.show(SparkleHost(title: title), size: CGSize(width: 160, height: 40))
		defer { window.orderOut(nil); window.close() }
		try await Task.sleep(for: .seconds(0.5))
		#expect(title.log.started.isEmpty)

		title.marker = "2027"
		#expect(await EffectLog.until(host) { title.log.count(.sparkle) == 1 }, "January's title sparkles when it comes up")
		#expect(Self.string("seasonal.januarySparkled") == "2027")
		#expect(await Self.clears(host, within: Self.patience), "the sparkle ends")

		title.marker = nil
		await EffectLog.letRun(host)
		title.marker = "2027"
		await EffectLog.letRun(host)
		#expect(title.log.count(.sparkle) == 1, "stepping away and back, or midnight passing, doesn't sparkle again")

		title.isPreview = true
		title.marker = "pretend 2027"
		#expect(await EffectLog.until(host) { title.log.count(.sparkle) == 2 }, "a preview plays on its own marker")
		#expect(Self.string("seasonal.januarySparklePreviewed") == "pretend 2027")
		#expect(Self.string("seasonal.januarySparkled") == "2027", "the preview leaves the real New Year used up")

		title.isPreview = false
		title.marker = "2027"
		await EffectLog.letRun(host)
		#expect(title.log.count(.sparkle) == 2, "so January 1 doesn't sparkle again")
	}

	@Test func januarysSparkleUnderReduceMotionIsNotUsedUp() async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		let idleLimit = InputIdle.shared.limit
		InputIdle.shared.limit = .seconds(3600)
		defer { InputIdle.shared.limit = idleLimit }
		InputIdle.shared.touch()
		let title = SparkleTitle()
		title.isStill = true
		let (window, host) = Self.show(SparkleHost(title: title), size: CGSize(width: 160, height: 40))
		defer { window.orderOut(nil); window.close() }
		title.marker = "2027"
		await EffectLog.letRun(host)
		#expect(title.log.started.isEmpty)
		#expect(Self.inked(host) == 0)
		#expect(Self.string("seasonal.januarySparkled") == nil)
	}

	@Test func aNewYearPlayedInOneWindowStaysQuietWhenAWindowThatWasAlreadyOpenComesForward() async throws {
		try await withHeader(Self.newYearsDay) { season, host in
			try await reopenedHeader(Self.newYearsDay, isWindowActive: false) { other, otherHost in
				#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 })
				#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
				#expect(await Self.clears(host, within: Self.patience))
				#expect(other.log.started.isEmpty, "the window behind waits its turn")
				season.isWindowActive = false
				other.isWindowActive = true
				await EffectLog.letRun(otherHost)
				#expect(other.log.started.isEmpty, "switching to the other window doesn't replay the New Year")
				#expect(Self.inked(otherHost) == 0)
			}
		}
	}

	@Test func leavesThatLandInOneWindowAreRestingInAWindowThatWasAlreadyOpen() async throws {
		try await withHeader(Self.thanksgiving) { season, host in
			try await reopenedHeader(Self.thanksgiving, isWindowActive: false) { other, otherHost in
				#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 })
				#expect(await Self.recorded("seasonal.leavesFell", "2026-11-26", within: Self.landed))
				#expect(await EffectLog.until(otherHost) { !Self.inkedRows(otherHost).isEmpty }, "the leaves show up resting in the window behind")
				let rows = Self.inkedRows(otherHost)
				#expect(rows.allSatisfy { $0 >= 0.5 }, "along its bottom edge, rows \(rows)")
				season.isWindowActive = false
				other.isWindowActive = true
				await EffectLog.letRun(otherHost)
				#expect(other.log.started.isEmpty, "switching to the other window doesn't make them fall again")
			}
		}
	}

	@Test func aNewYearThatArrivesWhileThePersonIsAwayWaitsForTheirNextInput() async throws {
		try await withHeader(.none) { season, host in
			InputIdle.shared.limit = .milliseconds(200)
			InputIdle.shared.touch()
			#expect(await EffectLog.until(host) { InputIdle.shared.isIdle })
			season.state = Self.newYearsDay
			try await Task.sleep(for: Self.headerUpFor)
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty, "nobody is there to see it")
			#expect(Self.string("seasonal.fireworksShown") == nil, "so it isn't used up")
			InputIdle.shared.limit = .seconds(3600)
			InputIdle.shared.touch()
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 }, "the first input after the break starts the burst")
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
		}
	}

	@Test func leavesCaughtMidFallWhenTheWindowWentInactiveEndUpRestingOnceItIsBack() async throws {
		try await withHeader(Self.thanksgiving) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.leaves) == 1 })
			#expect(await EffectLog.until(host) { !Self.inkedRows(host).isEmpty }, "a leaf comes into the header")
			season.isWindowActive = false
			Self.settle(host)
			try await Task.sleep(for: .seconds(Leaves.landing + 1))
			InputIdle.shared.touch()
			season.isWindowActive = true
			let resting = await EffectLog.until(host, Self.landed) {
				let rows = Self.inkedRows(host)
				return !rows.isEmpty && rows.allSatisfy { $0 >= 0.5 }
			}
			#expect(resting, "no leaf hangs in mid-air, rows \(Self.inkedRows(host))")
			let landed = Self.picture(host)
			try await Task.sleep(for: .milliseconds(400))
			Self.settle(host)
			#expect(Self.picture(host) == landed, "and once resting they stay still")
		}
	}

	@Test func fireworksCaughtMidBurstWhenTheWindowWentInactiveDoNotHangInTheHeader() async throws {
		try await withHeader(Self.newYearsDay) { season, host in
			#expect(await EffectLog.until(host) { season.log.count(.fireworks) == 1 })
			#expect(await Self.inksWithin(Self.patience, host), "the burst draws")
			season.isWindowActive = false
			Self.settle(host)
			try await Task.sleep(for: .seconds(Motion.Duration.fireworks + 0.5))
			InputIdle.shared.touch()
			season.isWindowActive = true
			#expect(await Self.clears(host, within: Self.patience), "no frozen sparks are left over the lockup")
		}
	}

	/// design/system.md §9: the New Year plays "the first time the app is active".
	/// January's sparkle waits for an active window, as the header's burst does.
	@Test func januarysSparkleInAnInactiveWindowWaitsUntilTheWindowIsActive() async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		let idleLimit = InputIdle.shared.limit
		InputIdle.shared.limit = .seconds(3600)
		defer { InputIdle.shared.limit = idleLimit }
		InputIdle.shared.touch()
		let title = SparkleTitle()
		title.isWindowActive = false
		let (window, host) = Self.show(SparkleHost(title: title), size: CGSize(width: 160, height: 40))
		defer { window.orderOut(nil); window.close() }
		title.marker = "2027"
		await EffectLog.letRun(host)
		#expect(title.log.started.isEmpty, "nobody is looking at the window")
		#expect(Self.string("seasonal.januarySparkled") == nil, "so the sparkle isn't used up")
		title.isWindowActive = true
		await EffectLog.letRun(host)
		#expect(title.log.count(.sparkle) == 1, "it plays once, when the window is active")
	}

	private func withHeader(
		_ state: SeasonalState,
		isWindowActive: Bool = true,
		isStill: Bool = false,
		planted: [String: String] = [:],
		_ body: (HeaderSeason, NSHostingView<Header>) async throws -> Void
	) async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		for (key, value) in planted { AppPreferences.store.set(value, forKey: key) }
		let idleLimit = InputIdle.shared.limit
		InputIdle.shared.limit = .seconds(3600)
		defer { InputIdle.shared.limit = idleLimit }
		InputIdle.shared.touch()
		let season = HeaderSeason()
		season.state = state
		season.isWindowActive = isWindowActive
		season.isStill = isStill
		let (window, host) = Self.show(Header(season: season), size: Self.size)
		defer { window.orderOut(nil); window.close() }
		try await body(season, host)
	}

	/// A second header opened later in the same run, with whatever the first recorded.
	private func reopenedHeader(_ state: SeasonalState, isWindowActive: Bool = true, _ body: (HeaderSeason, NSHostingView<Header>) async throws -> Void) async throws {
		let season = HeaderSeason()
		season.state = state
		season.isWindowActive = isWindowActive
		let (window, host) = Self.show(Header(season: season), size: Self.size)
		defer { window.orderOut(nil); window.close() }
		try await body(season, host)
	}

	private static func storedMarkers() -> [String: String] {
		var stored: [String: String] = [:]
		for key in markers { stored[key] = string(key) }
		return stored
	}

	private static func show<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
		let host = NSHostingView(rootView: view)
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		window.makeKey()
		settle(host)
		return (window, host)
	}

	/// Whether `key` holds `value` before `limit` runs out.
	private static func recorded(_ key: String, _ value: String, within limit: Duration) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			if string(key) == value { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return string(key) == value
	}

	/// Whether the header is blank again before `limit` runs out.
	private static func clears(_ host: NSView, within limit: Duration) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			settle(host)
			if inked(host) == 0 { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return false
	}

	private static func string(_ key: String) -> String? {
		AppPreferences.store.string(forKey: key)
	}

	/// How far down the header each row holding paint sits, from 0 at the top to 1 at the bottom.
	private static func inkedRows(_ host: NSView) -> [Double] {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
		host.cacheDisplay(in: host.bounds, to: rep)
		return (0..<rep.pixelsHigh).filter { y in
			(0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
		}.map { Double($0) / Double(rep.pixelsHigh) }
	}

	private static func picture(_ host: NSView) -> Data? {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
		host.cacheDisplay(in: host.bounds, to: rep)
		return rep.tiffRepresentation
	}

	private static func settle(_ host: NSView) {
		EffectLog.settle(host)
	}

	/// Whether anything draws in the header before `limit` runs out.
	private static func inksWithin(_ limit: Duration, _ host: NSView) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			settle(host)
			if inked(host) > 0 { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return false
	}

	/// How many of the header's pixels hold paint.
	private static func inked(_ host: NSView) -> Int {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
		host.cacheDisplay(in: host.bounds, to: rep)
		var count = 0
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
				count += 1
			}
		}
		return count
	}
}
