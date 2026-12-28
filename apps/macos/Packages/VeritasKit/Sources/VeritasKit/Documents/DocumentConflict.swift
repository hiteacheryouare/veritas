import Foundation
import VeritasCore

public enum ConflictSide: Hashable, Sendable {
	case thisMac
	case other
}

/// One card of the conflict sheet (D85 section 4, Ryan 2026-12-14).
public struct ConflictVersion: Hashable, Sendable {
	public let side: ConflictSide
	public let device: String
	/// The other version's file, `nil` for this Mac's.
	public let fileName: String?
	public let savedAt: Date?
	/// `nil` when the version can't be read.
	public let transactions: UInt64?

	public init(side: ConflictSide, device: String, fileName: String?, savedAt: Date?, transactions: UInt64?) {
		self.side = side
		self.device = device
		self.fileName = fileName
		self.savedAt = savedAt
		self.transactions = transactions
	}

	public var isReadable: Bool { transactions != nil }
}

/// Two versions of one budget where neither holds the other: the person
/// keeps one, and the other is set aside as a separate budget, never
/// deleted and never merged.
public struct DocumentConflict: Hashable, Sendable, Identifiable {
	/// The budget's name: the bookmarked file's.
	public let name: String
	public let thisMac: ConflictVersion
	public let other: ConflictVersion
	/// The folder the set-aside version goes in, and its name there.
	public let folder: URL
	public let setAsideName: String
	/// With the folder grant the version not kept is written there directly;
	/// without it a save panel asks, starting in `folder`.
	public let watchesFolder: Bool
	/// The saves each version came from, newest first.
	let generations: [String]
	let otherGenerations: [String]

	public init(
		name: String, thisMac: ConflictVersion, other: ConflictVersion, folder: URL, setAsideName: String, watchesFolder: Bool,
		generations: [String] = [], otherGenerations: [String] = []
	) {
		self.name = name
		self.thisMac = thisMac
		self.other = other
		self.folder = folder
		self.setAsideName = setAsideName
		self.watchesFolder = watchesFolder
		self.generations = generations
		self.otherGenerations = otherGenerations
	}

	/// Whether the other version came from a save this Mac's version made after `generation`.
	func otherHasSaves(after generation: String?) -> Bool {
		guard let generation else { return false }
		return !Set(generations.prefix { $0 != generation }).isDisjoint(with: otherGenerations)
	}

	public var id: String {
		[name, other.fileName ?? "", other.savedAt.map { "\($0.timeIntervalSince1970)" } ?? ""].joined(separator: "|")
	}

	public var versions: [ConflictVersion] { [thisMac, other] }
}

/// Where the other version lives.
enum ConflictSource: Hashable, Sendable {
	/// The bookmarked file itself changed on disk.
	case bookmarked(URL)
	/// Another file of the budget, such as a sync client's conflicted copy.
	case file(URL)
	/// A version iCloud kept beside the bookmarked file.
	case cloudVersion(URL)

	var url: URL {
		switch self {
		case .bookmarked(let url), .file(let url), .cloudVersion(let url): url
		}
	}
}

/// The sync service a document's folder belongs to, by where it is.
enum SyncService {
	static func name(of url: URL, ubiquitous: Bool) -> String? {
		let path = url.standardizedFileURL.path(percentEncoded: false)
		if path.contains("/Library/Mobile Documents/") { return "iCloud Drive" }
		if let range = path.range(of: "/Library/CloudStorage/") {
			let folder = path[range.upperBound...].prefix { $0 != "/" }
			let provider = folder.split(separator: "-").first.map(String.init) ?? String(folder)
			return providers[provider] ?? provider
		}
		if path.contains("/Dropbox/") { return "Dropbox" }
		return ubiquitous ? "iCloud Drive" : nil
	}

	private static let providers = [
		"OneDrive": "OneDrive",
		"Dropbox": "Dropbox",
		"GoogleDrive": "Google Drive",
		"Box": "Box",
		"iCloudDrive": "iCloud Drive"
	]
}

/// Reads one version of a document for its card: the header and the
/// transaction count, from a coordinated copy so a sync write can't land
/// half way through.
struct ConflictReader {
	let files: any DocumentFiles

	struct Read {
		let header: DocumentHeader
		let transactions: UInt64
	}

	func read(_ source: ConflictSource) -> Read? {
		let staging = FileManager.default.temporaryDirectory.appending(path: "conflict-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: staging) }
		let accessing = files.startAccessing(source.url)
		defer { if accessing { files.stopAccessing(source.url) } }
		do {
			try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
			let copy = staging.appending(path: "other.veritas")
			try files.copyForReading(source.url, to: copy)
			guard case .valid(let header) = try files.uncoordinatedHeader(at: copy) else { return nil }
			return Read(header: header, transactions: try documentTransactionCount(path: copy.path(percentEncoded: false)))
		} catch {
			return nil
		}
	}

	/// The first file in `folder` holding saves this binding never saw.
	func conflictedCopy(in folder: URL, besides here: URL, of binding: DocumentBinding) -> URL? {
		files.documents(in: folder).first { file in
			guard !DocumentOpening.sameFile(file, here), case .valid(let header)? = try? files.readHeader(at: file) else { return false }
			return header.budgetId == binding.budgetID && !binding.hasSeen(header.generation) && !binding.wasSetAside(header.generation)
		}
	}

	/// The first version iCloud kept that holds saves this binding never saw.
	func cloudVersion(of here: URL, binding: DocumentBinding) -> URL? {
		files.unresolvedConflictVersions(of: here).first { version in
			guard case .valid(let header)? = try? files.readHeader(at: version) else { return false }
			return !binding.hasSeen(header.generation) && !binding.wasSetAside(header.generation)
		}
	}
}
