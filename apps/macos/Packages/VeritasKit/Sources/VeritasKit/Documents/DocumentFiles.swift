import Foundation
import VeritasCore

public struct ResolvedBookmark: Hashable, Sendable {
	public let url: URL
	public let isStale: Bool

	public init(url: URL, isStale: Bool) {
		self.url = url
		self.isStale = isStale
	}
}

/// Everything the document flow does to files outside the container, behind
/// one seam so the save path can be tested against a file system that
/// misbehaves on cue.
public protocol DocumentFiles: Sendable {
	func resolve(_ bookmark: Data) throws -> ResolvedBookmark
	/// A file's bookmark is made inside a coordinated read: made while a sync
	/// provider swaps the file in, it fails as if the file couldn't be opened.
	/// Folders are never swapped, so theirs skips the coordination.
	func bookmark(for url: URL) throws -> Data
	/// Held for as long as a window has the document open.
	func startAccessing(_ url: URL) -> Bool
	func stopAccessing(_ url: URL)
	func exists(_ url: URL) -> Bool
	func isInTrash(_ url: URL) -> Bool
	/// Asks a sync provider to download a placeholder. Only for an item
	/// `isUbiquitousItem` says is one: elsewhere the call fails (D85 section 4).
	/// True when the item is a sync provider's and isn't fully downloaded.
	func requestDownload(_ url: URL) -> Bool
	/// Copies the file to `copy` inside one coordinated read, so a sync
	/// provider's write can't land half way through.
	func copyForReading(_ url: URL, to copy: URL) throws
	/// The `document` row as the core reads it, opened `mode=ro&immutable=1`,
	/// inside a coordinated read.
	func readHeader(at url: URL) throws -> DocumentCheck
	/// A fresh system temp directory on `url`'s volume.
	func replacementDirectory(for url: URL) throws -> URL
	/// Inside one coordinated write with `.forReplacing`: runs `check` on the
	/// URL the coordinator gives, then swaps `temp` in with `replaceItemAt`,
	/// or moves it there when nothing is there yet.
	/// Swaps `temp` in at `url` inside one coordinated write. Whether a file
	/// is there is decided once and handed to `check`, so a file that arrives
	/// after the check is never replaced: the move refuses it instead. A file
	/// moved away after the check isn't written again: this throws. Returns
	/// the new file's bookmark, made before the file can be moved.
	@discardableResult
	func replace(_ url: URL, with temp: URL, check: (_ writable: URL, _ exists: Bool) throws -> Void) throws -> Data?
	/// The header of a file the caller already coordinates, read directly.
	func uncoordinatedHeader(at url: URL) throws -> DocumentCheck
	func remove(_ url: URL)
	func trash(_ url: URL) throws
	/// Moves `url` to the Trash inside one coordinated write, after `check`
	/// passes on it there, so a sync write can't land between the two.
	func trash(_ url: URL, check: (URL) throws -> Void) throws
	/// The `.veritas` files in `folder` that are on this Mac in full. A sync
	/// provider's placeholder is left out: reading it would wait for a download.
	func documents(in folder: URL) -> [URL]
	/// False for a file a sync service has yet to bring back to this Mac.
	func isDownloaded(_ url: URL) -> Bool
	func isUbiquitous(_ url: URL) -> Bool
	/// iCloud's other versions of a file it couldn't reconcile. Without the
	/// iCloud entitlement this may always be empty (D85 section 4, spike).
	func unresolvedConflictVersions(of url: URL) -> [URL]
	func markConflictVersionResolved(_ version: URL, of url: URL)
	func contents(of url: URL) -> Data?
	func write(_ data: Data, to url: URL) throws
	/// Renames `url` to `destination` in one coordinated move. Refuses when
	/// another item is already at `destination`; the same item under a name
	/// that only differs in case is renamed.
	func move(_ url: URL, to destination: URL) throws
}

/// NSFileCoordinator, FileManager and security-scoped bookmarks, as the
/// storage spike proved them (tools/storage-spike, D85 section 4).
public struct SystemDocumentFiles: DocumentFiles {
	private let swap: @Sendable (_ original: URL, _ temp: URL) throws -> Void

	public init() {
		self.init { original, temp in
			_ = try FileManager.default.replaceItemAt(original, withItemAt: temp, backupItemName: nil, options: [])
		}
	}

	init(swap: @escaping @Sendable (_ original: URL, _ temp: URL) throws -> Void) {
		self.swap = swap
	}

	public func resolve(_ bookmark: Data) throws -> ResolvedBookmark {
		var stale = false
		let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
		return ResolvedBookmark(url: url, isStale: stale)
	}

