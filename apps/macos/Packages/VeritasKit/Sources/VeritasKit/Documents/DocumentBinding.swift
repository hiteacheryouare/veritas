import Darwin
import SystemConfiguration
import Foundation
import VeritasCore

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
	public private(set) var documentPath: String
	/// Where this Mac's settings for the budget are still kept, once its file
	/// moved and until a window has taken them along. `nil` at `documentPath`.
	public private(set) var settingsPath: String?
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
	/// The `.veritas` copies this Mac's backups wrote and that are still in
	/// their folders, newest first. A backup restored beside its budget
	/// carries one of their generations, so it opens as a copy and not as
	/// another Mac's work.
	public var backups: [BackupMark]?
	/// When this Mac last saved the file, for Settings › Backups › Budgets on this Mac.
	public var lastSavedAt: Date?
	public var writtenAgain: WrittenAgain?

	/// The file was gone and its bookmark led nowhere, so a save wrote it
	/// again where it was. It may have been moved to another drive.
	public struct WrittenAgain: Codable, Hashable, Sendable {
		/// The save the file that went still holds, wherever it is.
		public let generation: String
		/// A window has said so.
		public var told = false
	}

	public init(
		id: String,
		budgetID: String,
		bookmark: Data,
		documentPath: String,
		lastGeneration: String? = nil,
		pendingGeneration: String? = nil,
		lineage: [String] = [],
		closedCleanly: Bool = false,
		stopped: DocumentStop? = nil,
		backups: [BackupMark]? = nil,
		lastSavedAt: Date? = nil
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
		self.backups = backups
		self.lastSavedAt = lastSavedAt
	}

	public var documentURL: URL { URL(filePath: documentPath) }
	public var settingsURL: URL { URL(filePath: settingsPath ?? documentPath) }

	public mutating func moved(to url: URL) {
		let path = url.path(percentEncoded: false)
		if path != documentPath { settingsPath = settingsPath ?? documentPath }
		documentPath = path
	}

	public mutating func settingsFollowed(to url: URL) {
		let path = url.path(percentEncoded: false)
		settingsPath = path == documentPath ? nil : path
	}

	/// The working copy may hold commits the file lacks: it wasn't closed with
	/// every commit saved, or saving to the file was stopped.
	public var hasUnsavedWork: Bool { !closedCleanly || stopped != nil }

	/// The file name without `.veritas`, which is the budget's name.
	public var name: String { DocumentNames.name(of: documentURL) }

	/// Whether the file whose lineage this is has carried `generation`. A lineage only reaches so far back,
	/// so the file that was gone is remembered by itself.
	public func hasSeen(_ generation: String) -> Bool {
		lineage.contains(generation) || writtenAgain?.generation == generation || backups?.contains { $0.generation == generation } == true
	}

	/// A file of this budget, one set aside from it, or one sharing its history.
	public func isVersion(_ other: DocumentHeader) -> Bool {
		other.budgetId == budgetID || hasSeen(other.generation) || wasSetAside(other.generation)
			|| other.lineage.contains { lineage.contains($0) || wasSetAside($0) }
	}

	public func wasSetAside(_ generation: String) -> Bool {
		setAside?.contains(generation) == true
	}

	/// A backup ran on `day` in `folder`. A copy it wrote under `generation`
	/// replaces that day's copy in that folder, and the copies the run's
	/// pruning deleted are forgotten, so the memory follows what the tiers
	/// keep (a monthly backup stays for a year or more) and not a count of runs.
	/// `renamedFrom` is the folder the run renamed to `folder` when it
	/// followed the budget's rename: its marks move with it, and no other
	/// folder's do, so a Finder duplicate of the folder keeps its own.
	public mutating func rememberBackup(generation: String?, day: String, folder: String, renamedFrom: String? = nil, pruned: [String]) {
		let folder = BackupMark.folderKey(folder)
		let renamedFrom = renamedFrom.map(BackupMark.folderKey)
		var marks = (backups ?? []).map { mark in
			var mark = mark
			if let renamedFrom, BackupMark.folderKey(mark.folder) == renamedFrom {
				mark.folder = folder
			}
			return mark
		}
		marks = marks.filter { mark in
			!(BackupMark.folderKey(mark.folder) == folder && (pruned.contains(mark.day) || (generation != nil && mark.day == day)))
		}
		if let generation {
			marks.append(BackupMark(day: day, folder: folder, generation: generation))
		}
		marks.sort { ($0.day, $0.folder) > ($1.day, $1.folder) }
		backups = Array(marks.prefix(Self.backupMemory))
	}

	/// Far more than the tiers keep at once for any one folder (7 days, 4
	/// weeks and 12 months), so a folder that was changed still has its old copies remembered.
	static let backupMemory = 200
}

