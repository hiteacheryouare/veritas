import Foundation
import VeritasCore

/// Budgets backed by the Rust core, each a `.veritas` file the person keeps
/// wherever they like. This Mac edits each one through a working copy in the
/// app's container, bound to the file (D85 section 1).
public struct CoreBudgetLibrary: BudgetLibrary {
	public let workingCopies: BindingStore
	public let files: any DocumentFiles
	/// The folders Veritas may watch for copies made on other Macs.
	public let grants: FolderGrants
	private let device: String
	private let deviceID: String
	private let clock: SaveClock
	private let watching: any FolderWatching
	private let leaseClock: LeaseClock

	/// `grants` defaults to a file beside the working copies' folder.
	public init(
		workingCopies: URL = URL.applicationSupportDirectory.appending(path: "Veritas/WorkingCopies", directoryHint: .isDirectory),
		files: any DocumentFiles = SystemDocumentFiles(),
		device: String = DeviceName.current,
		clock: SaveClock = .system,
		grants: FolderGrants? = nil,
		watching: any FolderWatching = SystemFolderWatching(),
		leaseClock: LeaseClock = .system,
		deviceID: String? = nil
	) {
		self.workingCopies = BindingStore(root: workingCopies)
		self.files = files
		self.device = device
		self.deviceID = deviceID ?? DeviceID.stored(in: workingCopies.deletingLastPathComponent())
		self.clock = clock
		self.grants = grants ?? FolderGrants(file: workingCopies.deletingLastPathComponent().appending(path: "FolderGrants.json"))
		self.watching = watching
		self.leaseClock = leaseClock
	}

	private var folders: DocumentFolders {
		DocumentFolders(files: files, watching: watching, leaseClock: leaseClock, device: device, deviceID: deviceID, grants: grants)
	}

	public func open(document: URL) async throws -> any BudgetSession {
		try await open(document, mode: .normal)
	}

	public func openCopy(document: URL) async throws -> any BudgetSession {
		try await open(document, mode: .asCopy)
	}

	public func open(document: URL, mode: OpenMode) async throws -> any BudgetSession {
		try await open(document, mode: mode)
	}

	public func folderWatchState(for document: URL) -> FolderWatchState {
		let folder = document.deletingLastPathComponent()
		return grants.resolve(folder, files: files) == nil ? .notWatching : .watching
	}

	public func grantFolder(_ folder: URL, for document: URL) async throws {
		guard FolderGrants.holds(folder, document) else {
			throw DocumentError.folderMismatch(name: document.lastPathComponent)
		}
		do {
			try grants.grant(document.deletingLastPathComponent(), bookmark: try files.bookmark(for: folder))
		} catch {
			throw DocumentError.io("We couldn't keep access to \(folder.lastPathComponent). \(error.localizedDescription) Choose it again to try once more.")
		}
	}

	public func renameBudget(_ session: any BudgetSession, to typed: String) async throws -> URL {
		if let problem = DocumentNames.renameProblem(typed) { throw DocumentError.refused(problem) }
		if try await session.overview().readOnly != nil { throw DocumentError.refused(DocumentWords.renameReadOnly) }
		guard let core = session as? CoreBudgetSession, let link = core.document else {
			throw DocumentError.io("This budget has no file to rename.")
		}
		let name = DocumentNames.renameTarget(typed)
		let here = await link.saver.locate()
		let folder = grants.resolve(here.deletingLastPathComponent(), files: files)
		let accessing = folder.map(files.startAccessing) ?? false
		defer { if accessing, let folder { files.stopAccessing(folder) } }
		do {
			return try await link.saver.rename(to: name)
		} catch let error as CocoaError where error.code == .fileWriteFileExists {
			throw DocumentError.refused(DocumentWords.renameTaken(name))
		} catch where folder == nil && DocumentSaver.isPermissionError(error) {
			throw DocumentError.folderNeeded(name: DocumentNames.name(of: here))
		} catch let error as DocumentError {
			throw error
		} catch {
			throw DocumentError.io(DocumentWords.renameFailed(DocumentNames.name(of: here), error))
		}
	}

	/// Another Mac's fresh lease on the file, read through the folder grant.
	private func blockingLease(at url: URL, budgetID: String) -> Lease? {
		guard let folder = grants.resolve(url.deletingLastPathComponent(), files: files) else { return nil }
		let accessing = files.startAccessing(folder)
		defer { if accessing { files.stopAccessing(folder) } }
		return Lease.blocking(at: url, budgetID: budgetID, deviceID: deviceID, now: leaseClock.now(), files: files)
	}

