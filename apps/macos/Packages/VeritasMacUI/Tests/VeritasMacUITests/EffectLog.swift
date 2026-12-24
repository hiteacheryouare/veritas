import AppKit
@testable import VeritasMacUI

/// The one-time effects a view under test started, in order, as its
/// `effectStarted` environment hook reported them.
@MainActor
final class EffectLog {
	var started: [OneTimeEffect] = []

	func count(_ effect: OneTimeEffect) -> Int {
		started.filter { $0 == effect }.count
	}

	/// Generous because a loaded CI runner can hold the main actor for many seconds.
	static let patience: Duration = .seconds(30)

	static func settle(_ host: NSView) {
		host.layoutSubtreeIfNeeded()
		host.display()
	}

	/// Waits for `condition`, letting the view update between looks. The limit is spent in looks, not
	/// wall time: a stalled main actor can outlast any deadline, and the work being waited for then
	/// queues behind the look that wakes first.
	static func until(_ host: NSView, _ limit: Duration = patience, _ condition: () -> Bool) async -> Bool {
		let look: Duration = .milliseconds(20)
		for _ in 0..<Int((limit / look).rounded(.up)) {
			if condition() { return true }
			settle(host)
			try? await Task.sleep(for: look)
		}
		return condition()
	}

	/// Lets the view run its updates for a moment, for a check that something didn't start.
	static func letRun(_ host: NSView) async {
		for _ in 0..<10 {
			settle(host)
			try? await Task.sleep(for: .milliseconds(30))
		}
	}
}