/// One `.veritas` backup copy: when it was made, where, and the generation it carries.
public struct BackupMark: Codable, Hashable, Sendable {
	public var day: String
	public var folder: String
	public var generation: String

	var key: String { "\(folder)|\(day)|\(generation)" }

	/// One spelling per folder, whether the path came from the core or from a URL.
	static func folderKey(_ path: String) -> String {
		URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL.path(percentEncoded: false)
	}

	public init(day: String, folder: String, generation: String) {
		self.day = day
		self.folder = folder
		self.generation = generation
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

	/// Where this Mac's settings for a budget wait once it's removed from this
	/// Mac: under the budget and not its file's path, which another may take.
	func settingsAfterRemoval(of budgetID: String) -> URL {
		root.appending(path: "removed-\(budgetID)")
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
			throw DocumentError.io(DocumentWords.copyNotMade)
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
				throw DocumentError.io(DocumentWords.copyNotUpdated)
			}
			let handle = try FileHandle(forWritingTo: partial)
			_ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
			try handle.close()
			guard rename(partial.path(percentEncoded: false), target.path(percentEncoded: false)) == 0 else {
				throw DocumentError.io(DocumentWords.copyNotUpdated)
			}
			let directory = open(folder.path(percentEncoded: false), O_RDONLY)
			if directory >= 0 {
				_ = fsync(directory)
				close(directory)
			}
		} catch {
			try? FileManager.default.removeItem(at: partial)
			throw error as? DocumentError ?? DocumentError.io(DocumentWords.copyNotUpdated)
		}
	}

	/// The working copy, its lock, its snapshots and the binding go together.
	public func remove(id: String) {
		try? FileManager.default.removeItem(at: folder(for: id))
	}

	/// A budget no one has saved yet: a working copy with no file. The mark
	/// goes once its first save lands.
	func markDraft(id: String) {
		FileManager.default.createFile(atPath: draftMark(id: id), contents: nil)
	}

	func unmarkDraft(id: String) {
		try? FileManager.default.removeItem(atPath: draftMark(id: id))
	}

	private func draftMark(id: String) -> String {
		folder(for: id).appending(path: "draft").path(percentEncoded: false)
	}

	/// The first save failed, so the working copy belongs to no file again.
	func unbind(id: String) {
		try? FileManager.default.removeItem(at: folder(for: id).appending(path: Self.fileName))
	}

	/// Takes away the drafts a quit left behind. One that was saved just before keeps its working copy.
	func removeDrafts() {
		let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
		for id in names where FileManager.default.fileExists(atPath: draftMark(id: id)) && !isOpen(id: id) {
			if binding(id: id)?.lastGeneration == nil { remove(id: id) } else { unmarkDraft(id: id) }
		}
	}

	/// Whether a window of this app has the working copy open, for writing or
	/// read-only, or another process holds its writer lock (a BSD `flock`,
	/// as the core takes it).
	public func isOpen(id: String) -> Bool {
		OpenWorkingCopies.isOpen(folder(for: id)) || holdsWriterLock(id: id)
	}

	/// `window` opened the working copy. `settingsMoved` runs when another
	/// budget takes the path its settings were kept under.
	func enter(id: String, window: ObjectIdentifier, settingsMoved: @escaping @Sendable () -> Void) {
		OpenWorkingCopies.enter(folder(for: id), window: window, settingsMoved: settingsMoved)
	}

	func leave(id: String, window: ObjectIdentifier) {
		OpenWorkingCopies.leave(folder(for: id), window: window)
	}

	/// Takes this Mac's settings for each budget to its new path. Whatever is
	/// kept there for another budget first waits in that budget's own folder
	/// here, until its file turns up. One settings move at a time, each
	/// written to its binding before the next, so doing it all again after a
	/// crash or on a full disk never mixes two budgets' settings. False when
	/// it stopped before every path was free.
	/// Every window it concerns is told, but `window`, which asked. Callers
	/// keep any two of these from overlapping.
	@discardableResult
	func moveSettings(_ moves: [(id: String, to: URL)], among bindings: [DocumentBinding], by window: ObjectIdentifier? = nil, _ apply: ([BudgetMove]) -> Void) -> Bool {
		let taken = Dictionary(moves.map { (RecentBudgets.key($0.to), $0.id) }) { first, _ in first }
		for binding in bindings {
			guard let taker = taken[RecentBudgets.key(binding.settingsURL)], taker != binding.id else { continue }
			guard moveSettings(of: binding.id, to: folder(for: binding.id), by: window, apply) else { return false }
		}
		for (id, document) in moves { moveSettings(of: id, to: document, by: window, apply) }
		return true
	}

	@discardableResult
	private func moveSettings(of id: String, to url: URL, by window: ObjectIdentifier?, _ apply: ([BudgetMove]) -> Void) -> Bool {
		let isSaved = exclusively(id: id) {
			guard var binding = binding(id: id) else { return false }
			apply([BudgetMove(from: binding.settingsURL, to: url)])
			binding.settingsFollowed(to: url)
			return (try? save(binding)) != nil
		}
		// A binding that couldn't be written still says the old path: its window
		// would look, move the same settings again and be told again.
		if isSaved { OpenWorkingCopies.settingsMoved(folder(for: id), besides: window) }
		return isSaved
	}

	/// Remembers a backup in the binding for a working copy no window of
	/// this app has open for writing, such as a tracking budget's: with no
	/// saver, nothing else writes this binding.
	func rememberBackup(id: String, generation: String?, day: String, folder: String, renamedFrom: String?, pruned: [String]) {
		exclusively(id: id) {
			guard var binding = binding(id: id) else { return }
			binding.rememberBackup(generation: generation, day: day, folder: folder, renamedFrom: renamedFrom, pruned: pruned)
			try? save(binding)
		}
	}

	/// The saver of a working copy a window of this app has open for
	/// writing. A read-only window of the same budget records its backups
	/// through it, so only the window holding the lock writes the binding.
	func writer(id: String) -> DocumentSaver? {
		Self.writers.value[folder(for: id).standardizedFileURL.path(percentEncoded: false)]?.saver
	}

	func enterWriter(id: String, _ saver: DocumentSaver) {
		Self.writers.update { $0[folder(for: id).standardizedFileURL.path(percentEncoded: false)] = WeakSaver(saver: saver) }
	}

	func leaveWriter(id: String, _ saver: DocumentSaver) {
		Self.writers.update { writers in
			let key = folder(for: id).standardizedFileURL.path(percentEncoded: false)
			if writers[key]?.saver === saver { writers[key] = nil }
		}
	}

	private static let writers = Locked<[String: WeakSaver]>([:])

	/// Every read-then-write of a binding in this app runs under its working
	/// copy's lock, so a read-only window recording a backup never writes
	/// back a stop the saver has since lifted, or misses one it has since kept.
	func exclusively<T>(id: String, _ body: () throws -> T) rethrows -> T {
		let key = folder(for: id).standardizedFileURL.path(percentEncoded: false)
		var lock: NSLock?
		Self.writing.update { locks in
			lock = locks[key] ?? NSLock()
			locks[key] = lock
		}
		return try lock!.withLock(body)
	}

	private static let writing = Locked<[String: NSLock]>([:])

	private func holdsWriterLock(id: String) -> Bool {
		let descriptor = open(folder(for: id).appending(path: "veritas.lock").path(percentEncoded: false), O_RDWR)
		guard descriptor >= 0 else { return false }
		defer { close(descriptor) }
		guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
		flock(descriptor, LOCK_UN)
		return false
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

	/// The budget name a typed rename means: trimmed, and without a
	/// `.veritas` the person typed themselves.
	public static func renameTarget(_ typed: String) -> String {
		let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
		let suffix = ".\(fileExtension)"
		guard trimmed.lowercased().hasSuffix(suffix) else { return trimmed }
		return String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// What's wrong with a name the person typed for a rename, `nil` when it
	/// can be a file name as it is. Leading and trailing spaces don't count.
	public static func renameProblem(_ typed: String) -> String? {
		let name = renameTarget(typed)
		if name.isEmpty { return DocumentWords.renameNameMissing }
		if name.contains(where: { "/:\\".contains($0) || $0.isNewline }) { return DocumentWords.renameSlash }
		if name.hasPrefix(".") { return DocumentWords.renamePeriod }
		return nil
	}
}

/// What the document layer reports in words for the window.
public enum DocumentError: Error, Equatable, Sendable {
	case io(String)
	/// The file can't be adopted, with the sentence to show.
	case refused(String)
	/// The file is a Finder copy or restored backup of a budget this Mac
	/// already has. Opening it again with `asCopy` makes it a separate budget.
	/// `settings` is where the original's settings on this Mac are kept.
	case copyOf(name: String, settings: URL)
	/// The same, for the file that was gone when a save wrote it again in
	/// `folder`: it lacks what was saved since.
	case earlierFileOf(name: String, folder: String, settings: URL)
	/// Another Mac's lease says it has the file open. Opening again with
	/// `.readOnly` or `.anyway` goes ahead.
	case leasedElsewhere(device: String, since: Date)
	/// The folder picked for watching isn't the one holding `name`.
	case folderMismatch(name: String)
	/// Renaming `name` needs the sandbox's access to its folder first.
	case folderNeeded(name: String)
	/// The file took the new name at `document` but the budget inside
	/// couldn't yet, and the file couldn't go back.
	case renamedFileOnly(name: String, document: URL)

	public var message: String {
		switch self {
		case .io(let message), .refused(let message): message
		case .copyOf(let name, _): DocumentWords.copyPrompt(name)
		case .earlierFileOf(let name, let folder, _): DocumentWords.earlierFilePrompt(name, folder: folder)
		case .leasedElsewhere(let device, let since): DocumentWords.leasePrompt(device: device, since: since)
		case .folderMismatch(let name): DocumentWords.folderMismatch(name)
		case .folderNeeded(let name): DocumentWords.renameFolderMessage(name)
		case .renamedFileOnly(let name, _): DocumentWords.renameFileOnly(name)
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

private struct WeakSaver: @unchecked Sendable {
	weak var saver: DocumentSaver?
}

/// The windows of this process that have a working copy open. A read-only
/// window holds no lock, so the writer lock alone can't say a copy is in use.
enum OpenWorkingCopies {
	private static let windows = Locked<[String: [ObjectIdentifier: @Sendable () -> Void]]>([:])

	static func enter(_ folder: URL, window: ObjectIdentifier, settingsMoved: @escaping @Sendable () -> Void) {
		windows.update { $0[folder.standardizedFileURL.path, default: [:]][window] = settingsMoved }
	}

	static func leave(_ folder: URL, window: ObjectIdentifier) {
		windows.update { windows in
			let key = folder.standardizedFileURL.path
			windows[key]?[window] = nil
			if windows[key]?.isEmpty == true { windows[key] = nil }
		}
	}

	static func isOpen(_ folder: URL) -> Bool {
		windows.value[folder.standardizedFileURL.path] != nil
	}

	static func settingsMoved(_ folder: URL, besides window: ObjectIdentifier?) {
		windows.value[folder.standardizedFileURL.path]?.filter { $0.key != window }.values.forEach { $0() }
	}
}