	private func open(_ url: URL, mode: OpenMode) async throws -> CoreBudgetSession {
		let name = DocumentNames.name(of: url)
		if files.isInTrash(url) { throw DocumentError.refused(DocumentWords.openInTrash(name)) }
		guard files.exists(url) else { throw DocumentError.refused(DocumentWords.missing(name)) }
		let downloading = files.requestDownload(url)
		try workingCopies.makeRoot()
		let staging = try Staging()
		defer { staging.remove() }
		let copy = staging.url.appending(path: url.lastPathComponent)
		do {
			try files.copyForReading(url, to: copy)
		} catch {
			throw downloading ? DocumentError.refused(DocumentWords.notDownloaded(name)) : DocumentError.io("We couldn't read \(url.lastPathComponent). \(error.localizedDescription)")
		}
		let header: DocumentHeader
		switch try files.uncoordinatedHeader(at: copy) {
		case .valid(let valid):
			header = valid
		case .refused(let reason, let mayBeDownloading):
			throw DocumentError.refused(mayBeDownloading && downloading ? DocumentWords.notDownloaded(name) : DocumentWords.refused(name, reason: reason))
		}
		if mode == .readOnly {
			return try await loadReadOnly(copy, from: url)
		}
		if mode != .anyway, let lease = blockingLease(at: url, budgetID: header.budgetId) {
			throw DocumentError.leasedElsewhere(device: lease.device, since: lease.since)
		}
		let bindings = workingCopies.all()
		if mode != .asCopy, let owner = bindings.first(where: { $0.budgetID == header.budgetId && $0.lastGeneration == header.generation && lostItsName($0, to: url) }) {
			return try await resume(try rebound(owner, to: url), at: url, landed: nil)
		}
		let plan = DocumentOpening.plan(for: url, header: header, bindings: bindings, isOpen: { workingCopies.isOpen(id: $0.id) }, resolve: whereIs)
		switch plan {
		case .resume(let binding):
			return try await resume(binding, at: url, landed: nil)
		case .resumeLanded(let binding):
			return try await resume(binding, at: url, landed: header)
		case .conflict(let binding):
			return try await resume(binding, at: url, landed: nil, conflict: true)
		case .replaced(let binding):
			return try await resume(try unstopped(binding), at: url, landed: nil)
		case .reload(let replaced):
			let (session, binding) = try await load(copy, from: url, header: header, settings: replaced.settingsURL, writtenAgain: replaced.writtenAgain)
			moveSnapshots(from: replaced, to: binding)
			workingCopies.remove(id: replaced.id)
			return session
		case .copy(let original):
			if mode != .asCopy, header.generation == original.lastGeneration, let bound = movedOnWithout(original) {
				return try await resume(original, at: bound, landed: nil, conflict: true)
			}
			guard mode == .asCopy else {
				if original.writtenAgain?.generation == header.generation,
					let kept = Self.header(at: whereIs(original), files: files), kept.budgetId == header.budgetId, let last = original.lastGeneration, kept.generation == last || kept.lineage.contains(last) {
					let folder = whereIs(original).deletingLastPathComponent().path(percentEncoded: false)
					throw DocumentError.earlierFileOf(name: original.name, folder: FileManager.default.displayName(atPath: folder), settings: original.settingsURL)
				}
				throw DocumentError.copyOf(name: original.name, settings: original.settingsURL)
			}
			let (session, binding) = try await load(copy, from: url, header: header, asNewBudget: true)
			do {
				try await firstSave(session)
			} catch {
				await session.close()
				workingCopies.remove(id: binding.id)
				throw error
			}
			return session
		case .diverged(var bound):
			if bound.stopped == nil {
				let stop = DocumentStop.diverged(copy: url.path(percentEncoded: false), bookmark: try? files.bookmark(for: url))
				bound = try workingCopies.exclusively(id: bound.id) {
					var stored = workingCopies.binding(id: bound.id) ?? bound
					stored.stopped = stored.stopped ?? stop
					try workingCopies.save(stored)
					return stored
				}
			}
			return try await resume(bound, at: whereIs(bound), landed: nil)
		case .fresh:
			return try await load(copy, from: url, header: header).session
		}
	}

	/// Opens the working copy as it was. One a crash left with unsaved
	/// commits is saved before anything else happens. `conflict`: the plan
	/// found the file moved on without this working copy, from reads taken
	/// before the writer lock.
	private func resume(_ binding: DocumentBinding, at url: URL, landed: DocumentHeader?, conflict: Bool = false) async throws -> CoreBudgetSession {
		let path = workingCopies.folder(for: binding.id).path(percentEncoded: false)
		let session = CoreBudgetSession(try await Core.cancellable { try await Session.open(directory: path, today: WorkspaceModel.today(), cancel: $0) }, workingCopy: (workingCopies, binding.id))
		var binding = binding
		var landed = landed
		do {
			if conflict, !(try await session.isReadOnly()) {
				// Only the window holding the lock keeps the stop, and it reads
				// both again now that no window on this Mac can save: an open
				// that overlapped another window's closing save saw a file
				// that has since caught up.
				binding = workingCopies.binding(id: binding.id) ?? binding
				switch try? files.readHeader(at: url) {
				case .valid(let onDisk)? where onDisk.generation == binding.lastGeneration:
					break
				case .valid(let onDisk)? where onDisk.generation == binding.pendingGeneration:
					landed = onDisk
				default:
					binding.stopped = binding.stopped ?? .changedOnDisk
				}
			}
			guard let saver = try await bind(session, to: binding, at: url) else { return session }
			if let landed {
				try await saver.adoptLanded(landed)
			} else {
				await saver.clearPending()
			}
			if !binding.closedCleanly, let autosave = session.document?.autosave {
				await autosave.carryUnsaved()
				if binding.stopped == nil { await autosave.saveNow() }
			}
			return session
		} catch {
			await session.close()
			throw error
		}
	}

	/// The binding's own file when it holds saves that don't descend from
	/// the working copy's: a sync service kept the other Mac's version under
	/// the name and renamed this Mac's, so the copy is this Mac's latest and
	/// the two are in conflict (D85 section 6, family 6).
	private func movedOnWithout(_ binding: DocumentBinding) -> URL? {
		let bound = whereIs(binding)
		guard let last = binding.lastGeneration, let onDisk = Self.header(at: bound, files: files),
			onDisk.generation != binding.pendingGeneration, !onDisk.lineage.contains(last)
		else { return nil }
		return bound
	}

	/// Another budget's file is where this one's was, as when two budgets
	/// swap names in Finder, so the file at `url` that carries its last save is it.
	private func lostItsName(_ binding: DocumentBinding, to url: URL) -> Bool {
		let bound = whereIs(binding)
		guard !DocumentOpening.sameFile(bound, url), let there = Self.header(at: bound, files: files) else { return false }
		return there.budgetId != binding.budgetID
	}

	private func rebound(_ binding: DocumentBinding, to url: URL) throws -> DocumentBinding {
		let bookmark = try bookmark(for: url)
		return try workingCopies.exclusively(id: binding.id) {
			var stored = workingCopies.binding(id: binding.id) ?? binding
			stored.bookmark = bookmark
			stored.moved(to: url)
			// What had changed under the old name was the other budget's file.
			if stored.stopped == .changedOnDisk { stored.stopped = nil }
			try workingCopies.save(stored)
			return stored
		}
	}

