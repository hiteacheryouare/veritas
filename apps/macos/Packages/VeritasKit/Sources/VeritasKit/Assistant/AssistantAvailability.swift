import Foundation

/// Whether Apple's on-device model can answer, and why not when it can't.
public enum AssistantAvailability: Hashable, Sendable {
	case available
	case unavailable(Reason)

	public enum Reason: Hashable, Sendable {
		case deviceNotEligible
		case appleIntelligenceNotEnabled
		case modelNotReady
		case pluginDidNotLoad
		case unknown
	}

	public var isAvailable: Bool { self == .available }

	/// What Settings says when the model can't be used.
	public var explanation: String? {
		guard case .unavailable(let reason) = self else { return nil }
		return switch reason {
		case .deviceNotEligible: "This Mac doesn't support Apple Intelligence."
		case .appleIntelligenceNotEnabled: "Mo Nee needs Apple Intelligence, which you can turn on in System Settings › Apple Intelligence & Siri."
		case .modelNotReady: "Apple Intelligence hasn't finished downloading yet."
		case .pluginDidNotLoad: "We couldn't start Apple Intelligence because part of the app didn't load. Reinstall Veritas to put it back."
		case .unknown: "Apple Intelligence isn't available on this Mac."
		}
	}
}

public protocol AssistantAvailabilityChecking: Sendable {
	var availability: AssistantAvailability { get }
}

/// A fixed answer, for tests and screenshots.
public struct FixedAvailability: AssistantAvailabilityChecking {
	public let availability: AssistantAvailability

	public init(_ availability: AssistantAvailability) {
		self.availability = availability
	}
}
