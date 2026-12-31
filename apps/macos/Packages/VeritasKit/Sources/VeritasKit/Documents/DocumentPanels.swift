import Foundation

/// Where the person says a new budget goes, and which file to open. The app
/// shows save and open panels; tests and stub launches answer themselves.
@MainActor
public protocol DocumentPanels: AnyObject {
	/// `nil` when the person cancels.
	func saveLocation(suggesting fileName: String) async -> URL?
	func documentToOpen() async -> URL?
	/// Where the version not kept goes when Veritas can't write in the
	/// folder itself: a save panel starting in `folder`, named `fileName`.
	func setAsideLocation(suggesting fileName: String, in folder: URL) async -> URL?
	/// The folder to watch: an open panel already on `folder`.
	func folderToWatch(startingAt folder: URL) async -> URL?
	/// Where an open budget goes now that its file and folder are gone.
	func saveElsewhere(suggesting fileName: String) async -> URL?
	/// The folder that holds `name`, so it can be renamed: an open panel already on `folder`.
	func folderToRename(_ name: String, startingAt folder: URL) async -> URL?
}

public extension DocumentPanels {
	func folderToRename(_ name: String, startingAt folder: URL) async -> URL? {
		await folderToWatch(startingAt: folder)
	}
}

/// Answers without asking: new budgets go into `folder`, under the suggested
/// name or the next free one, and Open Other… opens `toOpen`.
@MainActor
public final class ScratchPanels: DocumentPanels {
	public let folder: URL
	public var toOpen: URL?
	public private(set) var asked: [String] = []
	/// A folder of its own, made for it, goes when it does.
	private let ownsFolder: Bool

	public init(folder: URL? = nil, toOpen: URL? = nil) {
		self.folder = folder ?? FileManager.default.temporaryDirectory.appending(path: "veritas-documents-\(UUID().uuidString)", directoryHint: .isDirectory)
		self.toOpen = toOpen
		ownsFolder = folder == nil
	}

	deinit {
		if ownsFolder { try? FileManager.default.removeItem(at: folder) }
	}

	/// Removes the folders stand-ins left when their window never closed, as
	/// after a crash. One touched within a day may still be a window's.
	public nonisolated static func sweepLeftovers(in temporary: URL = FileManager.default.temporaryDirectory, now: Date = .now) {
		let files = FileManager.default
		let key = URLResourceKey.contentModificationDateKey
		guard let found = try? files.contentsOfDirectory(at: temporary, includingPropertiesForKeys: [key]) else { return }
		for folder in found where folder.lastPathComponent.hasPrefix("veritas-documents-") {
			if now.timeIntervalSince(lastWrite(in: folder)) > 24 * 60 * 60 { try? files.removeItem(at: folder) }
		}
	}

	/// The newest modification date of the folder or anything in it: a window
	/// saving into a file inside doesn't move the folder's own date.
	private nonisolated static func lastWrite(in folder: URL) -> Date {
		let key = URLResourceKey.contentModificationDateKey
		let modified = { (url: URL) in (try? url.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast }
		let inside = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [key])?.compactMap { $0 as? URL } ?? []
		return inside.map(modified).reduce(modified(folder), max)
	}

	public func saveLocation(suggesting fileName: String) async -> URL? {
		asked.append(fileName)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let stem = (fileName as NSString).deletingPathExtension
		var candidate = folder.appending(path: fileName)
		var number = 2
		while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
			candidate = folder.appending(path: "\(stem) \(number).\(DocumentNames.fileExtension)")
			number += 1
		}
		return candidate
	}

	public func documentToOpen() async -> URL? {
		toOpen
	}

	/// Folders to answer with, one per panel, first to last; the folder
	/// the panel starts on once they run out.
	public var foldersToWatch: [URL] = []
	public private(set) var foldersAsked: [URL] = []
	public var declinesFolder = false
	public private(set) var setAsideAsked: [String] = []

	public func setAsideLocation(suggesting fileName: String, in folder: URL) async -> URL? {
		setAsideAsked.append(fileName)
		return folder.appending(path: fileName)
	}

	public func folderToWatch(startingAt folder: URL) async -> URL? {
		foldersAsked.append(folder)
		if declinesFolder { return nil }
		return foldersToWatch.isEmpty ? folder : foldersToWatch.removeFirst()
	}

	/// For a budget whose file and folder are gone: cancel, or answer with
	/// this file instead of the next free name in `folder`.
	public var declinesSaveElsewhere = false
	public var savesElsewhereAt: URL?
	public private(set) var saveElsewhereAsked: [String] = []

	public func saveElsewhere(suggesting fileName: String) async -> URL? {
		saveElsewhereAsked.append(fileName)
		if declinesSaveElsewhere { return nil }
		if let savesElsewhereAt { return savesElsewhereAt }
		return await saveLocation(suggesting: fileName)
	}
}