	/// The change that stopped it was another budget's file arriving, so there
	/// are no two versions to choose between. The save on opening says so.
	private func unstopped(_ binding: DocumentBinding) throws -> DocumentBinding {
		try workingCopies.exclusively(id: binding.id) {
			var stored = workingCopies.binding(id: binding.id) ?? binding
			if stored.stopped == .changedOnDisk { stored.stopped = nil }
			stored.closedCleanly = false
			try workingCopies.save(stored)
			return stored
		}
	}

	/// Where a binding's file is: where its bookmark points, or where it was
	/// last seen when the bookmark no longer resolves.
	private func whereIs(_ binding: DocumentBinding) -> URL {
		(try? files.resolve(binding.bookmark).url) ?? binding.documentURL
	}

	/// Loads the file into a new working copy of its own. `asNewBudget`: a
	/// copy that becomes a separate budget gets its id before the folder
	/// watch starts, or the scan would take the original for its conflict.
	/// `settings` is where the budget's settings are on this Mac. A budget new
	/// to it starts where its settings wait when it was here before, so it never
	/// passes for the owner of what another budget left under its path.
	private func load(
		_ copy: URL,
		from url: URL,
		header: DocumentHeader,
		asNewBudget: Bool = false,
		settings: URL? = nil,
		writtenAgain: DocumentBinding.WrittenAgain? = nil
	) async throws -> (session: CoreBudgetSession, binding: DocumentBinding) {
		let name = DocumentNames.name(of: url)
		let bookmark = try bookmark(for: url)
		let id = workingCopies.newID()
		let folder = workingCopies.folder(for: id)
		let path = folder.path(percentEncoded: false)
		let source = copy.path(percentEncoded: false)
		let core: Session
		do {
			core = try await Core.cancellable { try await Session.loadDocument(path: source, intoDirectory: path, name: name, cancel: $0) }
		} catch FfiError.Invalid(let reason) {
			throw DocumentError.refused(DocumentWords.refused(name, reason: reason))
		}
		let session = CoreBudgetSession(core, workingCopy: (workingCopies, id))
		var budgetID = header.budgetId
		do {
			if asNewBudget, !(try await session.isReadOnly()) {
				budgetID = try await session.mintBudgetID()
			}
		} catch {
			await session.close()
			workingCopies.remove(id: id)
			throw error
		}
		var binding = DocumentBinding(
			id: id,
			budgetID: budgetID,
			bookmark: bookmark,
			documentPath: url.path(percentEncoded: false),
			lastGeneration: header.generation,
			lineage: header.lineage,
			closedCleanly: true
		)
		binding.writtenAgain = writtenAgain
		binding.settingsFollowed(to: settings ?? workingCopies.settingsAfterRemoval(of: budgetID))
		do {
			try workingCopies.save(binding)
			_ = try await bind(session, to: binding, at: url)
		} catch {
			await session.close()
			workingCopies.remove(id: id)
			throw error
		}
		return (session, binding)
	}

	/// Gives the session its file. A working copy this Mac can't write, such
	/// as one from a newer Veritas, gets no saver: nothing is written to the file.
	@discardableResult
	private func bind(_ session: CoreBudgetSession, to binding: DocumentBinding, at url: URL) async throws -> DocumentSaver? {
		session.documentURL.set(url)
		if try await session.isReadOnly() { return nil }
		let saver = DocumentSaver(binding: binding, store: workingCopies, files: files, copy: session, device: device)
		session.documentURL.set(await saver.locate())
		try await saver.markOpen()
		try await session.setBudgetName(DocumentNames.name(of: await saver.documentURL))
		try await follow(session, with: saver)
		return saver
	}

	/// From here on `saver` saves what `session` commits, and follows its file.
	private func follow(_ session: CoreBudgetSession, with saver: DocumentSaver) async throws {
		try await session.attach(saver, clock: clock, folders: folders)
		await saver.settleRename()
		await session.checkCloudVersions()
		await session.startWatchingFolder()
		await session.refreshDocumentState()
	}

	/// Another Mac has the file open and the person chose to look only: the
	/// file is loaded into a working copy of its own, read-only in the core,
	/// never bound and removed once the window closes.
	private func loadReadOnly(_ copy: URL, from url: URL) async throws -> CoreBudgetSession {
		let name = DocumentNames.name(of: url)
		let scratch = FileManager.default.temporaryDirectory.appending(path: "read-only-\(UUID().uuidString)", directoryHint: .isDirectory)
		let folder = scratch.appending(path: "budget", directoryHint: .isDirectory)
		let source = copy.path(percentEncoded: false)
		do {
			try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
			let core = try await Core.cancellable {
				try await Session.loadDocumentReadOnly(path: source, intoDirectory: folder.path(percentEncoded: false), name: name, cancel: $0)
			}
			let session = CoreBudgetSession(core, scratch: scratch)
			session.documentURL.set(url)
			return session
		} catch FfiError.Invalid(let reason) {
			try? FileManager.default.removeItem(at: scratch)
			throw DocumentError.refused(DocumentWords.refused(name, reason: reason))
		} catch {
			try? FileManager.default.removeItem(at: scratch)
			throw error
		}
	}

	private func bookmark(for url: URL) throws -> Data {
		do {
			return try files.bookmark(for: url)
		} catch {
			throw DocumentError.io("We couldn't keep access to \(url.lastPathComponent). \(error.localizedDescription) Choose it again to try once more.")
		}
	}

