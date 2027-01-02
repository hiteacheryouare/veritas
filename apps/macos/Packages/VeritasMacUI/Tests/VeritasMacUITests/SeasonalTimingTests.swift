import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class Season {
	var state: SeasonalState
	var isActive = true
	var isCovered = false
	let isStill: Bool
	let log = EffectLog()

	init(_ state: SeasonalState, isStill: Bool) {
		self.state = state
		self.isStill = isStill
	}
}

/// A seasonal drawing plays once per event, in front of someone: in an active window, once the
/// launch logo has landed, never under Reduce Motion, and never because a preview used it up. The
/// headers here sit in a window that's never put on screen.
@MainActor
@Suite(.serialized, .processGlobals)
struct SeasonalTimingTests {
	private struct Header: View {
		let season: Season

		var body: some View {
			SeasonalHeader(state: season.state) {
				HStack {
					SidebarLockup(seasonal: season.state)
					if let age = season.state.budgetAge { BirthdayStamp(age: age, seasonal: season.state) }
				}
				.padding(Spacing.s4)
				.frame(width: Size.sidebar, height: 80, alignment: .topLeading)
			}
			.environment(\.controlActiveState, season.isActive ? .key : .inactive)
			.environment(\.launchCovers, season.isCovered)
			.environment(\.holdsStill, season.isStill)
			.environment(\.effectStarted) { season.log.started.append($0) }
		}
	}

	private nonisolated static let january = SeasonalState(layers: [.newYear], budgetAge: nil, day: "2027-01-01")
	private nonisolated static let december = SeasonalState(layers: [.snow], budgetAge: nil, day: "2026-12-04")
	private nonisolated static let birthday = SeasonalState(layers: [.budgetBirthday], budgetAge: 3, day: "2027-03-10")

	@Test(arguments: [(january, [OneTimeEffect.coin]), (december, [.coin, .frost]), (birthday, [.stamp])])
	func aDayThatArrivesInAnOpenWindowPlaysOnce(state: SeasonalState, effects: [OneTimeEffect]) async throws {
		try await withHeader(.none) { season, host in
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty)
			season.state = state
			#expect(await EffectLog.until(host) { season.log.started.count == effects.count })
			await EffectLog.letRun(host)
			#expect(Set(season.log.started) == Set(effects) && season.log.started.count == effects.count)
			try await openHeader(state) { again, host in
				await EffectLog.letRun(host)
				#expect(again.log.started.isEmpty, "a second window the same day is quiet")
			}
		}
	}

	@Test func theCoinTurnsEachDayAndTheFrostGrowsOnceAYear() async throws {
		try await withHeader(Self.december) { season, host in
			#expect(await EffectLog.until(host) { season.log.started.count == 2 })
			season.state = SeasonalState(layers: [.snow], budgetAge: nil, day: "2026-12-05")
			#expect(await EffectLog.until(host) { season.log.count(.coin) == 2 })
			await EffectLog.letRun(host)
			#expect(season.log.count(.frost) == 1)
			season.state = SeasonalState(layers: [.snow], budgetAge: nil, day: "2027-12-01")
			#expect(await EffectLog.until(host) { season.log.count(.frost) == 2 })
		}
	}

	@Test func itWaitsForAnActiveWindowClearOfTheLaunchLogo() async throws {
		try await withHeader(Self.december, isActive: false, isCovered: true) { season, host in
			await EffectLog.letRun(host)
			season.isActive = true
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty, "the launch logo still covers it")
			season.isActive = false
			season.isCovered = false
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty, "the window is in the background")
			#expect(SeasonalPlays().isDue("frost", marker: "2026", isPreview: false), "so it isn't used up")
			season.isActive = true
			#expect(await EffectLog.until(host) { season.log.started.count == 2 })
		}
	}

	@Test func underReduceMotionNothingPlaysAndNothingIsUsedUp() async throws {
		try await withHeader(Self.december, isStill: true) { season, host in
			await EffectLog.letRun(host)
			#expect(season.log.started.isEmpty)
			#expect(SeasonalPlays().isDue("frost", marker: "2026", isPreview: false))
		}
	}

	@Test func aPreviewNeverUsesUpTheRealDay() async throws {
		let pretend = SeasonalState(layers: [.snow], budgetAge: nil, day: "2026-12-04", isPretend: true)
		try await withHeader(pretend) { season, host in
			#expect(await EffectLog.until(host) { season.log.started.count == 2 })
			season.state = Self.december
			#expect(await EffectLog.until(host) { season.log.started.count == 4 }, "the real day still plays")
		}
	}

	@Test func anotherWindowThatWaitedStaysQuietOnceOneHasPlayed() async throws {
		try await withHeader(Self.birthday, isActive: false) { behind, behindHost in
			try await openHeader(Self.birthday) { season, host in
				#expect(await EffectLog.until(host) { season.log.count(.stamp) == 1 })
			}
			behind.isActive = true
			await EffectLog.letRun(behindHost)
			#expect(behind.log.started.isEmpty)
		}
	}

	private func withHeader(
		_ state: SeasonalState, isActive: Bool = true, isCovered: Bool = false, isStill: Bool = false,
		_ body: (Season, NSView) async throws -> Void
	) async throws {
		func forget() {
			for key in AppPreferences.store.dictionaryRepresentation().keys where key.hasPrefix("seasonal.play") || key.hasPrefix("seasonal.preview") {
				AppPreferences.store.removeObject(forKey: key)
			}
		}
		forget()
		defer { forget() }
		try await openHeader(state, isActive: isActive, isCovered: isCovered, isStill: isStill, body)
	}

	private func openHeader(
		_ state: SeasonalState, isActive: Bool = true, isCovered: Bool = false, isStill: Bool = false,
		_ body: (Season, NSView) async throws -> Void
	) async throws {
		let season = Season(state, isStill: isStill)
		season.isActive = isActive
		season.isCovered = isCovered
		let host = NSHostingView(rootView: Header(season: season))
		host.frame = CGRect(origin: .zero, size: host.fittingSize)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		try await body(season, host)
	}
}
