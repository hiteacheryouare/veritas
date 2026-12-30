import Foundation

/// What has to have been on screen when Save was pressed: its warnings, and the lines that say what it does.
public struct LinesToRead: Equatable {
	public private(set) var warnings: [String: String]
	private var notes: [String: AnyHashable]

	public init(warnings: [String: String?] = [:], notes: [String: AnyHashable?] = [:]) {
		self.warnings = warnings.compactMapValues(\.self)
		self.notes = notes.compactMapValues(\.self)
	}

	/// Whether anything here wasn't there yet in `read`, or says something else now.
	public func hasNew(since read: LinesToRead) -> Bool {
		!newWarnings(since: read).isEmpty || notes.contains { read.notes[$0] != $1 }
	}

	public func newWarnings(since read: LinesToRead) -> [String] {
		warnings.sorted { $0.key < $1.key }.filter { read.warnings[$0.key] != $0.value }.map(\.value)
	}

	public func with(_ others: LinesToRead) -> LinesToRead {
		var all = self
		all.warnings.merge(others.warnings) { $1 }
		all.notes.merge(others.notes) { $1 }
		return all
	}
}

/// Reads of what's typed, where a later one takes an earlier one's place. Each returns once the newest has its
/// answer, so Save never goes on with none because the screen began another read after it.
@MainActor
final class NewestRead {
	private var count = 0
	private var newest: Task<Void, Never>?

	/// `read` changes nothing once `isOvertaken`.
	func callAsFunction(_ read: @escaping @MainActor (_ isOvertaken: @escaping @MainActor () -> Bool) async -> Void) async {
		count += 1
		let mine = count
		newest = Task { await read { self.count != mine } }
		var last: Task<Void, Never>?
		while let newest, newest != last {
			await newest.value
			last = newest
		}
	}
}