	/// Budgets whose files moved since a window last had them open. One that's
	/// open is left to its own window, which follows its file as it goes.
	public func followMoves(_ move: @escaping @Sendable ([BudgetMove]) -> Void) async {
		let workingCopies = workingCopies
		let files = files
		await Blocking.run {
			// A file a sync service evicted waits for its own window: reading it here would hold up this one.
			let found = workingCopies.all().compactMap { binding -> (id: String, move: BudgetMove)? in
				guard let now = try? files.resolve(binding.bookmark).url else { return nil }
				let move = BudgetMove(from: binding.settingsURL, to: now)
				guard move.changesPath, !files.isInTrash(now), Self.isDownloaded(now, files: files), Self.header(at: now, files: files)?.budgetId == binding.budgetID else { return nil }
				return (binding.id, move)
			}
			guard !found.isEmpty else { return }
			Self.following.withLock {
				let bindings = workingCopies.all()
				let moved = found.filter { id, move in
					bindings.contains { $0.id == id && $0.settingsURL == move.from } && !workingCopies.isOpen(id: id)
				}
				guard !moved.isEmpty else { return }
				workingCopies.moveSettings(moved.map { ($0.id, $0.move.to) }, among: bindings, move)
			}
		}
	}

	public func settleSettings(of session: any BudgetSession, at document: URL, from last: URL?, _ move: @escaping @Sendable ([BudgetMove]) -> Void) async -> URL {
		guard let id = (session as? CoreBudgetSession)?.workingCopyID else { return document }
		let window = ObjectIdentifier(session)
		let workingCopies = workingCopies
		let files = files
		return await Blocking.run {
			guard let known = workingCopies.binding(id: id), BudgetMove(from: known.settingsURL, to: document).changesPath else { return document }
			let there = Self.header(at: document, files: files)
			let exists = files.exists(document)
			return Self.following.withLock {
				let bindings = workingCopies.all()
				guard let binding = bindings.first(where: { $0.id == id }) else { return document }
				guard BudgetMove(from: binding.settingsURL, to: document).changesPath else { return document }
				let isWanted = bindings.contains { $0.id != id && RecentBudgets.key($0.settingsURL) == RecentBudgets.key(document) }
				let isOurs = there.map { $0.budgetId == binding.budgetID } ?? (exists && !isWanted)
				guard isOurs, !files.isInTrash(document),
					workingCopies.moveSettings([(id, document)], among: bindings, by: window, move)
				else { return binding.settingsURL }
				return document
			}
		}
	}

	private static let following = NSLock()

	private static func isDownloaded(_ url: URL, files: any DocumentFiles) -> Bool {
		let accessing = files.startAccessing(url)
		defer { if accessing { files.stopAccessing(url) } }
		return files.isDownloaded(url)
	}

	/// A bookmark goes by path first, so it finds whichever budget has the
	/// name now: only the header says whose file it is.
	private static func header(at url: URL, files: any DocumentFiles) -> DocumentHeader? {
		let accessing = files.startAccessing(url)
		defer { if accessing { files.stopAccessing(url) } }
		guard case .valid(let header)? = try? files.readHeader(at: url) else { return nil }
		return header
	}

	/// Snapshots belong to the budget on this Mac, not to one working copy of it.
	private func moveSnapshots(from old: DocumentBinding, to new: DocumentBinding) {
		let manager = FileManager.default
		let from = workingCopies.folder(for: old.id).appending(path: "snapshots", directoryHint: .isDirectory)
		let to = workingCopies.folder(for: new.id).appending(path: "snapshots", directoryHint: .isDirectory)
		guard let names = try? manager.contentsOfDirectory(atPath: from.path(percentEncoded: false)) else { return }
		try? manager.createDirectory(at: to, withIntermediateDirectories: true)
		for name in names where !manager.fileExists(atPath: to.appending(path: name).path(percentEncoded: false)) {
			try? manager.moveItem(at: from.appending(path: name), to: to.appending(path: name))
		}
	}

