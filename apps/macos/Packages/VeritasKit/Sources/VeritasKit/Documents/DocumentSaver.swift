import Foundation
import VeritasCore

/// What the saver needs from an open working copy.
public protocol DocumentWorkingCopy: AnyObject, Sendable {
	/// A complete document at `url`, which must not exist, under a new generation.
	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader
	/// The save landed: the next one starts from its generation.
	func recordSaved(_ header: DocumentHeader) async throws
	/// The file was renamed: the budget goes by its new name.
	func renamed(to name: String) async throws
}

/// What the window says about the document while it's open.
public enum DocumentNotice: Hashable, Sendable {
	case changedOnDisk(name: String)
	case diverged(copy: String, name: String)
	case cloudConflict(name: String)
	case inTrash(name: String)
	case saveFailed(name: String, problem: String)
	case renamed(old: String, new: String, service: String)
	/// The file was gone, deleted or moved to another drive, so it was written again in `folder`.
	/// `generation` is the lost file's, so a second time is news even when it reads the same.
	case writtenAgain(name: String, folder: String, generation: String)
	/// The file and its folder are gone: the person chooses where it goes.
	case missing(name: String)
	/// The Trash was emptied with the file in it.
	case deleted(name: String)
	/// Another budget's file is where this one's was.
	case replaced(name: String)

	public var message: String {
		switch self {
		case .changedOnDisk(let name): DocumentWords.changedOnDisk(name)
		case .diverged(let copy, let name): DocumentWords.diverged(copy, name: name)
		case .cloudConflict(let name): DocumentWords.cloudConflict(name)
		case .inTrash(let name): DocumentWords.inTrash(name)
		case .saveFailed(let name, let problem): DocumentWords.saveFailed(name, problem: problem)
		case .renamed(let old, let new, let service): DocumentWords.renamed(old, to: new, by: service)
		case .writtenAgain(let name, let folder, _): DocumentWords.writtenAgain(name, in: folder)
		case .missing(let name): DocumentWords.missingWhileOpen(name)
		case .deleted(let name): DocumentWords.deletedWhileOpen(name)
		case .replaced(let name): DocumentWords.replacedWhileOpen(name)
		}
	}

	/// The person's work may be lost if they carry on, so the window asks before anything else.
	public var needsAnswer: Bool {
		switch self {
		case .renamed, .writtenAgain: false
		default: true
		}
	}

	/// Saving is over for this window: nothing is written to the file again.
	public var stopsSaving: Bool {
		switch self {
		case .saveFailed, .renamed, .writtenAgain, .missing, .deleted, .replaced: false
		default: true
		}
	}
}

/// Where the budget's file stands, for a problem that needs an answer.
public struct SaveState: Hashable, Sendable {
	public let lastSaved: Date?
	/// How many changes the file lacks, `nil` when that isn't known.
	public let unsavedChanges: Int?
	/// The file is in the Trash and this Mac knows where it was.
	public let canPutBack: Bool

	public init(lastSaved: Date?, unsavedChanges: Int?, canPutBack: Bool = false) {
		self.lastSaved = lastSaved
		self.unsavedChanges = unsavedChanges
		self.canPutBack = canPutBack
	}
}

public enum SaveOutcome: Hashable, Sendable {
	case saved(generation: String)
	case stopped(DocumentNotice)
	case failed(String)
}

