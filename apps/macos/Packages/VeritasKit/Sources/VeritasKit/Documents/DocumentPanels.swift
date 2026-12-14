import Foundation

/// Where the person says a new budget goes, and which file to open. The app
/// shows save and open panels; tests and stub launches answer themselves.
@MainActor
public protocol DocumentPanels: AnyObject {
	/// `nil` when the person cancels.
	func saveLocation(suggesting fileName: String) async -> URL?
	func documentToOpen() async -> URL?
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
}
