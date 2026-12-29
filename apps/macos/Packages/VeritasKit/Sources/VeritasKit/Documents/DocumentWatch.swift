import Foundation
import VeritasCore

/// What the window does about a document changing while it's open.
enum WatchFinding: Hashable, Sendable {
	/// A stop was kept: the conflict sheet shows.
	case conflict
	/// The file moved on from what this Mac last saw and the working copy
	/// has nothing unsaved: load it again without asking.
	case reload
	/// A sync service renamed the file: the notice shows.
	case renamed
}

/// The folder grant's half of D85 section 4 for one open, writable
/// document: the lease beside it, and an `NSFilePresenter` on its folder
/// whose events run the conflicted-copy scan and the external-change rule.
/// Without the grant it never starts, so there is no lease and no scan.
actor DocumentWatch {
	private let saver: DocumentSaver
	private let autosave: Autosave
	private let files: any DocumentFiles
	private let watching: any FolderWatching
	private let clock: LeaseClock
	private let device: String
	private let deviceID: String
	private let found: @Sendable (WatchFinding) -> Void
	private var folder: URL?
	private var accessing = false
	private var presenter: (any FolderWatch)?
	private var heartbeat: Task<Void, Never>?
	private var lease: Lease?
	private var leaseURL: URL?
	/// Events still being handled, oldest first, so a test can wait them out.
	private nonisolated let handling = Locked<[Task<Void, Never>]>([])

	init(
		saver: DocumentSaver,
		autosave: Autosave,
		files: any DocumentFiles,
		watching: any FolderWatching,
		clock: LeaseClock,
		device: String,
		deviceID: String,
		found: @escaping @Sendable (WatchFinding) -> Void
	) {
		self.saver = saver
		self.autosave = autosave
		self.files = files
		self.watching = watching
		self.clock = clock
		self.device = device
		self.deviceID = deviceID
		self.found = found
	}

	var isWatching: Bool { folder != nil }

	func start(folder: URL) async {
		guard self.folder == nil else { return }
		self.folder = folder
		accessing = files.startAccessing(folder)
		let target = await saver.leaseTarget
		writeLease(at: target.document, budgetID: target.budgetID)
		heartbeat = Task { [weak self] in await self?.beat() }
		presenter = watching.watch(folder) { [weak self] event in self?.receive(event) }
		await saver.whenRenamed { [weak self] in
			guard let self else { return }
			Task { await self.followRename() }
		}
		await scan()
	}

	/// Called once the window closes: the lease goes with it.
	func stop() async {
		presenter?.cancel()
		presenter = nil
		heartbeat?.cancel()
		heartbeat = nil
		await idle()
		removeLease()
		if accessing, let folder { files.stopAccessing(folder) }
		accessing = false
		folder = nil
	}

	nonisolated func receive(_ event: FolderEvent) {
		let task = Task { await self.handle(event) }
		handling.update { $0.append(task) }
	}

	/// Waits until every event received so far has been handled.
	func idle() async {
		while let next = handling.value.first {
			await next.value
			handling.update { if !$0.isEmpty { $0.removeFirst() } }
		}
	}

	private func handle(_ event: FolderEvent) async {
		guard folder != nil else { return }
		let here = await saver.locate()
		await moveLease()
		if await saver.settleRename() {
			found(.renamed)
			return
		}
		switch event {
		case .changed(let url) where DocumentOpening.sameFile(url, here):
			await checkBookmarked(here)
		case .changed(let url) where url.pathExtension == DocumentNames.fileExtension:
			await scan()
		case .moved:
			await scan()
		case .changed:
			break
		}
	}

	/// D85 section 4: a file whose generation moved on reloads when the
	/// working copy has nothing unsaved and the file descends from the
	/// generation it last saw. Anything else is a conflict.
	func checkBookmarked(_ here: URL) async {
		guard await saver.binding.stopped == nil, case .valid(let onDisk)? = try? files.readHeader(at: here) else { return }
		// Read after the header: the coordinated read waits behind this Mac's
		// own save, which records its generation as pending before the swap.
		let binding = await saver.binding
		guard binding.stopped == nil, let last = binding.lastGeneration,
			onDisk.generation != last, onDisk.generation != binding.pendingGeneration
		else { return }
		// An older generation of this file may be what the header read before
		// this Mac's own save swapped in. Read once that save has landed, the
		// file holds it only if an older save was put back over it.
		if binding.lineage.contains(onDisk.generation) {
			guard case .valid(let again)? = try? files.readHeader(at: here), again.generation == onDisk.generation else { return }
		}
		guard binding.isVersion(onDisk) else {
			await saver.foundAnotherBudget()
			found(.conflict)
			return
		}
		if onDisk.lineage.contains(last), !(await autosave.holdsUnsavedWork()) {
			found(.reload)
		} else {
			await saver.keep(.changedOnDisk)
			found(.conflict)
		}
	}

	/// Other `.veritas` files of this budget in the folder, and iCloud's
	/// own conflict versions. Two where neither holds the other is a conflict.
	func scan() async {
		guard let folder else { return }
		let binding = await saver.binding
		guard binding.stopped == nil else { return }
		let here = await saver.locate()
		let reader = ConflictReader(files: files)
		if let copy = await Blocking.run({ reader.conflictedCopy(in: folder, besides: here, of: binding) }) {
			await saver.keep(.diverged(copy: copy.path(percentEncoded: false), bookmark: try? files.bookmark(for: copy)))
			found(.conflict)
		} else if await Blocking.run({ reader.cloudVersion(of: here, binding: binding) }) != nil {
			await saver.keep(.cloudConflict)
			found(.conflict)
		}
	}

	private func followRename() async {
		guard folder != nil else { return }
		_ = await saver.locate()
		await moveLease()
		await scan()
	}

	/// Another Mac looks for the lease beside the file, so it moves with a rename.
	private func moveLease() async {
		let target = await saver.leaseTarget
		guard let leaseURL, !DocumentOpening.sameFile(leaseURL, Lease.url(for: target.document)) else { return }
		writeLease(at: target.document, budgetID: target.budgetID)
	}

	private func beat() async {
		while !Task.isCancelled {
			try? await clock.sleep(clock.now().addingTimeInterval(Lease.heartbeatInterval))
			guard !Task.isCancelled else { return }
			let target = await saver.leaseTarget
			writeLease(at: target.document, budgetID: target.budgetID)
			// A rename that settled while the beat waited on the saver moved the lease before this write.
			await moveLease()
		}
	}

	private func writeLease(at document: URL, budgetID: String) {
		let url = Lease.url(for: document)
		if let leaseURL, !DocumentOpening.sameFile(leaseURL, url) { removeLease() }
		// Whole seconds, as the file keeps them, so this window knows its own lease when it reads it back.
		let now = Date(timeIntervalSince1970: clock.now().timeIntervalSince1970.rounded(.down))
		var lease = lease ?? Lease(device: device, deviceID: deviceID, budgetID: budgetID, since: now, heartbeat: now)
		lease.heartbeat = now
		lease.budgetID = budgetID
		guard let data = try? Lease.encoder.encode(lease), (try? files.write(data, to: url)) != nil else { return }
		self.lease = lease
		leaseURL = url
	}

	/// Only this window's own lease: another Mac's, written after an
	/// Open Anyway, is left for that Mac to remove.
	private func removeLease() {
		guard let leaseURL, let lease else { return }
		if let data = files.contents(of: leaseURL), let found = try? Lease.decoder.decode(Lease.self, from: data),
			found.deviceID == lease.deviceID, found.since == lease.since {
			files.remove(leaseURL)
		}
		self.leaseURL = nil
	}
}