/// One document's saves (D85 section 1): write the working copy into a temp
/// directory on the document's volume, record the new generation as pending,
/// then inside one coordinated write check the file still carries the
/// generation last saved or loaded and swap the new file in. Saves run one
/// at a time, off the main thread.
public actor DocumentSaver {
	public private(set) var binding: DocumentBinding
	/// A stop, a failed save or the Trash: what the window says first.
	private var problem: DocumentNotice?
	/// A rename by a sync service, said until the window closes.
	private var renamedNotice: DocumentNotice?
	/// Said until the window closes, and at the next open when nothing has said it yet.
	private var writtenAgainNotice: DocumentNotice?
	/// The person kept this Mac's version of a file that was gone, so writing it again is their answer.
	private var agreedToWriteAgain = false
	/// Where the file was before a sync service's rename `settleRename` hasn't handled yet.
	private var renamedFrom: URL?
	/// The core couldn't take the file's new name yet: each settle tries again.
	private var nameUnwritten = false
	/// Runs once a rename is settled, so the folder is looked at again.
	private var onRename: (@Sendable () -> Void)?
	public var notice: DocumentNotice? { problem ?? writtenAgainNotice ?? renamedNotice }
	private let store: BindingStore
	private let files: any DocumentFiles
	private let copy: any DocumentWorkingCopy
	private let device: String
	private let retryDelay: Duration
	/// The URL this window holds security-scoped access to.
	private var accessed: URL?
	/// Where the person chose to save a budget whose file and folder are
	/// gone, until a save lands there.
	private var movedTo: URL?
	/// What Save As found at `movedTo` when the person chose it, checked
	/// again inside the save: the generation of the budget file there, if
	/// any, and which files it must never replace.
	private var movedOver: (seen: String?, refuses: @Sendable (DocumentHeader) -> Bool)?
	private var problemBeforeMove: DocumentNotice?
	/// Where the file was before it went to the Trash.
	private var trashedFrom: URL?
	public var canPutBack: Bool {
		if case .inTrash = problem { trashedFrom != nil } else { false }
	}
	/// The actor is reentrant: without this, a save asked for while another
	/// waits on the core would write from the same generation and take the
	/// first one's swap for a change from elsewhere.
	private var latest: Task<SaveOutcome, Never>?
	/// The backup marks this saver last read from or wrote to the binding on
	/// disk, so a mark that has left the disk was forgotten by someone and one
	/// that isn't here yet was added by someone.
	private var storedBackups: Set<String>

	public init(
		binding: DocumentBinding,
		store: BindingStore,
		files: any DocumentFiles,
		copy: any DocumentWorkingCopy,
		device: String = DeviceName.current,
		retryDelay: Duration = .seconds(1)
	) {
		self.binding = binding
		self.store = store
		self.files = files
		self.copy = copy
		self.device = device
		self.retryDelay = retryDelay
		storedBackups = Set((binding.backups ?? []).map(\.key))
		problem = binding.stopped.map { Self.notice(for: $0, name: binding.name) }
		writtenAgainNotice = Self.untold(in: binding)
	}

	private static func untold(in binding: DocumentBinding) -> DocumentNotice? {
		guard let lost = binding.writtenAgain, !lost.told else { return nil }
		let folder = binding.documentURL.deletingLastPathComponent().path(percentEncoded: false)
		return .writtenAgain(name: binding.name, folder: FileManager.default.displayName(atPath: folder), generation: lost.generation)
	}

	/// The window shows the notice, so the next open doesn't repeat it.
	public func shown(_ notice: DocumentNotice) {
		guard !closed, case .writtenAgain(_, _, let generation) = notice, binding.writtenAgain == .init(generation: generation) else { return }
		binding.writtenAgain?.told = true
		try? persist()
	}

	/// The window is about to load the file again, which isn't the close that ends the notice.
	public func repeatWrittenAgain() {
		guard !closed, writtenAgainNotice != nil else { return }
		binding.writtenAgain?.told = false
		try? persist()
	}

	public var documentURL: URL { binding.documentURL }

	/// Read together, so a rename can't land between the two.
	public var leaseTarget: (document: URL, budgetID: String) { (binding.documentURL, binding.budgetID) }

	/// The file's name while the core still has the old one, which is what
	/// the budget is called once the core takes it.
	public var unwrittenName: String? { nameUnwritten ? binding.name : nil }

	/// Where the bookmark says the document is now. A stale bookmark, or one
	/// that followed a rename, is made again at once.
	public func locate() -> URL {
		if let movedTo {
			hold(movedTo)
			return movedTo
		}
		guard let resolved = try? files.resolve(binding.bookmark) else { return binding.documentURL }
		let moved = resolved.url.standardizedFileURL.path(percentEncoded: false) != binding.documentURL.standardizedFileURL.path(percentEncoded: false)
		if moved, renamedFrom == nil {
			renamedFrom = binding.documentURL
		}
		if moved, files.isInTrash(resolved.url), !files.isInTrash(binding.documentURL) {
			trashedFrom = binding.documentURL
		}
		if resolved.isStale || moved {
			if let fresh = try? files.bookmark(for: resolved.url) {
				binding.bookmark = fresh
			}
			binding.moved(to: resolved.url)
			try? persist()
		}
		hold(resolved.url)
		return resolved.url
	}

	private func hold(_ url: URL) {
		guard accessed?.standardizedFileURL != url.standardizedFileURL else { return }
		if let accessed { files.stopAccessing(accessed) }
		accessed = files.startAccessing(url) ? url : nil
	}

	/// Gives the file up: called once the window closes.
	public func release() {
		if let accessed { files.stopAccessing(accessed) }
		accessed = nil
	}

	/// Clean only when the file holds every commit, even when saving stopped:
	/// a binding left unclean is never reloaded over, and is saved first
	/// once saving can resume.
	public func markClosed(cleanly: Bool) {
		binding.closedCleanly = cleanly
		try? persist()
		closed = true
	}

	/// Set once the window's last write is done: from then on another window
	/// may hold the working copy, so this saver's binding is out of date.
	private var closed = false

	/// The window has the working copy open for writing: until it closes
	/// cleanly, a relaunch saves it first.
	public func markOpen() throws {
		binding.closedCleanly = false
		try persist()
	}

	/// The file on disk carried the pending generation: this Mac's own save
	/// landed before it could be recorded.
	public func adoptLanded(_ header: DocumentHeader) async throws {
		try await copy.recordSaved(header)
		settle(header)
		try persist()
	}

	/// A save that never landed: the file doesn't carry its generation.
	public func clearPending() {
		guard binding.pendingGeneration != nil else { return }
		binding.pendingGeneration = nil
		try? persist()
	}

	/// A stop another window kept in the binding wins over this window's
	/// copy of it, so no save of this window ever clears it.
	private func adoptStoredStop() {
		guard binding.stopped == nil, let stop = store.binding(id: binding.id)?.stopped else { return }
		binding.stopped = stop
		problem = Self.notice(for: stop, name: binding.name)
	}

	private func persist() throws {
		try store.exclusively(id: binding.id) {
			adoptStoredStop()
			try save(binding)
		}
	}

	/// Callers hold `store.exclusively(id:)`.
	private func save(_ binding: DocumentBinding) throws {
		var binding = binding
		if let stored = store.binding(id: binding.id) {
			adoptStoredBackups(stored.backups, into: &binding)
			// Only the library moves settings, and it writes that to the disk.
			binding.settingsFollowed(to: stored.settingsURL)
		}
		try store.save(binding)
		self.binding = binding
		storedBackups = Set((binding.backups ?? []).map(\.key))
	}

	/// A read-only window of the same working copy records its backups in the
	/// binding without going through this saver, so what it added is kept and
	/// what it forgot stays forgotten. A mark this saver forgot is on disk
	/// until the save that follows, and isn't taken back.
	private func adoptStoredBackups(_ stored: [BackupMark]?, into binding: inout DocumentBinding) {
		guard let stored else { return }
		let storedKeys = Set(stored.map(\.key))
		let known = Set((binding.backups ?? []).map(\.key))
		let added = stored.filter { !storedBackups.contains($0.key) && !known.contains($0.key) }
		let forgotten = storedBackups.subtracting(storedKeys)
		guard !added.isEmpty || !forgotten.isEmpty else { return }
		let kept = (binding.backups ?? []).filter { !forgotten.contains($0.key) }
		binding.backups = Array((kept + added).sorted { ($0.day, $0.folder) > ($1.day, $1.folder) }.prefix(DocumentBinding.backupMemory))
	}

	private func stopped(by stop: DocumentStop) -> SaveOutcome {
		let stopped = Self.notice(for: stop, name: binding.name)
		problem = stopped
		return .stopped(stopped)
	}

	static func notice(for stop: DocumentStop, name: String) -> DocumentNotice {
		switch stop {
		case .changedOnDisk: .changedOnDisk(name: name)
		case .diverged(let copy, _): .diverged(copy: DocumentNames.name(of: URL(filePath: copy)), name: name)
		case .cloudConflict: .cloudConflict(name: name)
		}
	}

	public var isStopped: Bool { binding.stopped != nil }

	/// The writer found the conflict itself, through its folder watch or a
	/// look at iCloud's versions. Only the window holding the working copy
	/// has a saver, so only the writer keeps a stop this way.
	public func keep(_ stop: DocumentStop) {
		guard binding.stopped == nil else { return }
		binding.stopped = stop
		problem = Self.notice(for: stop, name: binding.name)
		try? persist()
	}

	/// The person kept this Mac's version, so the stop is lifted
	/// (D85 section 4, Ryan 2026-12-14). `other` is the version set aside,
	/// `nil` when it was gone. When it was the bookmarked file itself, the
	/// next save replaces exactly that and stops again if it changed since.
	public func keepThisMacsVersion(settingAside other: DocumentHeader?, fromTheFile: Bool) throws {
		guard let stop = binding.stopped else { return }
		let answersForTheFile = stop == .changedOnDisk && other == nil && !files.exists(binding.documentURL)
		var lifted = binding
		lifted.stopped = nil
		if let other {
			if fromTheFile { lifted.lastGeneration = other.generation }
			lifted.setAside = Array(((lifted.setAside ?? []) + [other.generation]).suffix(16))
		}
		// Not persist(): it would adopt the stored stop back.
		try store.exclusively(id: lifted.id) { try save(lifted) }
		problem = nil
		agreedToWriteAgain = answersForTheFile
	}

	/// The file and its folder are gone, and the person chose `url` in a
	/// save panel: the next save writes there, over anything there, as the
	/// panel asked. A save already under way finishes first, or it would
	/// land at the old place and take the choice with it.
	public func move(to url: URL, seen: String? = nil, refusing refuses: @escaping @Sendable (DocumentHeader) -> Bool = { _ in false }) async {
		while let running = latest {
			_ = await running.value
			if latest == running { break }
		}
		movedTo = url
		movedOver = (seen, refuses)
		problemBeforeMove = problem
		problem = nil
	}

	/// A Save As that didn't land leaves the budget where it was, with the
	/// notice it had, or the stop found meanwhile.
	public func stayPut() {
		movedTo = nil
		movedOver = nil
		problem = binding.stopped.map { Self.notice(for: $0, name: binding.name) } ?? problemBeforeMove
	}

	/// Takes the file out of the Trash, back to where it was. The next save writes to it there.
	public func putBack() async throws {
		let here = locate()
		if files.isInTrash(here), !files.exists(here) { problem = .deleted(name: DocumentNames.name(of: here)) }
		guard files.isInTrash(here), let home = trashedFrom, !files.exists(home) else {
			throw DocumentError.io(DocumentWords.notPutBack(DocumentNames.name(of: trashedFrom ?? here)))
		}
		do {
			try files.move(here, to: home)
		} catch {
			throw DocumentError.io(DocumentWords.notPutBack(DocumentNames.name(of: home)))
		}
		point(at: home)
		trashedFrom = nil
		renamedFrom = nil
		problem = nil
		nameUnwritten = (try? await copy.renamed(to: binding.name)) == nil
		onRename?()
	}

	public func whenRenamed(_ action: @escaping @Sendable () -> Void) {
		onRename = action
	}

	/// Says so when the bookmark followed the file to a new name a sync
	/// service gave it, and gives the budget the new name. True when the
	/// file was renamed since the last call.
	@discardableResult
	public func settleRename() async -> Bool {
		let from = renamedFrom
		renamedFrom = nil
		if from != nil || nameUnwritten {
			// A rename can move the file while the core takes this name, so what's
			// written counts only if it's still the budget's name.
			let name = binding.name
			let written = (try? await copy.renamed(to: name)) != nil
			nameUnwritten = !written || name != binding.name
		}
		guard let from else { return false }
		let to = binding.documentURL
		if let service = SyncService.name(of: to, ubiquitous: files.isUbiquitous(to)) {
			renamedNotice = .renamed(old: from.lastPathComponent, new: to.lastPathComponent, service: service)
		}
		onRename?()
		return true
	}

	/// The person renamed the budget: the file moves to `name` in its folder
	/// between saves, and the budget goes by the new name. A sync service's
	/// rename is `settleRename`'s.
	public func rename(to name: String) async throws -> URL {
		let previous = latest
		let renaming = Task { () -> Result<URL, any Error> in
			_ = await previous?.value
			do {
				return .success(try await renameAlone(to: name))
			} catch {
				return .failure(error)
			}
		}
		// Saves asked for meanwhile wait for the move; only their order matters.
		latest = Task { _ = await renaming.value; return .failed("") }
		return try await renaming.value.get()
	}

	private func renameAlone(to name: String) async throws -> URL {
		let from = locate()
		await settleRename()
		let to = from.deletingLastPathComponent().appending(path: "\(name).\(DocumentNames.fileExtension)")
		guard from.path(percentEncoded: false) != to.path(percentEncoded: false) else { return from }
		try files.move(from, to: to)
		point(at: to)
		do {
			try await copy.renamed(to: name)
		} catch {
			// The budget keeps its old name, so the file goes back to it. If
			// it can't, the rename stands and the name follows at the next settle.
			guard (try? files.move(to, to: from)) != nil else {
				nameUnwritten = true
				onRename?()
				throw DocumentError.renamedFileOnly(name: name, document: to)
			}
			point(at: from)
			onRename?()
			throw DocumentError.io(DocumentWords.renameNotWritten(DocumentNames.name(of: from)))
		}
		onRename?()
		return to
	}

	private func point(at url: URL) {
		binding.moved(to: url)
		if let fresh = try? files.bookmark(for: url) { binding.bookmark = fresh }
		try? persist()
		hold(url)
	}

	public func save() async -> SaveOutcome {
		let previous = latest
		let next = Task {
			_ = await previous?.value
			defer { agreedToWriteAgain = false }
			return await saveAlone()
		}
		latest = next
		return await next.value
	}

	/// The file was moved while a save was on its way to it. The folder watch
	/// may have followed it first, and it may be gone from there too. Nothing
	/// at `url` and nowhere else to look is a file deleted outright.
	private func movedAway(from url: URL) -> Bool {
		guard movedTo == nil, !files.exists(url) else { return false }
		let known = [binding.documentURL, try? files.resolve(binding.bookmark).url].compactMap { $0 }
		return known.contains { $0.standardizedFileURL.path(percentEncoded: false) != url.standardizedFileURL.path(percentEncoded: false) }
	}

	/// Deleted between the save's check and its swap: the next try writes it again where it was.
	private func deletedDuringTheSwap(_ error: any Error, at url: URL) -> Bool {
		movedTo == nil && (error as? CocoaError)?.code == .fileNoSuchFile && !files.exists(url) && files.exists(url.deletingLastPathComponent())
	}

	private func saveAlone(tries: Int = 5) async -> SaveOutcome {
		adoptStoredStop()
		if let stop = binding.stopped { return stopped(by: stop) }
		// Looked at again below: the person may have taken it out of the Trash.
		if case .inTrash = problem { problem = nil }
		if let notice, notice.stopsSaving { return .stopped(notice) }
		let url = locate()
		await settleRename()
		if files.isInTrash(url) {
			let name = DocumentNames.name(of: url)
			guard movedTo != nil || files.exists(url) else {
				problem = .deleted(name: name)
				return .failed(DocumentWords.deletedWhileOpen(name))
			}
			let stop = DocumentNotice.inTrash(name: name)
			problem = stop
			return .stopped(stop)
		}
		do {
			try await adoptOwnLandedSave(at: url)
			let outcome = try await attempt(at: url, retrying: true)
			if case .saved = outcome, binding.stopped == nil { problem = nil }
			return outcome
		} catch {
			if tries > 1, movedAway(from: url) || deletedDuringTheSwap(error, at: url) {
				return await saveAlone(tries: tries - 1)
			}
			let name = DocumentNames.name(of: url)
			if !files.exists(url) {
				self.problem = .missing(name: name)
				return .failed(DocumentWords.missingWhileOpen(name))
			}
			let problem = Self.problem(error)
			self.problem = .saveFailed(name: name, problem: problem)
			return .failed(problem)
		}
	}

	/// A swap that landed but was never recorded is this Mac's own save, not a change from elsewhere.
	private func adoptOwnLandedSave(at url: URL) async throws {
		guard let pending = binding.pendingGeneration,
			case .valid(let onDisk)? = try? files.readHeader(at: url),
			onDisk.generation == pending
		else { return }
		try await adoptLanded(onDisk)
	}

	private struct ChangedOnDisk: Error {}

	private func holdsAnotherBudget(_ url: URL) -> Bool {
		guard case .valid(let onDisk)? = try? files.readHeader(at: url) else { return false }
		return !binding.isVersion(onDisk)
	}

	/// The next save looks again, since the person can put the right file back.
	@discardableResult
	public func foundAnotherBudget() -> SaveOutcome {
		let found = DocumentNotice.replaced(name: binding.name)
		problem = found
		return .failed(found.message)
	}

	private func attempt(at url: URL, retrying: Bool) async throws -> SaveOutcome {
		let directory = try files.replacementDirectory(for: url)
		defer { files.remove(directory) }
		let temp = directory.appending(path: url.lastPathComponent)
		let header = try await copy.writeDocument(to: temp, device: device)
		binding.pendingGeneration = header.generation
		try persist()
		if let stop = binding.stopped {
			binding.pendingGeneration = nil
			try persist()
			return stopped(by: stop)
		}
		let expected = movedTo == nil ? binding.lastGeneration : nil
		let lost = agreedToWriteAgain ? nil : expected.map { DocumentBinding.WrittenAgain(generation: $0) }
		let lostBefore = binding.writtenAgain
		let over = movedTo == nil ? nil : movedOver
		let name = binding.name
		var rewrote = false
		let bookmark: Data?
		do {
			bookmark = try files.replace(url, with: temp) { writable, exists in
				if let over {
					try Self.check(writable, exists: exists, against: over, files: files, file: url.lastPathComponent, name: name)
					return
				}
				guard let expected else { return }
				// A file deleted outright is written again where it was.
				guard exists else {
					if movedAway(from: url) { throw CocoaError.nothing(at: url) }
					rewrote = true
					// On the disk before the file is, so a crash in between can't leave it unsaid.
					if let lost {
						binding.writtenAgain = lost
						try persist()
					}
					return
				}
				let read = Result { try files.uncoordinatedHeader(at: writable) }
				if case .success(.valid(let onDisk)) = read, onDisk.generation == expected { return }
				// Moved or deleted while it was being read, it can look like a damaged file.
				if !files.exists(url) { throw CocoaError.nothing(at: url) }
				_ = try read.get()
				throw ChangedOnDisk()
			}
		} catch where error is ChangedOnDisk || (expected != nil && (error as? CocoaError)?.code == .fileWriteFileExists) {
			// A file that arrived after the check is refused by the move.
			if rewrote { binding.writtenAgain = lostBefore }
			binding.pendingGeneration = nil
			if holdsAnotherBudget(url) {
				try? persist()
				return foundAnotherBudget()
			}
			binding.stopped = .changedOnDisk
			try? persist()
			let stop = Self.notice(for: .changedOnDisk, name: DocumentNames.name(of: url))
			problem = stop
			return .stopped(stop)
		} catch where Self.isPermissionError(error) {
			// Apple's DTS: a sporadic 513 from cleanup after the swap already landed.
			if case .valid(let onDisk)? = try? files.readHeader(at: url), onDisk.generation == header.generation {
				return try await landed(header, at: url)
			}
			if rewrote { binding.writtenAgain = lostBefore }
			binding.pendingGeneration = nil
			try? persist()
			guard retrying else { throw error }
			try? await Task.sleep(for: retryDelay)
			return try await attempt(at: url, retrying: false)
		} catch where rewrote {
			if case .valid(let onDisk)? = try? files.readHeader(at: url), onDisk.generation == header.generation { throw error }
			binding.writtenAgain = lostBefore
			try? persist()
			throw error
		}
		let outcome = try await landed(header, at: url, bookmark: bookmark)
		return rewrote ? replacedSinceRewrite(header, at: url) ?? outcome : outcome
	}

	/// Save As writes only over what the person chose: a file that became a
	/// version of this budget, or changed at all, since then is refused, and
	/// so is one Veritas can't read, which may be this budget mid-sync.
	private static func check(
		_ writable: URL, exists: Bool, against over: (seen: String?, refuses: @Sendable (DocumentHeader) -> Bool),
		files: any DocumentFiles, file: String, name: String
	) throws {
		guard exists else { return }
		guard case .valid(let there)? = try? files.uncoordinatedHeader(at: writable) else {
			if over.seen != nil { throw DocumentError.io(DocumentWords.saveAsChanged(file)) }
			throw DocumentError.io(DocumentWords.saveAsOverUnreadable(file, name: name))
		}
		if over.refuses(there) { throw DocumentError.io(DocumentWords.saveAsOverAVersion(file, name: name)) }
		if there.generation != over.seen { throw DocumentError.io(DocumentWords.saveAsChanged(file)) }
	}

	/// A file deleted and put back by a sync client that doesn't coordinate
	/// can arrive just after this Mac wrote its own where the file was. Read
	/// once more, so that arrival is a stop now and not only at the next save.
	private func replacedSinceRewrite(_ header: DocumentHeader, at url: URL) -> SaveOutcome? {
		guard case .valid(let onDisk)? = try? files.readHeader(at: url),
			onDisk.generation != header.generation, !onDisk.lineage.contains(header.generation)
		else { return nil }
		guard binding.isVersion(onDisk) else { return foundAnotherBudget() }
		keep(.changedOnDisk)
		return .stopped(Self.notice(for: .changedOnDisk, name: DocumentNames.name(of: url)))
	}

	private func landed(_ header: DocumentHeader, at url: URL, bookmark: Data? = nil) async throws -> SaveOutcome {
		let fresh = bookmark ?? (try? files.bookmark(for: url))
		func follow() {
			if let fresh { binding.bookmark = fresh }
			binding.moved(to: url)
		}
		// The old bookmark went with the file this one replaced, so the new one
		// is kept even if the core can't record the save. A Save As waits: until
		// it's recorded, `stayPut` can still go back.
		if movedTo == nil { follow() }
		try await copy.recordSaved(header)
		settle(header)
		if movedTo != nil {
			follow()
			// The person has just said where the file goes.
			binding.writtenAgain?.told = true
			writtenAgainNotice = nil
		}
		writtenAgainNotice = Self.untold(in: binding) ?? writtenAgainNotice
		movedTo = nil
		movedOver = nil
		try persist()
		return .saved(generation: header.generation)
	}

	private func settle(_ header: DocumentHeader) {
		binding.budgetID = header.budgetId
		binding.lastGeneration = header.generation
		binding.lineage = header.lineage
		binding.pendingGeneration = nil
		binding.lastSavedAt = CoreTime.date(header.savedAt) ?? binding.lastSavedAt
	}

	/// A backup wrote a `.veritas` copy under this generation. The Mac
	/// remembers it for as long as the copy is in its folder, so a backup
	/// restored beside its budget opens as a copy, never as a conflict.
	/// `generation` is `nil` for a run that wrote no copy but may have
	/// pruned or followed a rename.
	/// False once the window has closed, so the caller records the backup in
	/// the binding on disk instead of writing this saver's old copy over it.
	@discardableResult
	public func rememberBackup(generation: String?, day: String, folder: String, renamedFrom: String? = nil, pruned: [String]) -> Bool {
		guard !closed else { return false }
		binding.rememberBackup(generation: generation, day: day, folder: folder, renamedFrom: renamedFrom, pruned: pruned)
		try? persist()
		return true
	}

	static func isPermissionError(_ error: any Error) -> Bool {
		let error = error as NSError
		if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteNoPermissionError { return true }
		return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isPermissionError) ?? false
	}

	static func problem(_ error: any Error) -> String {
		if let error = error as? DocumentError { return error.message }
		if let error = error as? FfiError {
			return switch error {
			case .Storage, .Io, .Internal: DocumentWords.notWritten
			default: ErrorPresentation.coreMessage(error)
			}
		}
		return (error as NSError).localizedDescription
	}
}
