import Foundation
import Observation

/// Budget files opened on this Mac, most recent first, for the Open Budget
/// sheet, the sidebar's budget menu and File › Open Recent. Each keeps a
/// security-scoped bookmark, so the sandbox lets Veritas reopen it after a
/// relaunch. An app preference: nothing is written into the files.
@MainActor
@Observable
public final class RecentBudgets {
	public struct Entry: Codable, Hashable, Sendable, Identifiable {
		public let name: String?
		public let document: URL
		public let bookmark: Data?

		public init(name: String?, document: URL, bookmark: Data? = nil) {
			self.name = name
			self.document = document
			self.bookmark = bookmark
		}

		public var id: String { RecentBudgets.key(document) }

		/// The folder the file is in, "Documents", enough to tell two budgets
		/// with the same name apart.
		public var place: String {
			document.deletingLastPathComponent().lastPathComponent
		}
	}

	/// Where a recent budget's file is now.
	public enum Location: Sendable {
		case here
		/// On a drive or share that isn't connected, so it may come back.
		case unmounted
		case gone
	}

	public static let limit = 10
	static let defaultsKey = "recentDocuments"

	public private(set) var entries: [Entry]

	@ObservationIgnored private let defaults: UserDefaults?
	@ObservationIgnored private let locate: (URL) -> Location
	@ObservationIgnored private let bookmarks: RecentBookmarks
	/// How many windows hold each file now, so a new window doesn't open one
	/// again, and closing one of two windows on a budget doesn't forget the other.
	@ObservationIgnored private var holders: [String: Int] = [:]
	/// Where each file was when the list last changed. The menus read this,
	/// so drawing them never waits on a drive or share that isn't answering.
	/// Observed: `isAvailable` reads it.
	private var locations: [String: Location] = [:]

	/// Without `defaults` the list lives only as long as this object.
	public init(
		defaults: UserDefaults?,
		locate: @escaping (URL) -> Location = RecentBudgets.location,
		bookmarks: RecentBookmarks = .system
	) {
		self.defaults = defaults
		self.locate = locate
		self.bookmarks = bookmarks
		entries = defaults?.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
		forgetMissing()
	}

	/// The menus' list: every recent budget but the one this window has open.
	public func entries(besides document: URL?) -> [Entry] {
		guard let document else { return entries }
		let current = Self.key(document)
		return entries.filter { $0.id != current }
	}

	/// Called while the window holds the file's sandbox access, so the
	/// bookmark can be made.
	public func opened(name: String?, document: URL) {
		let kept = entries.first { $0.id == Self.key(document) }?.bookmark
		let entry = Entry(name: name, document: document, bookmark: bookmarks.make(document) ?? kept)
		save([entry] + entries.filter { $0.id != entry.id })
	}

	/// Runs `body` with the sandbox access the entry's bookmark grants, on
	/// the URL the bookmark resolves to now. A file not in the list is
	/// passed through as it is.
	public func withAccess<T>(to document: URL, _ body: (URL) async throws -> T) async rethrows -> T {
		guard let bookmark = entries.first(where: { $0.id == Self.key(document) })?.bookmark,
			let resolved = bookmarks.resolve(bookmark)
		else { return try await body(document) }
		let started = bookmarks.startAccessing(resolved)
		defer { if started { bookmarks.stopAccessing(resolved) } }
		return try await body(resolved)
	}

	/// A window holds this file from before it starts opening it until it
	/// closes it, so a second window can't pick the same budget meanwhile.
	public func hold(_ document: URL) {
		holders[Self.key(document), default: 0] += 1
	}

	public func release(_ document: URL) {
		let key = Self.key(document)
		guard let count = holders[key] else { return }
		holders[key] = count > 1 ? count - 1 : nil
	}

	public func isHeld(_ document: URL) -> Bool {
		holders[Self.key(document)] != nil
	}

	/// How many windows hold this document, this one included when it has it open.
	public func holderCount(_ document: URL) -> Int {
		holders[Self.key(document), default: 0]
	}

	/// Takes a deleted budget off the list.
	public func remove(_ document: URL) {
		let key = Self.key(document)
		holders[key] = nil
		locations[key] = nil
		save(entries.filter { $0.id != key })
	}

	/// What a window with nothing to restore opens: the most recent budget,
	/// if its file is here and no window holds it.
	public var budgetToReopen: Entry? {
		guard let latest = entries.first, holders[latest.id] == nil, find(latest) == .here else { return nil }
		return latest
	}

