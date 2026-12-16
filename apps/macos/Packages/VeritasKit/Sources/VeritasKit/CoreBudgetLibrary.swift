import Foundation
import VeritasCore

/// Budgets backed by the Rust core, each a `.veritas` file the person keeps
/// wherever they like. This Mac edits each one through a working copy in the
/// app's container, bound to the file (D85 section 1).
public struct CoreBudgetLibrary: BudgetLibrary {
	public let workingCopies: BindingStore
	public let files: any DocumentFiles
	private let device: String
	private let clock: SaveClock

	public init(
		workingCopies: URL = URL.applicationSupportDirectory.appending(path: "Veritas/WorkingCopies", directoryHint: .isDirectory),
		files: any DocumentFiles = SystemDocumentFiles(),
		device: String = DeviceName.current,
		clock: SaveClock = .system
	) {
		self.workingCopies = BindingStore(root: workingCopies)
		self.files = files
		self.device = device
		self.clock = clock
	}

	public func open(document: URL) async throws -> any BudgetSession {
		try await open(document, asCopy: false)
	}

	public func openCopy(document: URL) async throws -> any BudgetSession {
		try await open(document, asCopy: true)
	}

	private func open(_ url: URL, asCopy: Bool) async throws -> CoreBudgetSession {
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
			throw downloading ? DocumentError.refused(DocumentWords.notDownloaded(name)) : DocumentError.io("Can't read \(url.lastPathComponent). \(error.localizedDescription)")
		}
		let header: DocumentHeader
		switch try files.uncoordinatedHeader(at: copy) {
		case .valid(let valid):
			header = valid
		case .refused(let reason, let mayBeDownloading):
			throw DocumentError.refused(mayBeDownloading && downloading ? DocumentWords.notDownloaded(name) : DocumentWords.refused(name, reason: reason))
		}
		let plan = DocumentOpening.plan(for: url, header: header, bindings: workingCopies.all(), resolve: whereIs)
		switch plan {
		case .resume(let binding):
			return try await resume(binding, at: url, landed: nil)
		case .resumeLanded(let binding):
			return try await resume(binding, at: url, landed: header)
		case .conflict(var binding):
			// Kept only by the window that opens for writing: a read-only
			// window may have read the file just before the writer's save
			// landed, and the writer's own check is the one that counts.
			binding.stopped = .changedOnDisk
			return try await resume(binding, at: url, landed: nil)
		case .reload(let replaced):
			let (session, binding) = try await load(copy, from: url, header: header)
			moveSnapshots(from: replaced, to: binding)
			workingCopies.remove(id: replaced.id)
			return session
		case .copy(let original):
			guard asCopy else { throw DocumentError.copyOf(name: original.name) }
			let (session, binding) = try await load(copy, from: url, header: header)
			guard let saver = session.document?.saver else { return session }
			do {
				try await saver.adopt(budgetID: try await session.mintBudgetID())
				try await firstSave(session)
			} catch {
				await session.close()
				workingCopies.remove(id: binding.id)
				throw error
			}
			return session
		case .diverged(var bound):
			if bound.stopped == nil {
				bound.stopped = .diverged(copy: url.path(percentEncoded: false))
				try workingCopies.save(bound)
			}
			return try await resume(bound, at: whereIs(bound), landed: nil)
		case .fresh:
			return try await load(copy, from: url, header: header).session
		}
	}

	/// Opens the working copy as it was. One a crash left with unsaved
	/// commits is saved before anything else happens.
	private func resume(_ binding: DocumentBinding, at url: URL, landed: DocumentHeader?) async throws -> CoreBudgetSession {
		let path = workingCopies.folder(for: binding.id).path(percentEncoded: false)
		let session = CoreBudgetSession(try await Core.cancellable { try await Session.open(directory: path, cancel: $0) }, workingCopy: (workingCopies, binding.id))
		do {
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

	/// Where a binding's file is: where its bookmark points, or where it was
	/// last seen when the bookmark no longer resolves.
	private func whereIs(_ binding: DocumentBinding) -> URL {
		(try? files.resolve(binding.bookmark).url) ?? binding.documentURL
	}

	/// Loads the file into a new working copy of its own.
	private func load(
		_ copy: URL,
		from url: URL,
		header: DocumentHeader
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
		let binding = DocumentBinding(
			id: id,
			budgetID: header.budgetId,
			bookmark: bookmark,
			documentPath: url.path(percentEncoded: false),
			lastGeneration: header.generation,
			lineage: header.lineage,
			closedCleanly: true
		)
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
		try await session.attach(saver, clock: clock)
		return saver
	}

	private func bookmark(for url: URL) throws -> Data {
		do {
			return try files.bookmark(for: url)
		} catch {
			throw DocumentError.io("Veritas can't keep track of \(url.lastPathComponent). \(error.localizedDescription)")
		}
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

	public func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession {
		let zipPath = zip.path(percentEncoded: false)
		return try await makeNew(at: document) { folder in
			try await Core.cancellable { try await Session.importActualZip(zip: zipPath, intoDirectory: folder, cancel: $0) }
		}
	}

	public func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		let format = NumberFormat(currency: budget.currencyCode.isEmpty ? nil : budget.currencyCode, style: budget.numberStyle, hideDecimals: false)
		let options = NewBudgetOptions(
			retirement401k: budget.hasRetirementPlan,
			hsa: budget.hasHealthSavingsAccount,
			accounts: budget.accounts.map { NewAccount(name: $0.name, kind: $0.type, startingBalance: $0.balance) }
		)
		let name = DocumentNames.name(of: document)
		return try await makeNew(at: document) { folder in
			try await Core.cancellable { try await Session.createBudget(name: name, directory: folder, format: format, options: options, cancel: $0) }
		}
	}

	public func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview {
		try await Core.cancellable { try await VeritasCore.ynabPreview(request: request, cancel: $0) }
	}

	public func createYnabBudget(name: String, request: YnabRequest, saveAs document: URL) async throws -> any BudgetSession {
		let name = DocumentNames.name(of: document)
		return try await makeNew(at: document) { folder in
			try await Core.cancellable { try await Session.createYnabBudget(name: name, directory: folder, request: request, cancel: $0) }
		}
	}

	/// Builds a new budget's working copy, then saves it to `document` at
	/// once. A budget whose first save fails is taken away again.
	func makeNew(at document: URL, _ build: (String) async throws -> Session) async throws -> CoreBudgetSession {
		try workingCopies.makeRoot()
		let id = workingCopies.newID()
		let folder = workingCopies.folder(for: id)
		let session = CoreBudgetSession(try await build(folder.path(percentEncoded: false)), workingCopy: (workingCopies, id))
		switch try? await session.readOnlyKind() {
		case .auditFailed?:
			await session.close()
			workingCopies.remove(id: id)
			throw DocumentError.refused(DocumentWords.damagedImport(DocumentNames.name(of: document)))
		case .some:
			return try await writeOnce(session, id: id, to: document)
		case nil:
			break
		}
		do {
			let header = try await session.documentHeader()
			let binding = DocumentBinding(id: id, budgetID: header.budgetId, bookmark: Data(), documentPath: document.path(percentEncoded: false))
			try workingCopies.save(binding)
			try await bind(session, to: binding, at: document)
			try await firstSave(session)
		} catch {
			await session.close()
			workingCopies.remove(id: id)
			throw error
		}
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
			try files.replace(document, with: temp) { _ in }
		} catch {
			await session.close()
			workingCopies.remove(id: id)
			throw DocumentError.io("Veritas couldn't save \(DocumentNames.name(of: document)). \(DocumentSaver.problem(error))")
		}
		await session.close()
		workingCopies.remove(id: id)
		return try await open(document, asCopy: false)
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
	/// this Mac's working copy of it, its lock and its snapshots removed.
	/// A file that can't be found, as on a drive that isn't connected, keeps
	/// everything.
	public func trashBudget(document: URL) async throws {
		let bound = workingCopies.all().filter { DocumentOpening.sameFile(whereIs($0), document) }
		let held = bound.compactMap { try? files.resolve($0.bookmark).url }.filter { files.startAccessing($0) }
		defer { held.forEach(files.stopAccessing) }
		guard files.exists(document) else {
			throw DocumentError.io(DocumentWords.notTrashed(DocumentNames.name(of: document)))
		}
		do {
			try files.trash(document)
		} catch {
			throw DocumentError.io("Can't move \(document.lastPathComponent) to the Trash. \(error.localizedDescription)")
		}
		for binding in bound {
			workingCopies.remove(id: binding.id)
		}
	}

	/// This Mac's working copies, for Settings › Storage. A bound file that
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
	public func removeFromThisMac(id: String) async throws {
		guard !id.contains("/"), let binding = workingCopies.binding(id: id) else { return }
		guard !workingCopies.isOpen(id: id) else {
			throw DocumentError.io(DocumentWords.stillOpen)
		}
		let (url, exists) = state(of: binding)
		if binding.hasUnsavedWork, exists {
			throw DocumentError.io(DocumentWords.unsavedWork(DocumentNames.name(of: url)))
		}
		workingCopies.remove(id: id)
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
			for binding in library.workingCopies.all() where !binding.closedCleanly && binding.stopped == nil && binding.lastGeneration != nil {
				guard let url = try? library.files.resolve(binding.bookmark).url else { continue }
				let accessing = library.files.startAccessing(url)
				await (try? library.open(url, asCopy: false))?.close()
				if accessing { library.files.stopAccessing(url) }
			}
		}
	}
}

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
			throw DocumentError.io("Can't prepare \(url.path(percentEncoded: false)). Check the disk has space.")
		}
	}

	func remove() {
		try? FileManager.default.removeItem(at: url)
	}
}

enum Core {
	/// Synchronous core calls block while SQLite works, so they run off the main actor.
	static func run<T: Sendable>(_ call: @escaping @Sendable () throws -> T) async throws -> T {
		try await self.call { try await Task.detached(priority: .userInitiated, operation: call).value }
	}

	/// Long core work gets its own token; cancelling the Swift task cancels it,
	/// and the core then answers `Cancelled`.
	static func cancellable<T>(_ work: (CancelToken) async throws -> T) async throws -> T {
		let token = CancelToken()
		return try await withTaskCancellationHandler {
			try await call { try await work(token) }
		} onCancel: {
			token.cancel()
		}
	}

	/// Everything the core throws is an `FfiError`. A cancelled Swift task becomes `Cancelled`.
	static func call<T>(_ call: () async throws -> T) async throws -> T {
		do {
			return try await call()
		} catch let error as FfiError {
			throw error
		} catch is CancellationError {
			throw FfiError.Cancelled
		} catch {
			throw FfiError.Internal(message: String(describing: error))
		}
	}

}
