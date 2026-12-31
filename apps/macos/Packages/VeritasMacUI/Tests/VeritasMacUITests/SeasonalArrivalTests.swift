import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class Arrival {
	var state = SeasonalState.none
	var isCovered = false
	var isStill = false
	let log = EffectLog()
}

/// The seasonal layers come in smoothly as the launch logo lands (design/motion.md, Launch): what the header holds and what sits on
/// the lockup's coin fade in, and a one-time effect waits until the logo is out of its way.
@MainActor
@Suite(.serialized, .processGlobals, .enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion draws them at once"))
struct SeasonalArrivalTests {
	private static let markers = [
		"seasonal.fireworksShown", "seasonal.leavesFell", "seasonal.birthdayShown", "seasonal.januarySparkled", SnowSettling.storageKey,
	]

	private struct Header: View {
		let arrival: Arrival

		var body: some View {
			SeasonalHeaderLayer(state: arrival.state, lockupCenter: CGPoint(x: 60, y: 30), isStill: arrival.isStill)
				.frame(width: 252, height: 80)
		}
	}

	private struct Marks: View {
		let arrival: Arrival

		var body: some View {
			SeasonalLockupMarks(state: arrival.state, coinDiameter: 40, isStill: arrival.isStill)
				.padding(20)
		}
	}

	private struct Title: View {
		let arrival: Arrival

		var body: some View {
			NewYearSparkle(marker: arrival.state.marker(for: .newYear), isStill: arrival.isStill)
				.frame(width: 160, height: 40)
		}
	}

	private static func season(_ layer: SeasonalLayer) -> SeasonalState {
		SeasonalState(layers: [layer], budgetAge: layer == .budgetBirthday ? 1 : nil, newYear: layer == .newYear ? 2027 : nil, day: "2026-12-24")
	}

	/// The season is worked out after the window is up, so it can arrive on a header already on screen.
	@Test(arguments: [SeasonalLayer.snow, .autumnLeaves], [ColorScheme.light, .dark])
	func theHeadersLayersFadeInWhenTheSeasonArrives(layer: SeasonalLayer, scheme: ColorScheme) async throws {
		try await drawn(Header.init, scheme) { arrival, host in
			#expect(await fades(host, in: { arrival.state = Self.season(layer) }, out: { arrival.state = .none }), "\(layer) snaps on")
		}
	}

	@Test(arguments: [SeasonalLayer.snow, .halloween], [ColorScheme.light, .dark])
	func theCoinsMarksFadeInOnceTheLogoHasLanded(layer: SeasonalLayer, scheme: ColorScheme) async throws {
		try await drawn(Marks.init, scheme) { arrival, host in
			arrival.isCovered = true
			arrival.state = Self.season(layer)
			await EffectLog.letRun(host)
			#expect(ink(host) == 0, "the logo lands on a bare coin")
			#expect(await fades(host, in: { arrival.isCovered = false }, out: { arrival.isCovered = true }), "\(layer) snaps on")
		}
	}

	@Test(arguments: [SeasonalLayer.snow, .autumnLeaves], [ColorScheme.light, .dark])
	func theHeadersLayersFadeOutWhenTheSeasonEnds(layer: SeasonalLayer, scheme: ColorScheme) async throws {
		try await drawn(Header.init, scheme) { arrival, host in
			arrival.state = Self.season(layer)
			await EffectLog.letRun(host)
			#expect(await fades(host, in: { arrival.state = .none }, out: { arrival.state = Self.season(layer) }), "\(layer) snaps off")
			#expect(await EffectLog.until(host) { ink(host) == 0 })
		}
	}

	@Test(arguments: [SeasonalLayer.snow, .halloween])
	func theCoinsMarksFadeOutWhenTheSeasonEnds(layer: SeasonalLayer) async throws {
		try await drawn(Marks.init, .light) { arrival, host in
			arrival.state = Self.season(layer)
			await EffectLog.letRun(host)
			#expect(await fades(host, in: { arrival.state = .none }, out: { arrival.state = Self.season(layer) }), "\(layer) snaps off")
			#expect(await EffectLog.until(host) { ink(host) == 0 })
		}
	}

	/// New Year's Day ends the snow while the New Year is still on.
	@Test func aLayerFadesOutWhileAnotherStays() async throws {
		try await drawn(Header.init, .light) { arrival, host in
			let both = SeasonalState(layers: [.snow, .newYear], budgetAge: nil, newYear: 2027, day: "2026-12-24")
			AppPreferences.store.set(both.marker(for: .newYear), forKey: "seasonal.fireworksShown")
			arrival.state = both
			await EffectLog.letRun(host)
			#expect(await fades(host, in: { arrival.state = Self.season(.newYear) }, out: { arrival.state = both }))
		}
	}

	@Test(arguments: [SeasonalLayer.autumnLeaves, .newYear, .budgetBirthday])
	func aOneTimeEffectWaitsForTheLogoToLand(layer: SeasonalLayer) async throws {
		try await drawn(Header.init, .light, planted: false) { arrival, host in
			arrival.isCovered = true
			arrival.state = Self.season(layer)
			await EffectLog.letRun(host)
			#expect(arrival.log.started.isEmpty, "it would play behind the logo")
			arrival.isCovered = false
			#expect(await EffectLog.until(host) { arrival.log.started.count == 1 })
		}
	}

	@Test func januarysSparkleWaitsForTheLogoToLand() async throws {
		try await drawn(Title.init, .light, planted: false) { arrival, host in
			arrival.isCovered = true
			arrival.state = Self.season(.newYear)
			await EffectLog.letRun(host)
			#expect(arrival.log.started.isEmpty)
			arrival.isCovered = false
			#expect(await EffectLog.until(host) { arrival.log.started == [.sparkle] })
		}
	}

	@Test(arguments: [SeasonalLayer.snow, .autumnLeaves])
	func underReduceMotionTheHeadersLayersAreThereAtOnce(layer: SeasonalLayer) async throws {
		try await drawn(Header.init, .light) { arrival, host in
			arrival.isStill = true
			await EffectLog.letRun(host)
			#expect(await !fades(host, in: { arrival.state = Self.season(layer) }, out: { arrival.state = .none }))
			#expect(ink(host) > 0)
			#expect(await !fades(host, in: { arrival.state = .none }, out: { arrival.state = Self.season(layer) }))
			#expect(ink(host) == 0)
		}
	}

	/// The view in a window that's never put on screen. `planted` starts it with the snow settled and the leaves down, so what it draws holds still.
	private func drawn(_ view: (Arrival) -> some View, _ scheme: ColorScheme, planted: Bool = true, _ check: (Arrival, NSView) async throws -> Void) async throws {
		let store = AppPreferences.store
		let kept = Self.markers.map { ($0, store.string(forKey: $0)) }
		defer { for (key, value) in kept { store.set(value, forKey: key) } }
		for key in Self.markers { store.removeObject(forKey: key) }
		if planted {
			store.set(SnowSettling.saved(marker: Self.season(.snow).marker(for: .snow) ?? "", start: .distantPast), forKey: SnowSettling.storageKey)
			store.set(Self.season(.autumnLeaves).marker(for: .autumnLeaves), forKey: "seasonal.leavesFell")
		}
		InputIdle.shared.touch()
		let arrival = Arrival()
		let host = NSHostingView(rootView: Covered(arrival: arrival, content: view(arrival)).environment(\.colorScheme, scheme))
		host.frame = CGRect(origin: .zero, size: host.fittingSize)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		await EffectLog.letRun(host)
		try await check(arrival, host)
	}

	private struct Covered<Content: View>: View {
		let arrival: Arrival
		let content: Content

		var body: some View {
			content
				.environment(\.launchCovers, arrival.isCovered)
				.environment(\.controlActiveState, .key)
				.environment(\.effectStarted) { arrival.log.started.append($0) }
		}
	}

	/// Whether the view is ever caught part of the way in, or out. A slow Mac can miss a fade that short, so it gets more than one.
	private func fades(_ host: NSView, in arrive: () -> Void, out leave: () -> Void) async -> Bool {
		for _ in 0..<8 {
			let before = ink(host)
			arrive()
			var looks: [Double] = []
			for _ in 0..<25 {
				EffectLog.settle(host)
				looks.append(ink(host))
				try? await Task.sleep(for: .milliseconds(16))
			}
			let full = max(before, looks.last ?? 0)
			if full > 0, looks.contains(where: { $0 > full * 0.1 && $0 < full * 0.8 }) { return true }
			leave()
			await EffectLog.letRun(host)
		}
		arrive()
		await EffectLog.letRun(host)
		return false
	}

	/// The strongest paint in the view, which a fade raises and a falling flake doesn't.
	private func ink(_ host: NSView) -> Double {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
		host.cacheDisplay(in: host.bounds, to: rep)
		guard let data = rep.bitmapData, rep.hasAlpha, rep.bitsPerSample == 8 else { return 0 }
		let alpha = rep.bitmapFormat.contains(.alphaFirst) ? 0 : rep.samplesPerPixel - 1
		var strongest: UInt8 = 0
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide { strongest = max(strongest, data[y * rep.bytesPerRow + x * rep.samplesPerPixel + alpha]) }
		}
		return Double(strongest) / 255
	}
}
