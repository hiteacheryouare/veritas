import Foundation
import Testing

/// Reads that answer only when the test lets them, oldest first.
@MainActor
final class HeldReads {
	var isHolding = false
	private var waiting: [CheckedContinuation<Void, Never>] = []

	nonisolated init() {}

	func arrive() async {
		guard isHolding else { return }
		await withCheckedContinuation { waiting.append($0) }
	}

	/// Lets everything that can run get to its next read.
	func settle() async {
		for _ in 0..<200 { await Task.yield() }
		try? await Task.sleep(for: .milliseconds(20))
	}

	func wait(for count: Int) async throws {
		for _ in 0..<500 where waiting.count < count { try await Task.sleep(for: .milliseconds(10)) }
		try #require(waiting.count == count)
	}

	@discardableResult
	func releaseFirst() async -> Bool {
		guard !waiting.isEmpty else { return false }
		waiting.removeFirst().resume()
		await settle()
		return true
	}
}
