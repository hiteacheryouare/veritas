import Foundation

/// What has to have been on screen when Save was pressed: its warnings, and the lines that say what it does.
public struct LinesToRead: Equatable {
	/// Why there's nothing to save yet. `isShown` when the dialog already says it.
	public struct Missing: Equatable, Sendable {
		let says: String
		let isShown: Bool

		init(_ says: String, isShown: Bool = false) { (self.says, self.isShown) = (says, isShown) }
	}

	/// A line that isn't a warning. It's new when what it's about is, and `says` is read out when it stops a Save.
	public struct Note: Equatable {
		let about: AnyHashable
		let says: String
		/// What the amounts typed leave over. A Save can wait for it, when nothing else is new.
		let isLeftOver: Bool

		public init(_ about: AnyHashable, says: String, isLeftOver: Bool = false) { (self.about, self.says, self.isLeftOver) = (about, says, isLeftOver) }
		public init(_ says: String) { self.init(says, says: says) }

		/// Something we filled in that the save writes, by its row. `nil` when the row holds what the person typed or nothing.
		static func filled(_ about: AnyHashable?, _ row: String, _ shown: String?, isLeftOver: Bool = false) -> Note? {
			about.map { Note($0, says: [row, shown].compactMap(\.self).joined(separator: ", "), isLeftOver: isLeftOver) }
		}
	}

	public private(set) var warnings: [String: String]
	private var notes: [String: Note]
	/// Everything a save would write from the form as it stands, for a dialog whose Save can wait.
	var form: AnyHashable?
	/// The budget's `changeCount` when the figures here were read.
	var readAt: Int?
	/// What the form still needs before it can be saved. Only for something the dialog has a row for.
	var missing: Missing?
	/// Save stays on for a press to say what's missing, unless the dialog already does.
	public var asksForMissing: Bool { missing.map { !$0.isShown } ?? false }
	/// The press these were on screen for.
	public var press: SaveBeingChecked?

	public init(warnings: [String: String?] = [:], notes: [String: Note?] = [:]) {
		self.warnings = warnings.compactMapValues(\.self)
		self.notes = notes.compactMapValues(\.self)
	}

	public static func == (one: LinesToRead, other: LinesToRead) -> Bool {
		one.saysTheSame(as: other) && one.readAt == other.readAt
	}

	/// Whether anything here wasn't there yet in `read`, or says something else now.
	public func hasNew(since read: LinesToRead) -> Bool {
		isEdited(since: read) || (!newLines(since: read).isEmpty && awaited(since: read) == nil)
	}

	/// The last check before writing, with nothing to wait on in between. The press keeps the answer.
	@discardableResult
	@MainActor public func stops(_ read: LinesToRead) -> Bool {
		if read.press?.state == .takenBack { return true }
		let stop = stop(since: read)
		read.press?.settle(stop, awaited: stop == nil ? awaited(since: read) : nil)
		return stop != nil
	}

	/// Why a save for `read` can't go ahead from here, or `nil` when it can.
	public func stop(since read: LinesToRead) -> SaveBeingChecked.Stop? {
		isEdited(since: read) ? .edited : missing.map(SaveBeingChecked.Stop.missing) ?? (hasNew(since: read) ? .unread : nil)
	}

	/// These lines with everything typed or picked, for a dialog that keeps it itself.
	public func typed(_ form: AnyHashable) -> LinesToRead {
		var all = self
		all.form = form
		return all
	}

	/// The same lines and the same form, whenever they were read.
	public func saysTheSame(as other: LinesToRead) -> Bool {
		warnings == other.warnings && notes == other.notes && form == other.form && missing == other.missing
	}

	/// These lines for a press of Save with the form as it is in `now`, which can be a key ahead of what's drawn.
	@MainActor public func pressed(_ now: LinesToRead) -> LinesToRead {
		var read = self
		(read.form, read.press) = (now.form, SaveBeingChecked())
		return read
	}

	private func isEdited(since read: LinesToRead) -> Bool { read.form != nil && read.form != form }

	/// The one line a Save can wait for: what the amounts leave over, when it's the only thing that is new and the
	/// budget is the one the figures on screen came from.
	private func awaited(since read: LinesToRead) -> String? {
		let new = newNotes(since: read)
		guard newWarnings(since: read).isEmpty, new.count == 1, let only = new.first, only.value.isLeftOver, read.notes[only.key] != nil, readAt == read.readAt else { return nil }
		return only.value.says
	}

	private func newNotes(since read: LinesToRead) -> [(key: String, value: Note)] {
		notes.sorted { $0.key < $1.key }.filter { read.notes[$0.key]?.about != $0.value.about }
	}

	/// Every line that stopped a Save, warnings first, for reading out.
	public func newLines(since read: LinesToRead) -> [String] {
		newWarnings(since: read) + newNotes(since: read).map(\.value.says)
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

/// One press of Save, while it's checked and written. Leaving the dialog takes it back until it writes.
@MainActor
public final class SaveBeingChecked {
	public enum Stop: Equatable, Sendable {
		/// Something it would write wasn't on screen.
		case unread
		/// The form changed after the press.
		case edited
		/// It can't be saved as it stands, however often it's pressed.
		case missing(LinesToRead.Missing)

		/// Why, when the dialog already says it.
		public var shown: String? {
			if case .missing(let missing) = self, missing.isShown { missing.says } else { nil }
		}
	}

	public enum State: Equatable {
		case checking
		case stopped(Stop)
		case writing
		case takenBack
		case done
	}

	public private(set) var state = State.checking
	/// The line it waited for, which nobody had time to read.
	public private(set) var awaited: String?
	/// What to compare with instead, once the press itself has changed the form.
	public private(set) var following: LinesToRead?

	public init() {}

	fileprivate func settle(_ stop: Stop?, awaited: String?) {
		state = stop.map(State.stopped) ?? .writing
		self.awaited = awaited
	}

	func follow(_ lines: LinesToRead) {
		following = lines
		following?.press = nil
	}

	/// `false` while it writes, which leaving can't undo.
	public func takeBack() -> Bool {
		guard state != .writing else { return false }
		if state != .done { state = .takenBack }
		return true
	}

	public func finish() { if state != .takenBack { state = .done } }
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
	private var turn = ReadTurn()
	private let workspace: WorkspaceModel

	init(_ workspace: WorkspaceModel) { self.workspace = workspace }

	/// `read` changes nothing once `isOvertaken`.
	func callAsFunction(_ read: @escaping @MainActor (_ isOvertaken: @escaping @MainActor () -> Bool) async -> Void) async {
		count += 1
		let mine = count
		turn.isOvertaken.set(true)
		let turn = ReadTurn()
		self.turn = turn
		newest = Task { await ReadTurn.$current.withValue(turn) { await read { self.count != mine } } }
		var last: Task<Void, Never>?
		let change = workspace.changeCount
		while let newest, newest != last, workspace.changeCount < change + ChecksBeforeSaving.limit {
			await newest.value
			last = newest
		}
	}
}

/// Lets a read that a newer one has overtaken give up its place in the core's queue.
struct ReadTurn: Sendable {
	@TaskLocal static var current: ReadTurn?
	let isOvertaken = Locked(false)
}
