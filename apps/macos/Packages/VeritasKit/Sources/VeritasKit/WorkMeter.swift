import Foundation
import VeritasCore

/// How far long work has got, as the core or the page drawer counted it.
public struct WorkAmount: Equatable, Sendable {
	public let done: UInt64
	public let total: UInt64

	public init(done: UInt64, total: UInt64) {
		self.done = done
		self.total = total
	}

	public var fraction: Double { total == 0 ? 0 : min(Double(done) / Double(total), 1) }
}

/// Hears how far one piece of long work has got, and can stop it. `amount` stays `nil` until the size is known.
@MainActor @Observable
public final class WorkMeter {
	public private(set) var amount: WorkAmount?
	public private(set) var isStopped = false
	@ObservationIgnored private var line: CoreProgress?

	public init() {}

	/// Every core call inside `work` that can be cancelled reports here, and `stop` cancels it.
	public func measure<T>(_ work: @MainActor () async throws -> T) async rethrows -> T {
		amount = nil
		isStopped = false
		let line = CoreProgress()
		line.heard = { [weak self, weak line] in
			if let self, let line, self.line === line { move(to: $0) }
		}
		self.line = line
		defer { if self.line === line { self.line = nil } }
		return try await CoreProgress.$current.withValue(line, operation: work)
	}

	public func move(to amount: WorkAmount) {
		if let current = self.amount, current.total == amount.total, current.done > amount.done { return }
		self.amount = amount
	}

	/// Stops the core calls under way. The task around them isn't cancelled, so what follows them still runs.
	public func stop() {
		isStopped = true
		line?.stop()
	}

	public func checkStopped() throws {
		if isStopped || Task.isCancelled { throw FfiError.Cancelled }
	}
}

/// The line between one `measure` and the core calls inside it.
final class CoreProgress: ProgressListener {
	@TaskLocal static var current: CoreProgress?

	private let calls = Locked<(isStopped: Bool, isOver: Bool, tokens: [CancelToken])>((false, false, []))
	@MainActor var heard: (WorkAmount) -> Void = { _ in }

	init() {}

	func follow(_ token: CancelToken) {
		guard !calls.value.isOver else { return }
		token.reportTo(listener: self)
		calls.update { $0.tokens.append(token) }
		if calls.value.isStopped { token.cancel() }
	}

	func leave(_ token: CancelToken) {
		calls.update { $0.tokens.removeAll { $0 === token } }
	}

	/// What was asked for is written. The reads that follow are neither counted nor stopped.
	func finish() {
		calls.update { $0 = (false, true, []) }
	}

	func stop() {
		calls.update { if !$0.isOver { $0.isStopped = true } }
		calls.value.tokens.forEach { $0.cancel() }
	}

	func moved(done: UInt64, total: UInt64) {
		Task { @MainActor in heard(WorkAmount(done: done, total: total)) }
	}
}