	public func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		let zipPath = zip.path(percentEncoded: false)
		var edits: [ActualEdit] = []
		let (session, id) = try await makeWorkingCopy(named: zip.deletingPathExtension().lastPathComponent) { folder in
			let imported = try await Core.cancellable { try await Session.importActualZip(zip: zipPath, intoDirectory: folder, today: WorkspaceModel.today(), cancel: $0) }
			edits = try await Core.run { try imported.actualEdits() }
			return imported
		}
		session.importedEdits.set(edits)
		return CoreBudgetDraft(session, id: id, library: self)
	}

	public func draftBudget(_ budget: NewBudget) async throws -> any BudgetDraft {
		let (session, id) = try await makeWorkingCopy(named: budget.name) { try await Self.build(budget, named: budget.name, in: $0) }
		return CoreBudgetDraft(session, id: id, library: self)
	}

	public func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		let name = DocumentNames.name(of: document)
		return try await makeNew(at: document) { try await Self.build(budget, named: name, in: $0) }
	}

	private static func build(_ budget: NewBudget, named name: String, in folder: String) async throws -> Session {
		let format = NumberFormat(currency: budget.currencyCode.isEmpty ? nil : budget.currencyCode, style: budget.numberStyle, hideDecimals: false)
		let options = NewBudgetOptions(
			retirement401k: budget.hasRetirementPlan,
			hsa: budget.hasHealthSavingsAccount,
			accounts: budget.accounts.map { NewAccount(name: $0.name, kind: $0.type, startingBalance: $0.balance) }
		)
		return try await Core.cancellable { try await Session.createBudget(name: name, directory: folder, format: format, options: options, today: WorkspaceModel.today(), cancel: $0) }
	}

	public func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview {
		try await Core.cancellable { try await VeritasCore.ynabPreview(request: request, cancel: $0) }
	}

	public func readYnab(name: String, request: YnabRequest) async throws -> any BudgetDraft {
		let (session, id) = try await makeWorkingCopy(named: name) { folder in
			try await Core.cancellable { try await Session.createYnabBudget(name: name, directory: folder, request: request, cancel: $0) }
		}
		return CoreBudgetDraft(session, id: id, library: self)
	}

	/// A new budget's working copy with no file yet. It's marked as one until
	/// it's saved, so a copy left behind by a quit is found at the next launch.
	private func makeWorkingCopy(named name: String, _ build: (String) async throws -> Session) async throws -> (session: CoreBudgetSession, id: String) {
		try workingCopies.makeRoot()
		let id = workingCopies.newID()
		let session = CoreBudgetSession(try await build(workingCopies.folder(for: id).path(percentEncoded: false)), workingCopy: (workingCopies, id))
		workingCopies.markDraft(id: id)
		if case .auditFailed? = try? await session.readOnlyKind() {
			await session.close()
			workingCopies.remove(id: id)
			throw DocumentError.refused(DocumentWords.damagedImport(name))
		}
		return (session, id)
	}

	/// Builds a new budget's working copy, then saves it to `document` at
	/// once. A budget whose first save fails is taken away again.
	func makeNew(at document: URL, _ build: (String) async throws -> Session) async throws -> CoreBudgetSession {
		let (session, id) = try await makeWorkingCopy(named: DocumentNames.name(of: document), build)
		do {
			return try await save(session, id: id, to: document)
		} catch {
			await session.close()
			workingCopies.remove(id: id)
			throw error
		}
	}

	/// A draft's first save. When it fails the working copy is a draft again, bound to nothing.
	func save(_ session: CoreBudgetSession, id: String, to document: URL) async throws -> CoreBudgetSession {
		let name = DocumentNames.name(of: document)
		guard !files.isInTrash(document) else { throw DocumentError.io(DocumentWords.saveAsInTrash) }
		switch try? await session.readOnlyKind() {
		case .auditFailed?: throw DocumentError.refused(DocumentWords.damagedImport(name))
		case .some: return try await writeOnce(session, id: id, to: document)
		case nil: break
		}
		let header = try await session.documentHeader()
		var binding = DocumentBinding(id: id, budgetID: header.budgetId, bookmark: Data(), documentPath: document.path(percentEncoded: false))
		binding.settingsFollowed(to: workingCopies.folder(for: id))
		do {
			try workingCopies.save(binding)
		} catch {
			throw DocumentError.io(DocumentWords.copyNotMade)
		}
		let saver = DocumentSaver(binding: binding, store: workingCopies, files: files, copy: session, device: device)
		do {
			try await saver.markOpen()
			try await session.setBudgetName(name)
			switch await saver.save() {
			case .saved: break
			case .stopped(.inTrash): throw DocumentError.io(DocumentWords.saveAsInTrash)
			case .stopped(let notice): throw DocumentError.io(notice.message)
			case .failed: throw DocumentError.io(DocumentWords.notSavedThere(name))
			}
			session.documentURL.set(await saver.locate())
			try await follow(session, with: saver)
		} catch {
			await saver.release()
			workingCopies.unbind(id: id)
			throw error
		}
		workingCopies.unmarkDraft(id: id)
		return session
	}

	/// A budget that opens read-only, such as a tracking budget, is never
	/// edited, but its file still has to exist: it's written once, then
	/// opened like any other file. One whose check found damage isn't: the
	/// document would carry the damage, and opening it would refuse it.
	private func writeOnce(_ session: CoreBudgetSession, id: String, to document: URL) async throws -> CoreBudgetSession {
		do {
			let directory = try files.replacementDirectory(for: document)
			defer { files.remove(directory) }
			let temp = directory.appending(path: document.lastPathComponent)
			_ = try await session.writeDocument(to: temp, device: device)
			try files.replace(document, with: temp) { _, _ in }
		} catch {
			throw DocumentError.io(DocumentWords.notSavedThere(DocumentNames.name(of: document)))
		}
		let edits = session.importedEdits.value
		await session.close()
		workingCopies.remove(id: id)
		let opened = try await open(document, mode: .normal)
		opened.importedEdits.set(edits)
		return opened
	}

	private func firstSave(_ session: CoreBudgetSession) async throws {
		guard let autosave = session.document?.autosave else { return }
		switch await autosave.saveNow() {
		case .saved: return
		case .stopped(let notice): throw DocumentError.io(notice.message)
		case .failed(let problem): throw DocumentError.io(problem)
		}
	}

	/// Actual's own currency list, in its order. "None" has an empty code.
	public func currencies() async throws -> [CurrencyOption] {
		try await Core.run { try VeritasCore.currencies() }.map { currency in
			CurrencyOption(
				code: currency.code, name: currency.name, symbol: currency.symbol,
				numberStyle: currency.numberFormat, decimalPlaces: currency.decimalPlaces
			)
		}
	}

	public func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 {
		try await Core.run { try VeritasCore.evaluateAmount(text: text, style: style) }
	}

	/// The file goes to the Trash, where it can be put back; only then are
	/// this Mac's settings for it, its working copy, its lock and its snapshots
	/// removed. A file that can't be found, as on a drive that isn't connected,
	/// keeps everything.
	public func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws {
		let bindings = workingCopies.all()
		let budgetID = Self.header(at: document, files: files)?.budgetId
		let bound = bindings.filter { DocumentOpening.sameFile(whereIs($0), document) && (budgetID == nil || budgetID == $0.budgetID) }
		let held = bound.compactMap { try? files.resolve($0.bookmark).url }.filter { files.startAccessing($0) }
		defer { held.forEach(files.stopAccessing) }
		guard files.exists(document) else {
			throw DocumentError.io(DocumentWords.notTrashed(DocumentNames.name(of: document)))
		}
		do {
			try files.trash(document)
		} catch {
			throw DocumentError.io("We couldn't move \(document.lastPathComponent) to the Trash. \(error.localizedDescription)")
		}
		Self.following.withLock {
			let ids = Set(bound.map(\.id))
			let current = workingCopies.all()
			let going = current.filter { ids.contains($0.id) }.map(\.settingsURL) + [document]
			let staying = Set(current.filter { !ids.contains($0.id) }.map { RecentBudgets.key($0.settingsURL) })
			// Before the delete, so a crash in the middle of it leaves nothing for the next budget at this path.
			going.filter { !staying.contains(RecentBudgets.key($0)) }.forEach(settings.forget)
			ids.forEach(workingCopies.remove)
		}
	}

	/// This Mac's working copies, for Settings › Backups › Budgets on this Mac. A bound file that
	/// can't be found is listed too: that is how a working copy left behind
	/// by Delete… on a drive that wasn't connected gets cleaned up.
	public func storedBudgets() async -> [StoredBudget] {
		let library = self
		return await Task.detached(priority: .userInitiated) {
			library.workingCopies.all().map { binding in
				let (url, exists) = library.state(of: binding)
				let folder = library.workingCopies.folder(for: binding.id)
				return StoredBudget(
					id: binding.id,
					name: DocumentNames.name(of: url),
					documentPath: url.path(percentEncoded: false),
					fileExists: exists,
					lastSaved: binding.lastSavedAt ?? Self.modified(folder.appending(path: "db.sqlite")),
					bytes: Self.size(of: folder),
					isOpen: library.workingCopies.isOpen(id: binding.id),
					hasUnsavedWork: binding.hasUnsavedWork
				)
			}
			.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
		}.value
	}

	/// Deletes the working copy, binding, lock and snapshots, and nothing
	/// else: the `.veritas` file is where it was, and the old container
	/// budgets folder is never looked at.
	public func removeFromThisMac(id: String, settings: any LocalBudgetSettings) async throws {
		guard !id.contains("/"), let binding = workingCopies.binding(id: id) else { return }
		guard !workingCopies.isOpen(id: id) else {
			throw DocumentError.io(DocumentWords.stillOpen)
		}
		let (url, exists) = state(of: binding)
		if binding.hasUnsavedWork, exists {
			throw DocumentError.io(DocumentWords.unsavedWork(DocumentNames.name(of: url)))
		}
		let mayComeBack = (exists && !files.isInTrash(url)) || RecentBudgets.location(url) == .unmounted
		try Self.following.withLock {
			guard !workingCopies.isOpen(id: id) else { throw DocumentError.io(DocumentWords.stillOpen) }
			let bindings = workingCopies.all()
			let kept = (bindings.first { $0.id == id } ?? binding).settingsURL
			guard !bindings.contains(where: { $0.id != id && RecentBudgets.key($0.settingsURL) == RecentBudgets.key(kept) }) else {
				workingCopies.remove(id: id)
				return
			}
			guard mayComeBack else {
				settings.forget(kept)
				workingCopies.remove(id: id)
				return
			}
			// Before the delete, so a crash in the middle of it leaves nothing at the file's path.
			let waiting = workingCopies.settingsAfterRemoval(of: binding.budgetID)
			workingCopies.moveSettings([(id, waiting)], among: bindings, settings.moved)
			workingCopies.remove(id: id)
			if let left = workingCopies.binding(id: id), RecentBudgets.key(left.settingsURL) != RecentBudgets.key(waiting) {
				settings.moved([BudgetMove(from: waiting, to: left.settingsURL)])
			}
		}
	}

	/// Where the binding's file is, and whether it's there. The bookmark's
	/// scope is held while asking, since the sandbox answers "no" about a file it hasn't granted.
	private func state(of binding: DocumentBinding) -> (url: URL, exists: Bool) {
		let resolved = try? files.resolve(binding.bookmark)
		let url = resolved?.url ?? binding.documentURL
		let accessing = resolved != nil && files.startAccessing(url)
		defer { if accessing { files.stopAccessing(url) } }
		return (url, files.exists(url))
	}

	private static func modified(_ url: URL) -> Date? {
		(try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
	}

	private static func size(of folder: URL) -> Int64 {
		let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey]
		guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
		var total: Int64 = 0
		for case let file as URL in files where file.pathExtension != "partial" {
			let values = try? file.resourceValues(forKeys: Set(keys))
			total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
		}
		return total
	}

	/// Opens and closes every working copy a crash left with unsaved
	/// commits: opening saves them first, through the same check as every save.
	public func recoverUnsavedWork() async {
		let library = self
		await Recovery.shared.once(for: workingCopies.root) {
			library.workingCopies.removeDrafts()
			for binding in library.workingCopies.all() where !binding.closedCleanly && binding.stopped == nil && binding.lastGeneration != nil {
				guard let url = try? library.files.resolve(binding.bookmark).url else { continue }
				let accessing = library.files.startAccessing(url)
				await (try? library.open(url, mode: .normal))?.close()
				if accessing { library.files.stopAccessing(url) }
			}
		}
	}
}

