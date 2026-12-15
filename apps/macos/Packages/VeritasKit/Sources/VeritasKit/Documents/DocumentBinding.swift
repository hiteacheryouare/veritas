import Darwin
import SystemConfiguration
import Foundation

/// Why Veritas stopped saving to a document. Kept in the binding, so the
/// window says so again after a relaunch and nothing is ever written over it.
public enum DocumentStop: Codable, Hashable, Sendable {
	/// The file on disk holds saves this working copy never saw (D85 section 1).
	case changedOnDisk
	/// Another file of this budget, at `copy`, holds saves this Mac never
	/// saw. `bookmark` keeps access to it across a relaunch.
	case diverged(copy: String, bookmark: Data? = nil)
	/// iCloud kept another version of the file it couldn't reconcile.
	case cloudConflict

	/// The other file, for a stop that names one.
	public var copyPath: String? {
		if case .diverged(let copy, _) = self { copy } else { nil }
	}
}

/// One working copy on this Mac, bound to one `.veritas` file (D85 section 1).
/// The working copy, its lock, its snapshots and its metadata.json live in
/// the binding's folder; the working copy's own `document` row holds the
/// lineage the next save extends.
public struct DocumentBinding: Codable, Hashable, Sendable, Identifiable {
	/// The binding folder's name.
	public let id: String
	public var budgetID: String
	/// A security-scoped, app-scope bookmark to the document.
	public var bookmark: Data
	/// Where the document was when the bookmark was last made.
	public var documentPath: String
	/// The generation the working copy last saved or loaded. `nil` until a
	/// new budget's first save.
	public var lastGeneration: String?
	/// Recorded before a save's swap, cleared once the save is adopted. On
	/// relaunch, a file carrying it means that save landed.
	public var pendingGeneration: String?
	/// The file's lineage as the working copy last saved or loaded it.
	public var lineage: [String]
	/// False from the moment a window opens the working copy for writing
	/// until it closes with every commit saved. A binding left false by a
	/// crash is saved first on the next open.
	public var closedCleanly: Bool
	public var stopped: DocumentStop?
	/// Generations of the other version this Mac set aside when it kept its
	/// own, so a copy left behind is never asked about again.
	public var setAside: [String]?

	public init(
		id: String,
		budgetID: String,
		bookmark: Data,
		documentPath: String,
		lastGeneration: String? = nil,
		pendingGeneration: String? = nil,
		lineage: [String] = [],
		closedCleanly: Bool = false,
		stopped: DocumentStop? = nil
	) {
		self.id = id
		self.budgetID = budgetID
		self.bookmark = bookmark
		self.documentPath = documentPath
		self.lastGeneration = lastGeneration
		self.pendingGeneration = pendingGeneration
		self.lineage = lineage
		self.closedCleanly = closedCleanly
		self.stopped = stopped
	}

	public var documentURL: URL { URL(filePath: documentPath) }

	/// The file name without `.veritas`, which is the budget's name.
	public var name: String { DocumentNames.name(of: documentURL) }

	/// Whether the file whose lineage this is has carried `generation`.
	public func hasSeen(_ generation: String) -> Bool {
		lineage.contains(generation)
	}

	public func wasSetAside(_ generation: String) -> Bool {
		setAside?.contains(generation) == true
	}
}

/// The working copies on this Mac, one folder each, in the app's container.
/// Nothing here is ever the budget itself: that is the `.veritas` file.
public struct BindingStore: Sendable {
	public static let fileName = "binding.json"

	public let root: URL

	public init(root: URL) {
		self.root = root
	}

	public func folder(for id: String) -> URL {
		root.appending(path: id, directoryHint: .isDirectory)
	}

	/// A new binding id. Its folder doesn't exist yet: the core builds the
	/// working copy aside and renames it into place.
	public func newID() -> String {
		UUID().uuidString
	}

	public func makeRoot() throws {
		do {
			try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		} catch {
			throw DocumentError.io("Can't create \(root.path(percentEncoded: false)). Check the disk has space.")
		}
	}

