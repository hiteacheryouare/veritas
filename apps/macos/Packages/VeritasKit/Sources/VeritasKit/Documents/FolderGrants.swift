import Foundation

/// Whether Veritas may watch a document's folder for copies made on other
/// Macs (D85 section 4, Seeing the folder).
public enum FolderWatchState: Hashable, Sendable {
	case unasked
	case watching
	case declined
	/// The library has no folders to watch, as the stub's doesn't.
	case unavailable
}

/// One grant per folder: a security-scoped, app-scope bookmark, kept in a
/// JSON file beside the working copies. Don't Allow is kept here too, so
/// the folder isn't asked about again. Every window has its own instance,
/// so each read goes to the file, and each change is made to what the file
/// holds then, under a lock every window takes.
public final class FolderGrants: Sendable {
	private struct Stored: Codable, Sendable {
		var granted: [String: Data] = [:]
		var declined: Set<String> = []
	}

	public let file: URL
	private let lock = NSLock()

	public init(file: URL) {
		self.file = file
	}

	static func key(_ folder: URL) -> String {
		folder.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false).trimmingSuffix("/")
	}

	public func state(of folder: URL) -> FolderWatchState {
		let key = Self.key(folder)
		let stored = load()
		if stored.granted[key] != nil { return .watching }
		return stored.declined.contains(key) ? .declined : .unasked
	}

	/// The granted folder as its bookmark resolves now, `nil` without a grant
	/// or when the bookmark no longer resolves.
	public func resolve(_ folder: URL, files: any DocumentFiles) -> URL? {
		let key = Self.key(folder)
		guard let bookmark = load().granted[key], let resolved = try? files.resolve(bookmark) else { return nil }
		if resolved.isStale, let fresh = try? files.bookmark(for: resolved.url) {
			try? update { $0.granted[key] = fresh }
		}
		return resolved.url
	}

	public func grant(_ folder: URL, bookmark: Data) throws {
		let key = Self.key(folder)
		try update {
			$0.granted[key] = bookmark
			$0.declined.remove(key)
		}
	}

	public func decline(_ folder: URL) {
		let key = Self.key(folder)
		try? update {
			guard $0.granted[key] == nil else { return }
			$0.declined.insert(key)
		}
	}

	public var grantedFolders: [String] {
		load().granted.keys.sorted()
	}

	private func load() -> Stored {
		guard let data = try? Data(contentsOf: file) else { return Stored() }
		return (try? JSONDecoder().decode(Stored.self, from: data)) ?? Stored()
	}

	private func update(_ change: (inout Stored) -> Void) throws {
		try lock.withLock {
			try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
			let held = open(file.path(percentEncoded: false) + ".lock", O_CREAT | O_RDWR, 0o600)
			guard held >= 0 else { throw CocoaError(.fileWriteUnknown) }
			flock(held, LOCK_EX)
			defer {
				flock(held, LOCK_UN)
				close(held)
			}
			var stored = load()
			change(&stored)
			try JSONEncoder().encode(stored).write(to: file, options: .atomic)
		}
	}

	/// The folder the person picked must be the one that holds the document.
	public static func holds(_ folder: URL, _ document: URL) -> Bool {
		key(folder) == key(document.deletingLastPathComponent())
	}
}

private extension String {
	func trimmingSuffix(_ suffix: String) -> String {
		count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
	}
}