extension CoreBudgetLibrary {
	/// D85 section 4: the person keeps one version and the other is set
	/// aside as a separate budget, never deleted and never merged. Keeping
	/// this Mac's lifts the stop and saves over the bookmarked file at once;
	/// keeping the other loads it into a new working copy that takes this
	/// one's snapshots.
	public func resolveConflict(in session: any BudgetSession, keeping side: ConflictSide, setAsideAt chosen: URL?) async throws -> ConflictResolution {
		guard let core = session as? CoreBudgetSession, let link = core.document, await link.saver.isStopped
		else { throw DocumentError.io("There's no conflict to resolve.") }
		let here = await link.saver.locate()
		guard let source = await core.conflictSource(of: link), files.exists(source.url) else {
			// Deleted, or resolved on another Mac: there's nothing left to set aside.
			return try await keepWithNothingSetAside(side, in: core, link: link, refusal: DocumentWords.otherVersionGone)
		}
		if let chosen, [here, source.url].contains(where: { DocumentOpening.sameItem($0, chosen) }) {
			throw DocumentError.io(DocumentWords.setAsideOverAVersion(chosen.lastPathComponent))
		}
		let library = self
		let files = files
		let folder = here.deletingLastPathComponent()
		let granted = grants.resolve(folder, files: files)
		let held = [granted, source.url].compactMap(\.self).filter(files.startAccessing)
		defer { held.forEach(files.stopAccessing) }
		let staging = try Staging()
		defer { staging.remove() }
		let theirs = staging.url.appending(path: "other.\(DocumentNames.fileExtension)")
		guard let other = try await Blocking.run({ try library.readOther(source, into: theirs) }) else {
			guard case .file = source else {
				throw DocumentError.refused(DocumentWords.refused(source.url.lastPathComponent, reason: "it can't be read"))
			}
			// Left where it is, untouched: nothing in it can be lost.
			return try await keepWithNothingSetAside(side, in: core, link: link, refusal: DocumentWords.otherVersionUnreadable(source.url.lastPathComponent))
		}
		guard let destination = chosen ?? granted.map({ _ in folder.appending(path: folders.setAsideName(for: DocumentNames.name(of: here), in: folder)) }) else {
			throw DocumentError.io("Choose where to save the version you don't keep.")
		}

		let notKept: URL
		switch side {
		case .thisMac:
			notKept = theirs
		case .other:
			notKept = staging.url.appending(path: "this-mac.\(DocumentNames.fileExtension)")
			_ = try await core.writeDocument(to: notKept, device: device)
		}
		try await Blocking.run { try library.setAside(notKept, at: destination, replacing: chosen != nil) }

		switch side {
		case .thisMac:
			var warning: String?
			switch source {
			case .bookmarked:
				try await keepThisMacs(in: core, link: link, settingAside: other, fromTheFile: true)
			case .file(let file):
				// Gone before the stop lifts, so a scan in between still sees the stop.
				warning = await Blocking.run { library.trashIfUnchanged(file, since: other.generation, setAside: destination) }
				try await keepThisMacs(in: core, link: link, settingAside: other, fromTheFile: false)
			case .cloudVersion(let version):
				await Blocking.run { files.markConflictVersionResolved(version, of: here) }
				try await keepThisMacs(in: core, link: link, settingAside: other, fromTheFile: false)
			}
			return ConflictResolution(session: core, warning: warning)
		case .other:
			let binding = await link.saver.binding
			var warning: String?
			let kept: URL
			switch source {
			case .bookmarked(let url):
				kept = url
			case .file(let file):
				kept = file
				warning = await Blocking.run {
					guard case .valid(let onDisk)? = try? files.readHeader(at: here), binding.hasSeen(onDisk.generation) else { return nil }
					return library.trashIfUnchanged(here, since: onDisk.generation, setAside: destination)
				}
			case .cloudVersion(let version):
				kept = here
				try await Blocking.run {
					try library.swapIn(version, at: here, expecting: binding)
					files.markConflictVersionResolved(version, of: here)
				}
			}
			await core.close()
			let reopened = try await adopt(kept, replacing: binding)
			return ConflictResolution(session: reopened, warning: warning)
		}
	}

