import AppKit
import SwiftUI
import Testing
import VeritasTestSupport
@testable import VeritasDesign

@MainActor
@Suite(.serialized)
struct BusyGateTests {
	@Observable
	final class Work {
		var isBusy = false
		var isShown = false
	}

	private struct Probe: View {
		@Bindable var work: Work
		let clock: ManualClock
		var body: some View {
			Color.clear.busyGate(work.isBusy, clock: clock, shows: $work.isShown)
		}
	}

	private let clock = ManualClock()
	private let delay = Duration.seconds(Motion.Duration.readyGate)
	private let minimum = Duration.seconds(Motion.Duration.busyMinimum)
	private let tick = Duration.milliseconds(1)

	@Test func aShortWaitShowsNothing() async throws {
		let (work, window) = hosted()
		defer { window.close() }
		work.isBusy = true
		try #require(await clock.untilSleeping(1))
		clock.advance(by: delay - tick)
		try await Task.sleep(for: .milliseconds(50))
		#expect(!work.isShown, "nothing shows before \(Motion.Duration.readyGate) seconds")
		work.isBusy = false
		try #require(await until { clock.sleeping == 0 })
		clock.advance(by: delay)
		try await Task.sleep(for: .milliseconds(50))
		#expect(!work.isShown)
	}

	@Test func onceShownItStaysLongEnoughToBeSeen() async throws {
		let (work, window) = hosted()
		defer { window.close() }
		work.isBusy = true
		try #require(await clock.untilSleeping(1))
		clock.advance(by: delay)
		try #require(await until { work.isShown })
		try #require(await clock.untilSleeping(1))
		work.isBusy = false
		clock.advance(by: minimum - tick)
		try await Task.sleep(for: .milliseconds(50))
		#expect(work.isShown, "it stays for all of its \(Motion.Duration.busyMinimum) seconds")
		clock.advance(by: tick)
		#expect(await until { !work.isShown }, "then it leaves")
	}

	private func hosted() -> (Work, NSWindow) {
		_ = NSApplication.shared
		let work = Work()
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = NSHostingView(rootView: Probe(work: work, clock: clock).veritasRootTint())
		return (work, window)
	}

	private func until(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<1_000 where !condition() {
			try? await Task.sleep(for: .milliseconds(10))
		}
		return condition()
	}
}