	public func bookmark(for url: URL) throws -> Data {
		if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
			return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
		}
		var coordinationError: NSError?
		var result: Result<Data, any Error> = .failure(DocumentError.io("We couldn't read \(endWithPeriod(url.lastPathComponent))"))
		NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
			result = Result { try readable.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) }
		}
		if let coordinationError { throw coordinationError }
		return try result.get()
	}

	public func startAccessing(_ url: URL) -> Bool {
		url.startAccessingSecurityScopedResource()
	}

	public func stopAccessing(_ url: URL) {
		url.stopAccessingSecurityScopedResource()
	}

	public func exists(_ url: URL) -> Bool {
		FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
	}

	/// The trash for `url`'s volume first: `~/.Trash` at home, `.Trashes`
	/// on other volumes. Then by name, for a trash the system won't report.
	public func isInTrash(_ url: URL) -> Bool {
		let file = url.standardizedFileURL.resolvingSymlinksInPath()
		if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: file, create: false) {
			let folder = trash.standardizedFileURL.resolvingSymlinksInPath().pathComponents
			if file.pathComponents.starts(with: folder), file.pathComponents.count > folder.count { return true }
		}
		var relation = FileManager.URLRelationship.other
		if (try? FileManager.default.getRelationship(&relation, of: .trashDirectory, in: .allDomainsMask, toItemAt: file)) != nil, relation == .contains {
			return true
		}
		return !Set(file.pathComponents).isDisjoint(with: [".Trash", ".Trashes"])
	}

	public func requestDownload(_ url: URL) -> Bool {
		let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
		guard values?.isUbiquitousItem == true else { return false }
		try? FileManager.default.startDownloadingUbiquitousItem(at: url)
		return values?.ubiquitousItemDownloadingStatus != .current
	}

	public func copyForReading(_ url: URL, to copy: URL) throws {
		var coordinationError: NSError?
		var inner: (any Error)?
		NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
			do {
				try FileManager.default.copyItem(at: readable, to: copy)
			} catch {
				inner = error
			}
		}
		if let error = coordinationError ?? inner { throw error }
	}

	public func readHeader(at url: URL) throws -> DocumentCheck {
		var coordinationError: NSError?
		var result: Result<DocumentCheck, any Error> = .failure(DocumentError.io("We couldn't read \(endWithPeriod(url.lastPathComponent))"))
		NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
			result = Result { try uncoordinatedHeader(at: readable) }
		}
		if let coordinationError { throw coordinationError }
		return try result.get()
	}

	public func uncoordinatedHeader(at url: URL) throws -> DocumentCheck {
		try readDocumentHeader(path: url.path(percentEncoded: false))
	}

	public func replacementDirectory(for url: URL) throws -> URL {
		try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
	}

	@discardableResult
	public func replace(_ url: URL, with temp: URL, check: (_ writable: URL, _ exists: Bool) throws -> Void) throws -> Data? {
		var coordinationError: NSError?
		var inner: (any Error)?
		var bookmark: Data?
		NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writable in
			do {
				let exists = FileManager.default.fileExists(atPath: writable.path(percentEncoded: false))
				let original = FileIdentity(writable)
				let new = FileIdentity(temp)
				try check(writable, exists)
				if exists {
					// With the original gone, replaceItemAt writes the old path again and reports success.
					let now = FileIdentity(writable)
					guard now != nil else { throw CocoaError.nothing(at: url) }
					guard now == original else { throw CocoaError.another(at: url) }
					do {
						try swap(writable, temp)
					} catch {
						// Apple's DTS: a sporadic 513 from cleanup after the swap already landed.
						guard new != nil, FileIdentity(writable) == new else { throw error }
					}
				} else {
					try FileManager.default.moveItem(at: temp, to: writable)
				}
				bookmark = try? writable.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
			} catch {
				inner = error
			}
		}
		if let error = coordinationError ?? inner { throw error }
		return bookmark
	}

	public func remove(_ url: URL) {
		try? FileManager.default.removeItem(at: url)
	}

	public func move(_ url: URL, to destination: URL) throws {
		var coordinationError: NSError?
		var inner: (any Error)?
		let coordinator = NSFileCoordinator(filePresenter: nil)
		coordinator.coordinate(writingItemAt: url, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &coordinationError) { from, to in
			do {
				let taken = FileManager.default.fileExists(atPath: to.path(percentEncoded: false))
				if taken, !DocumentOpening.sameItem(from, to) {
					throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: to.path(percentEncoded: false)])
				}
				coordinator.item(at: from, willMoveTo: to)
				try FileManager.default.moveItem(at: from, to: to)
				coordinator.item(at: from, didMoveTo: to)
			} catch {
				inner = error
			}
		}
		if let error = coordinationError ?? inner { throw error }
	}

	public func trash(_ url: URL) throws {
		try FileManager.default.trashItem(at: url, resultingItemURL: nil)
	}

	public func trash(_ url: URL, check: (URL) throws -> Void) throws {
		var coordinationError: NSError?
		var inner: (any Error)?
		NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { writable in
			do {
				try check(writable)
				try FileManager.default.trashItem(at: writable, resultingItemURL: nil)
			} catch {
				inner = error
			}
		}
		if let error = coordinationError ?? inner { throw error }
	}

	public func documents(in folder: URL) -> [URL] {
		let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isRegularFileKey]
		let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
		return items.filter { item in
			guard item.pathExtension == DocumentNames.fileExtension, let values = try? item.resourceValues(forKeys: Set(keys)) else { return false }
			return values.isRegularFile == true && Self.isDownloaded(values)
		}
	}

	public func isDownloaded(_ url: URL) -> Bool {
		let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
		return values.map(Self.isDownloaded) ?? true
	}

	private static func isDownloaded(_ values: URLResourceValues) -> Bool {
		values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current
	}

	public func isUbiquitous(_ url: URL) -> Bool {
		(try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
	}

	public func unresolvedConflictVersions(of url: URL) -> [URL] {
		guard isUbiquitous(url) else { return [] }
		return (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map(\.url)
	}

	public func markConflictVersionResolved(_ version: URL, of url: URL) {
		guard isUbiquitous(url) else { return }
		for kept in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] where DocumentOpening.sameFile(kept.url, version) {
			kept.isResolved = true
		}
	}

	public func contents(of url: URL) -> Data? {
		try? Data(contentsOf: url)
	}

	public func write(_ data: Data, to url: URL) throws {
		try data.write(to: url, options: .atomic)
	}
}

extension CocoaError {
	static func nothing(at url: URL) -> CocoaError {
		CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path(percentEncoded: false)])
	}

	static func another(at url: URL) -> CocoaError {
		CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path(percentEncoded: false)])
	}
}