	/// The other version can't be set aside, as it's gone or can't be read:
	/// only this Mac's can be kept.
	private func keepWithNothingSetAside(_ side: ConflictSide, in core: CoreBudgetSession, link: DocumentLink, refusal: String) async throws -> ConflictResolution {
		guard side == .thisMac else { throw DocumentError.io(refusal) }
		try await keepThisMacs(in: core, link: link, settingAside: nil, fromTheFile: false)
		return ConflictResolution(session: core)
	}

	/// The other version copied to `copy`, where no sync write can change
	/// it, and its header: `nil` when it can't be read.
	private func readOther(_ source: ConflictSource, into copy: URL) throws -> DocumentHeader? {
		try files.copyForReading(source.url, to: copy)
		guard case .valid(let header)? = try? files.uncoordinatedHeader(at: copy) else { return nil }
		return header
	}

	/// The budget's file and folder are gone and the person chose `url` in a
	/// save panel. A file there that holds a version of this budget, such as
	/// the copy set aside after a conflict, is never written over: it's the
	/// other side of a choice, or history this Mac's copy came from.
	public func saveElsewhere(_ session: any BudgetSession, at url: URL) async throws {
		guard let core = session as? CoreBudgetSession, let link = core.document else { throw DocumentError.io("There's no budget to save.") }
		let binding = await link.saver.binding
		let files = files
		let held = files.startAccessing(url)
		let (exists, there) = await Blocking.run {
			let exists = files.exists(url)
			return (exists, exists ? try? files.readHeader(at: url) : nil)
		}
		if held { files.stopAccessing(url) }
		let seen: String?
		switch there {
		case .valid(let other)? where binding.isVersion(other):
			throw DocumentError.io(DocumentWords.saveAsOverAVersion(url.lastPathComponent, name: binding.name))
		case .valid(let other)?:
			seen = other.generation
		case _ where exists:
			throw DocumentError.io(DocumentWords.saveAsOverUnreadable(url.lastPathComponent, name: binding.name))
		default:
			seen = nil
		}
		await link.saver.move(to: url, seen: seen) { binding.isVersion($0) }
		await link.autosave.carryUnsaved(uncounted: false)
		let outcome = await link.autosave.saveNow()
		if case .saved = outcome {} else { await link.saver.stayPut() }
		await core.refreshDocumentState()
		switch outcome {
		case .saved: break
		case .failed(let problem): throw DocumentError.io(problem)
		case .stopped(.inTrash): throw DocumentError.io(DocumentWords.saveAsInTrash)
		// Two versions of the budget: the window asks which to keep.
		case .stopped: return
		}
		core.documentURL.set(url)
		// The lease and the watch follow the file to its new folder.
		await link.watch.stop()
		await core.startWatchingFolder()
	}

	/// Lifts the stop and saves this Mac's version at once. The working copy
	/// counts as unsaved until a save lands, so a failed save is tried again
	/// on close, and a close that can't save leaves the binding unclean.
	private func keepThisMacs(in core: CoreBudgetSession, link: DocumentLink, settingAside other: DocumentHeader?, fromTheFile: Bool) async throws {
		try await link.saver.keepThisMacsVersion(settingAside: other, fromTheFile: fromTheFile)
		link.conflict.set(nil)
		await link.autosave.carryUnsaved()
		await link.autosave.saveNow()
		await core.refreshDocumentState()
	}