	/// Every readable binding. A folder whose binding.json is missing or
	/// unreadable is left out, and left alone.
	public func all() -> [DocumentBinding] {
		let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
		return folders.compactMap { folder in
			guard let data = try? Data(contentsOf: folder.appending(path: Self.fileName)) else { return nil }
			return try? JSONDecoder().decode(DocumentBinding.self, from: data)
		}
	}

	public func binding(id: String) -> DocumentBinding? {
		guard let data = try? Data(contentsOf: folder(for: id).appending(path: Self.fileName)) else { return nil }
		return try? JSONDecoder().decode(DocumentBinding.self, from: data)
	}

	/// Written beside, flushed to the disk, then renamed over binding.json,
	/// so a crash leaves the old binding or the new one. The pending id must
	/// be on disk before a save's swap.
	public func save(_ binding: DocumentBinding) throws {
		let folder = folder(for: binding.id)
		let target = folder.appending(path: Self.fileName)
		let partial = folder.appending(path: ".\(Self.fileName).\(UUID().uuidString)")
		do {
			let data = try JSONEncoder().encode(binding)
			guard FileManager.default.createFile(atPath: partial.path(percentEncoded: false), contents: data) else {
				throw DocumentError.io("Can't write in \(folder.path(percentEncoded: false)).")
			}
			let handle = try FileHandle(forWritingTo: partial)
			_ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
			try handle.close()
			guard rename(partial.path(percentEncoded: false), target.path(percentEncoded: false)) == 0 else {
				throw DocumentError.io("Can't update \(target.path(percentEncoded: false)).")
			}
			let directory = open(folder.path(percentEncoded: false), O_RDONLY)
			if directory >= 0 {
				_ = fsync(directory)
				close(directory)
			}
		} catch {
			try? FileManager.default.removeItem(at: partial)
			throw error as? DocumentError ?? DocumentError.io("Can't update \(target.path(percentEncoded: false)). Check the disk has space.")
		}
	}

	/// The working copy, its lock, its snapshots and the binding go together.
	public func remove(id: String) {
		try? FileManager.default.removeItem(at: folder(for: id))
	}
}

public enum DocumentNames {
	public static let fileExtension = "veritas"

	public static func name(of document: URL) -> String {
		document.pathExtension == fileExtension ? document.deletingPathExtension().lastPathComponent : document.lastPathComponent
	}

	/// What a save panel suggests: the budget's name, without characters a
	/// file name can't hold.
	public static func suggestedFileName(for budgetName: String) -> String {
		let cleaned = budgetName
			.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }
			.reduce(into: "") { $0.append($1) }
			.trimmingCharacters(in: .whitespaces)
		let name = cleaned.drop { $0 == "." }
		return "\(name.isEmpty ? "Budget" : String(name)).\(fileExtension)"
	}
}

/// What the document layer reports in words for the window.
public enum DocumentError: Error, Equatable, Sendable {
	case io(String)
	/// The file can't be adopted, with the sentence to show.
	case refused(String)
	/// The file is a Finder copy or restored backup of a budget this Mac
	/// already has. Opening it again with `asCopy` makes it a separate budget.
	case copyOf(name: String)
	/// Another Mac's lease says it has the file open. Opening again with
	/// `.readOnly` or `.anyway` goes ahead.
	case leasedElsewhere(device: String, since: Date)
	/// The folder picked for watching isn't the one holding `name`.
	case folderMismatch(name: String)

	public var message: String {
		switch self {
		case .io(let message), .refused(let message): message
		case .copyOf(let name): DocumentWords.copyPrompt(name)
		case .leasedElsewhere(let device, let since): DocumentWords.leasePrompt(device: device, since: since)
		case .folderMismatch(let name): DocumentWords.folderMismatch(name)
		}
	}
}

/// The Mac's name as Sharing settings show it, written into every save as
/// `saved_by`. Read from the local configuration store, never the network.
public enum DeviceName {
	public static var current: String {
		(SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
	}
}
