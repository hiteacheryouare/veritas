import Foundation
import Observation

/// The sample paycheck the onboarding lesson hands out. It holds only its own
/// made-up figures: it never reads or writes a budget, so replaying it from the
/// Help menu can't touch real data.
@MainActor
@Observable
public final class PaycheckLesson {
	public struct Envelope: Identifiable, Hashable, Sendable {
		public let id: String
		public let name: String
		/// What this envelope takes, or `nil` for the one that takes whatever is left.
		public let need: Int64?
		public fileprivate(set) var filled: Int64 = 0

		public var isFull: Bool { filled > 0 }
	}

	public static let paycheck: Int64 = 240_000

	public private(set) var envelopes: [Envelope] = PaycheckLesson.starting
	/// Counts up each time To Budget reaches zero, for the confetti to key on.
	public private(set) var completions = 0
	public private(set) var lastPlaced: Envelope.ID?

	public init() {}

	private static var starting: [Envelope] {
		[
			Envelope(id: "rent", name: "Rent", need: 120_000),
			Envelope(id: "groceries", name: "Groceries", need: 40_000),
			Envelope(id: "student-loan", name: "Student loan", need: 28_000),
			Envelope(id: "fun", name: "Fun Fund", need: 15_000),
			Envelope(id: "vacation", name: "Vacation", need: nil)
		]
	}

	public var toBudget: Int64 {
		envelopes.reduce(Self.paycheck) { $0 - $1.filled }
	}

	public var isComplete: Bool { toBudget == 0 }

	/// The open-ended envelope waits until the others have what they need, so
	/// the lesson never ends with everything in one place.
	public var holdsOpenEnvelope: Bool {
		envelopes.contains { $0.need != nil && !$0.isFull }
	}

	public func isAccepting(_ id: Envelope.ID) -> Bool {
		guard !isComplete, let envelope = envelopes.first(where: { $0.id == id }), !envelope.isFull else { return false }
		return envelope.need != nil || !holdsOpenEnvelope
	}

	/// Drops the paycheck on an envelope. Returns whether it took anything.
	@discardableResult
	public func place(into id: Envelope.ID) -> Bool {
		guard isAccepting(id), let index = envelopes.firstIndex(where: { $0.id == id }) else { return false }
		let left = toBudget
		envelopes[index].filled = min(envelopes[index].need ?? left, left)
		lastPlaced = id
		if isComplete { completions += 1 }
		return true
	}

	public func reset() {
		envelopes = Self.starting
		lastPlaced = nil
	}

	public var envelopesLeft: Int {
		envelopes.filter { !$0.isFull }.count
	}
}