	/// The version not kept, under a new budget id, at `destination`. A name
	/// Veritas picked is never written over; one the person picked in a save
	/// panel may be, as the panel asked.
	private func setAside(_ version: URL, at destination: URL, replacing: Bool) throws {
		let directory = try files.replacementDirectory(for: destination)
		defer { files.remove(directory) }
		let temp = directory.appending(path: destination.lastPathComponent)
		_ = try setAsideDocument(from: version.path(percentEncoded: false), to: temp.path(percentEncoded: false), device: device)
		try files.replace(destination, with: temp) { _, exists in
			if !replacing, exists {
				throw DocumentError.io("\(destination.lastPathComponent) already exists, so nothing was set aside.")
			}
		}
	}

	/// The other file goes to the Trash once its version is set aside, but
	/// only while it still holds that version: a save from elsewhere since
	/// keeps it, and the scan finds it again.
	private func trashIfUnchanged(_ file: URL, since generation: String?, setAside: URL) -> String? {
		do {
			try files.trash(file) { writable in
				guard case .valid(let onDisk) = try files.uncoordinatedHeader(at: writable), onDisk.generation == generation else {
					throw ChangedSince()
				}
			}
			return nil
		} catch is ChangedSince {
			return nil
		} catch {
			return DocumentWords.notTrashedAfterChoice(file.lastPathComponent, setAside: setAside.lastPathComponent)
		}
	}

	/// iCloud's other version becomes the file, inside a coordinated write
	/// that checks the file still holds nothing this Mac hasn't set aside.
	private func swapIn(_ version: URL, at here: URL, expecting binding: DocumentBinding) throws {
		let directory = try files.replacementDirectory(for: here)
		defer { files.remove(directory) }
		let temp = directory.appending(path: here.lastPathComponent)
		try files.copyForReading(version, to: temp)
		try files.replace(here, with: temp) { writable, _ in
			guard case .valid(let onDisk) = try files.uncoordinatedHeader(at: writable), binding.hasSeen(onDisk.generation) else {
				throw DocumentError.io(DocumentWords.changedOnDisk(DocumentNames.name(of: here)))
			}
		}
	}

	/// The kept file in a working copy of its own, taking the snapshots of
	/// the one it replaces, which goes.
	private func adopt(_ kept: URL, replacing old: DocumentBinding) async throws -> CoreBudgetSession {
		let staging = try Staging()
		defer { staging.remove() }
		let copy = staging.url.appending(path: kept.lastPathComponent)
		try files.copyForReading(kept, to: copy)
		guard case .valid(let header) = try files.uncoordinatedHeader(at: copy) else {
			throw DocumentError.refused(DocumentWords.refused(DocumentNames.name(of: kept), reason: "it can't be read"))
		}
		let stored = workingCopies.binding(id: old.id) ?? old
		// The person kept the other version, so a notice about this Mac's changes is out of date.
		let lost = stored.writtenAgain.map { DocumentBinding.WrittenAgain(generation: $0.generation, told: true) }
		let (session, binding) = try await load(copy, from: kept, header: header, settings: stored.settingsURL, writtenAgain: lost)
		moveSnapshots(from: old, to: binding)
		workingCopies.remove(id: old.id)
		return session
	}
}

private struct ChangedSince: Error {}

/// The crash sweep runs once per launch, whichever window asks first, and
/// every other window waits for it before opening anything.
private actor Recovery {
	static let shared = Recovery()
	private var sweeps: [URL: Task<Void, Never>] = [:]

	func once(for root: URL, _ sweep: @escaping @Sendable () async -> Void) async {
		if let running = sweeps[root] { return await running.value }
		let task = Task { await sweep() }
		sweeps[root] = task
		await task.value
	}
}

/// A folder of the app's own temporary directory, gone once the open is done.
private struct Staging {
	let url: URL

	init() throws {
		url = FileManager.default.temporaryDirectory.appending(path: "open-\(UUID().uuidString)", directoryHint: .isDirectory)
		do {
			try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		} catch {
			throw DocumentError.io(DocumentWords.copyNotReady)
		}
	}

	func remove() {
		try? FileManager.default.removeItem(at: url)
	}
}

/// Work that blocks its thread, such as SQLite or a coordinated file read,
/// runs on a GCD thread: Swift's cooperative pool has one thread per core,
/// and blocking them stalls every task in the app.
enum Blocking {
	static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				continuation.resume(with: Result(catching: work))
			}
		}
	}

	static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
		await withCheckedContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				continuation.resume(returning: work())
			}
		}
	}
}

enum Core {
	/// Synchronous core calls block while SQLite works, so they run off the main actor.
	static func run<T: Sendable>(_ call: @escaping @Sendable () throws -> T) async throws -> T {
		try await self.call { try await Blocking.run(call) }
	}

	/// Long core work gets its own token; cancelling the Swift task cancels it,
	/// and the core then answers `Cancelled`.
	static func cancellable<T>(token: CancelToken = CancelToken(), _ work: (CancelToken) async throws -> T) async throws -> T {
		let progress = CoreProgress.current
		progress?.follow(token)
		defer { progress?.leave(token) }
		return try await withTaskCancellationHandler {
			try await call { try await work(token) }
		} onCancel: {
			token.cancel()
		}
	}

	/// The core throws an `FfiError`, or a `CardDetailsError` for what only the
	/// card password can go wrong with. A cancelled Swift task becomes `Cancelled`.
	static func call<T>(_ call: () async throws -> T) async throws -> T {
		do {
			return try await call()
		} catch let error as FfiError {
			throw error
		} catch let CardDetailsError.Budget(error) {
			throw error
		} catch let error as CardDetailsError {
			throw error
		} catch is CancellationError {
			throw FfiError.Cancelled
		} catch {
			throw FfiError.Internal(message: String(describing: error))
		}
	}

}
