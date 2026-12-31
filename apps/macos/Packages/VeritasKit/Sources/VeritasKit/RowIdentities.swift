import Foundation

/// A view-only identity for each row of an editor whose saved ids only the
/// core mints, such as a lump sum or a forecast line added but not yet saved.
/// It never reaches the core. Keying rows by place instead would let a row
/// that takes a removed row's place keep that row's field state.
public struct RowIdentities: Equatable, Sendable {
	public struct Row: Identifiable, Hashable, Sendable {
		public let id: UUID
		public let index: Int
	}

	public private(set) var ids: [UUID]
	/// Each row by its own identity, with the place it's in now.
	public var rows: [Row] { ids.enumerated().map { Row(id: $1, index: $0) } }

	public init(count: Int) {
		ids = (0..<max(0, count)).map { _ in UUID() }
	}

	public mutating func append() {
		ids.append(UUID())
	}

	public mutating func insert(at index: Int) {
		ids.insert(UUID(), at: min(max(0, index), ids.count))
	}

	public mutating func remove(at index: Int) {
		guard ids.indices.contains(index) else { return }
		ids.remove(at: index)
	}

	/// Keeps one identity per row when the rows change from outside the
	/// editor: new rows get new ones, and the last ones go when rows do.
	public mutating func match(count: Int) {
		if ids.count < count {
			ids += (ids.count..<count).map { _ in UUID() }
		} else if ids.count > count {
			ids.removeLast(ids.count - max(0, count))
		}
	}

	public func index(of id: UUID) -> Int? { ids.firstIndex(of: id) }

	public func id(at index: Int) -> UUID? {
		ids.indices.contains(index) ? ids[index] : nil
	}
}
