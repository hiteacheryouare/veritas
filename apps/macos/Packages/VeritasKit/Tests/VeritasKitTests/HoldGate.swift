import Foundation

/// Holds a fake's call mid-flight without spinning. A held call waits on a
/// continuation and runs on through a cancel, as a core call that has
/// started does; `open()` lets every waiter go.
final class HoldGate: @unchecked Sendable {
	private let lock = NSLock()
	private var closed = false
	private var waiters: [CheckedContinuation<Void, Never>] = []

	var isClosed: Bool {
		get { lock.withLock { closed } }
		set { newValue ? close() : open() }
	}

	func close() {
		lock.withLock { closed = true }
	}

	func open() {
		let released = lock.withLock {
			closed = false
			defer { waiters = [] }
			return waiters
		}
		for waiter in released { waiter.resume() }
	}

	func pass() async {
		await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
			let goes = lock.withLock {
				guard closed else { return true }
				waiters.append(waiter)
				return false
			}
			if goes { waiter.resume() }
		}
	}
}
