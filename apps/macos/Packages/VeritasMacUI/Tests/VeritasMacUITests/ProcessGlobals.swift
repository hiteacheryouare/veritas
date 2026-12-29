import Testing

/// Suites that change or read what the whole process shares, the accent, Reduce
/// Motion, registered defaults or the flag that turns SwiftUI's accessibility
/// tree on, run one at a time. Suites run in parallel, and one suite's reset
/// would otherwise land in the middle of another. A suite that saves pictures holds it too,
/// or another suite's accent gets into them.
struct ProcessGlobals: SuiteTrait, TestScoping {
	private actor Gate {
		private var isHeld = false
		private var waiting: [CheckedContinuation<Void, Never>] = []

		func enter() async {
			guard isHeld else {
				isHeld = true
				return
			}
			await withCheckedContinuation { waiting.append($0) }
		}

		func leave() {
			if waiting.isEmpty { isHeld = false } else { waiting.removeFirst().resume() }
		}
	}

	private static let gate = Gate()

	func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
		await Self.gate.enter()
		do {
			try await function()
		} catch {
			await Self.gate.leave()
			throw error
		}
		await Self.gate.leave()
	}
}

extension Trait where Self == ProcessGlobals {
	static var processGlobals: Self { Self() }
}
