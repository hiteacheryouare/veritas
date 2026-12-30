import Foundation

/// What has to have been on screen when Save was pressed: its warnings, and the lines that say what it does.
public struct LinesToRead: Equatable {
	/// A line that isn't a warning. It's new when what it's about is, and `says` is read out when it stops a Save.
	public struct Note: Equatable {
		let about: AnyHashable
		let says: String

		public init(_ about: AnyHashable, says: String) { (self.about, self.says) = (about, says) }
		public init(_ says: String) { self.init(says, says: says) }

		/// Something we filled in that the save writes, by its row. `nil` when the row holds what the person typed or nothing.
		static func filled(_ about: AnyHashable?, _ row: String, _ shown: String?) -> Note? {
			about.map { Note($0, says: [row, shown].compactMap(\.self).joined(separator: ", ")) }
		}
	}

	public private(set) var warnings: [String: String]
	private var notes: [String: Note]

	public init(warnings: [String: String?] = [:], notes: [String: Note?] = [:]) {
		self.warnings = warnings.compactMapValues(\.self)
		self.notes = notes.compactMapValues(\.self)
	}

	/// Whether anything here wasn't there yet in `read`, or says something else now.
	public func hasNew(since read: LinesToRead) -> Bool {
		!newLines(since: read).isEmpty
	}

	/// Every line that stopped a Save, warnings first, for reading out.
	public func newLines(since read: LinesToRead) -> [String] {
		newWarnings(since: read) + notes.sorted { $0.key < $1.key }.filter { read.notes[$0.key]?.about != $0.value.about }.map(\.value.says)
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

extension WorkspaceModel {
	/// What to save, or `nil` once `draft` has said why there's nothing to. It has always just been checked: when the draft
	/// or the budget changed meanwhile, it's checked again, and an alert says so when that never stops. The caller compares
	/// its lines and saves without waiting on anything else.
	func checked<Draft: Equatable>(_ draft: () async throws -> Draft?, by check: () async -> Void) async rethrows -> Draft? {
		for _ in 1...ChecksBeforeSaving.limit {
			let change = changeCount
			guard let asked = try await draft() else { return nil }
			await check()
			if try await draft() == asked, changeCount == change { return asked }
		}
		sayItKeepsChanging()
		return nil
	}
}

enum ChecksBeforeSaving {
	/// How many can be overtaken in a row before Save gives up.
	static let limit = 5
}

/// Reads of what's typed, where a later one takes an earlier one's place. Each returns once the newest has its
/// answer, so Save never goes on with none because the screen began another read after it. A budget that keeps changing
/// ends the wait without one, and `checked` never takes that for an answer, because the budget changed.
@MainActor
final class NewestRead {
	private var count = 0
	private var newest: Task<Void, Never>?
	private let workspace: WorkspaceModel

	init(_ workspace: WorkspaceModel) { self.workspace = workspace }

	/// `read` changes nothing once `isOvertaken`.
	func callAsFunction(_ read: @escaping @MainActor (_ isOvertaken: @escaping @MainActor () -> Bool) async -> Void) async {
		count += 1
		let mine = count
		newest = Task { await read { self.count != mine } }
		var last: Task<Void, Never>?
		let change = workspace.changeCount
		while let newest, newest != last, workspace.changeCount < change + ChecksBeforeSaving.limit {
			await newest.value
			last = newest
		}
	}
}
