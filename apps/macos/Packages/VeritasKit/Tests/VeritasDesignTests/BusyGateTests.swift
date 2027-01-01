import AppKit
import SwiftUI
import Testing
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
		var body: some View {
			Color.clear.busyGate(work.isBusy, shows: $work.isShown)
		}
	}

	@Test func aShortWaitShowsNothing() async throws {
		let (work, window) = hosted()
		defer { window.close() }
		work.isBusy = true
		try await Task.sleep(for: .milliseconds(80))
		work.isBusy = false
		try await Task.sleep(for: .milliseconds(400))
		#expect(!work.isShown)
	}

	@Test func onceShownItStaysLongEnoughToBeSeen() async throws {
		let (work, window) = hosted()
		defer { window.close() }
		work.isBusy = true
		try #require(await until { work.isShown })
		let shown = ContinuousClock.now
		work.isBusy = false
		try #require(await until { !work.isShown })
		#expect(.now - shown >= .milliseconds(350))
	}

	private func hosted() -> (Work, NSWindow) {
		_ = NSApplication.shared
		let work = Work()
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.contentView = NSHostingView(rootView: Probe(work: work).veritasRootTint())
		window.orderFrontRegardless()
		return (work, window)
	}

	private func until(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<1_000 where !condition() {
			try? await Task.sleep(for: .milliseconds(10))
		}
		return condition()
	}
}
