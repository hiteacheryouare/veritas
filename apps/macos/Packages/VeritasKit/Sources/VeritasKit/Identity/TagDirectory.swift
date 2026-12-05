import Foundation
import VeritasCore

/// Every tag the budget knows and the color its chip takes, as the core
/// reports them. A tag only written in notes has no color and shows the theme's.
public struct TagDirectory: Equatable, Sendable {
	public private(set) var tags: [TagSummary]
	private let byName: [String: TagSummary]

	public static let empty = TagDirectory(tags: [])

	public init(tags: [TagSummary]) {
		self.tags = tags
		byName = Dictionary(tags.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
	}

	public func color(of name: String) -> String? {
		byName[name]?.color
	}

	public func isHidden(_ name: String) -> Bool {
		byName[name]?.hidden ?? false
	}

	public func summary(of name: String) -> TagSummary? {
		byName[name]
	}
}