	/// Keeps a budget's place in the list while its name changes.
	public func renamed(_ name: String?, document: URL) {
		guard let index = entries.firstIndex(where: { $0.id == Self.key(document) }), entries[index].name != name else { return }
		var renamed = entries
		renamed[index] = Entry(name: name, document: entries[index].document, bookmark: entries[index].bookmark)
		save(renamed)
	}

	/// The person renamed the file: the entry keeps its place under the new
	/// name and path, with a bookmark made while the window has access. The
	/// window's hold goes along, and another window's goes when it looks.
	public func moved(from old: URL, to new: URL, name: String?) {
		let oldKey = Self.key(old)
		if holders[oldKey] != nil {
			release(old)
			hold(new)
		}
		guard let index = entries.firstIndex(where: { $0.id == oldKey }) else {
			opened(name: name, document: new)
			return
		}
		var moved = entries.filter { $0.id != Self.key(new) || $0.id == oldKey }
		let at = moved.firstIndex { $0.id == oldKey } ?? index
		moved[at] = Entry(name: name, document: new, bookmark: bookmarks.make(new) ?? entries[index].bookmark)
		locations[oldKey] = nil
		locations[Self.key(new)] = .here
		save(moved)
	}

	/// A budget on a drive that isn't connected stays in the list, unavailable.
	public func isAvailable(_ entry: Entry) -> Bool {
		locations[entry.id, default: .here] == .here
	}

	/// Looks for every file again, drops those gone from a connected drive,
	/// and remembers where the rest are for the menus.
	public func forgetMissing() {
		locations = Dictionary(entries.map { ($0.id, find($0)) }, uniquingKeysWith: { first, _ in first })
		let kept = entries.filter { locations[$0.id] != .gone }
		if kept != entries { save(kept) }
	}

	/// Looks through the bookmark, with the access it grants: without it the
	/// sandbox hides the file.
	private func find(_ entry: Entry) -> Location {
		guard let bookmark = entry.bookmark, let resolved = bookmarks.resolve(bookmark) else { return locate(entry.document) }
		let started = bookmarks.startAccessing(resolved)
		defer { if started { bookmarks.stopAccessing(resolved) } }
		return locate(resolved)
	}

	/// A file under `/Volumes` whose volume isn't mounted is `unmounted`.
	public nonisolated static func location(_ document: URL) -> Location {
		let files = FileManager.default
		if files.fileExists(atPath: document.path(percentEncoded: false)) { return .here }
		let parts = document.standardizedFileURL.pathComponents
		guard parts.count > 2, parts[1] == "Volumes" else { return .gone }
		return files.fileExists(atPath: "/Volumes/\(parts[2])") ? .gone : .unmounted
	}

	public func clear() {
		save([])
	}

	private func save(_ list: [Entry]) {
		for entry in list where locations[entry.id] == nil {
			locations[entry.id] = find(entry)
		}
		entries = Array(list.prefix(Self.limit))
		defaults?.set(try? JSONEncoder().encode(entries), forKey: Self.defaultsKey)
	}

	/// One spelling of a budget's path, for anything kept by it. Standardizing
	/// drops `/private` only while the file is there, and a moved file isn't.
	public nonisolated static func key(_ document: URL) -> String {
		let path = document.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
		let isAliased = ["/private/var/", "/private/tmp/", "/private/etc/"].contains(where: path.hasPrefix)
		return isAliased ? String(path.dropFirst("/private".count)) : path
	}
}

/// How the recent list makes and follows its security-scoped bookmarks.
public struct RecentBookmarks: Sendable {
	public var make: @Sendable (URL) -> Data?
	public var resolve: @Sendable (Data) -> URL?
	public var startAccessing: @Sendable (URL) -> Bool
	public var stopAccessing: @Sendable (URL) -> Void

	public init(
		make: @escaping @Sendable (URL) -> Data?,
		resolve: @escaping @Sendable (Data) -> URL?,
		startAccessing: @escaping @Sendable (URL) -> Bool,
		stopAccessing: @escaping @Sendable (URL) -> Void
	) {
		self.make = make
		self.resolve = resolve
		self.startAccessing = startAccessing
		self.stopAccessing = stopAccessing
	}

	public static let system = RecentBookmarks(
		make: { try? $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) },
		resolve: { try? SystemDocumentFiles().resolve($0).url },
		startAccessing: { $0.startAccessingSecurityScopedResource() },
		stopAccessing: { $0.stopAccessingSecurityScopedResource() }
	)

	/// Plain paths, for tests and for budgets the sandbox doesn't guard.
	public static let none = RecentBookmarks(make: { _ in nil }, resolve: { _ in nil }, startAccessing: { _ in false }, stopAccessing: { _ in })
}

private extension String {
	func trimmingSuffix(_ suffix: String) -> String {
		hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
	}
}
