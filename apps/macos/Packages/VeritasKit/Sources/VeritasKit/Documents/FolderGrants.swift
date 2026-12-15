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
/// the folder isn't asked about again.
public final class FolderGrants: Sendable {
	private struct Stored: Codable, Sendable {
		var granted: [String: Data] = [:]
		var declined: Set<String> = []
	}

	public let file: URL
	private let stored: Locked<Stored>

	public init(file: URL) {
		self.file = file
		let data = try? Data(contentsOf: file)
		stored = Locked(data.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored())
	}

	static func key(_ folder: URL) -> String {
		DocumentOpening.key(folder.standardizedFileURL).trimmingSuffix("/")
	}

	public func state(of folder: URL) -> FolderWatchState {
		let key = Self.key(folder)
		let stored = stored.value
		if stored.granted[key] != nil { return .watching }
		return stored.declined.contains(key) ? .declined : .unasked
	}

	/// The granted folder as its bookmark resolves now, `nil` without a grant
	/// or when the bookmark no longer resolves.
	public func resolve(_ folder: URL, files: any DocumentFiles) -> URL? {
		let key = Self.key(folder)
		guard let bookmark = stored.value.granted[key], let resolved = try? files.resolve(bookmark) else { return nil }
		if resolved.isStale, let fresh = try? files.bookmark(for: resolved.url) {
			stored.update { $0.granted[key] = fresh }
			try? persist()
		}
		return resolved.url
	}

	public func grant(_ folder: URL, bookmark: Data) throws {
		let key = Self.key(folder)
		stored.update {
			$0.granted[key] = bookmark
			$0.declined.remove(key)
		}
		try persist()
	}

	public func decline(_ folder: URL) {
		let key = Self.key(folder)
		stored.update {
			guard $0.granted[key] == nil else { return }
			$0.declined.insert(key)
		}
		try? persist()
	}

	public var grantedFolders: [String] {
		stored.value.granted.keys.sorted()
	}

	private func persist() throws {
		let data = try JSONEncoder().encode(stored.value)
		try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try data.write(to: file, options: .atomic)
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
