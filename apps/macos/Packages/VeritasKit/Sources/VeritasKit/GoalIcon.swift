import Foundation

/// A goal's icon as the core stores it (R-GOAL-1): text that is all ASCII is
/// one of its `iconNames()`, anything else is one emoji. The core decides what
/// it accepts; this only tells the two apart for drawing.
public enum GoalIcon: Hashable, Sendable {
	case symbol(String)
	case emoji(String)

	public init?(_ stored: String?) {
		guard let stored, !stored.isEmpty else { return nil }
		self = stored.allSatisfy(\.isASCII) ? .symbol(stored) : .emoji(stored)
	}

	public var stored: String {
		switch self {
		case .symbol(let name), .emoji(let name): name
		}
	}

	/// The SF Symbol that draws one of the core's icons, or `nil` for one this version doesn't know.
	public static func systemName(_ icon: String) -> String? {
		IconSymbols.names[icon]
	}

	/// The icons the picker offers, the new-goal sheet's first.
	public static let symbols = [
		"laptop", "airplane", "car", "house", "gift", "heart", "graduation-cap", "umbrella",
		"bicycle", "paw", "stroller", "bed", "sofa", "tent", "camera", "game-controller",
		"guitar", "t-shirt", "tools", "first-aid", "leaf", "banknote", "bank", "sparkles"
	]
}
