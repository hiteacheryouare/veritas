import Foundation
import VeritasCore

final class CoreBudgetSession: BudgetSession, DocumentWorkingCopy {
	private let session: Session
	private let listener = ChangeRelay()
	private let notices = ChangeRelay()
	private let link = Locked<DocumentLink?>(nil)
	private let saves = Locked<(@Sendable () -> Void)?>(nil)
	/// The `.veritas` file, whether or not this session may save to it.
	let documentURL = Locked<URL?>(nil)
	/// A working copy made only to look at a file, removed once it closes.
	private let scratch: URL?
	/// The working copy this session has open, so a read-only window counts
	/// as open too and can record its backups in the binding.
	private let workingCopy = Locked<(store: BindingStore, id: String)?>(nil)
	/// What Actual changed, read as the import finished: a budget that opens
	/// read-only is opened again before anyone can ask.
	let importedEdits = Locked<[ActualEdit]>([])
	private let stoppedAsItClosed = Locked(false)
	/// Refuses commands once the window starts closing.
	let gate = CommandGate()
	/// Tests only: runs as the window closes, once the core let its lock go.
	let afterCoreCloses = Locked<(@Sendable () async -> Void)?>(nil)
	#if DEBUG
	/// Tests only: runs once a backup is written, before it's remembered.
	let beforeRememberingBackup = Locked<(@Sendable () async -> Void)?>(nil)
	#endif

	init(_ session: Session, scratch: URL? = nil, workingCopy: (store: BindingStore, id: String)? = nil) {
		self.session = session
		self.scratch = scratch
		if let workingCopy {
			let notices = notices
			workingCopy.store.enter(id: workingCopy.id, window: ObjectIdentifier(self)) { notices.refresh() }
			self.workingCopy.set(workingCopy)
		}
	}

	/// Binds this session to its `.veritas` file: every commit from here on
	/// is saved to it on the autosave schedule.
	func attach(_ saver: DocumentSaver, clock: SaveClock = .system, folders: DocumentFolders) async throws {
		let notices = Locked<DocumentNotice?>(await saver.notice)
		let noticed = self.notices
		let saves = saves
		let autosave = Autosave(saver: saver, clock: clock) { outcome, notice in
			notices.set(notice)
			noticed.refresh()
			if case .saved = outcome { saves.value?() }
		}
		let relay = ChangeRelay()
		relay.set { autosave.noteCommit() }
		let session = session
		_ = try await Core.run { try session.subscribe(listener: relay) }
		let reload = Locked(false)
		let watch = DocumentWatch(
			saver: saver, autosave: autosave, files: folders.files, watching: folders.watching, clock: folders.leaseClock, device: folders.device,
			deviceID: folders.deviceID
		) { [weak self] finding in
			if finding == .reload { reload.set(true) }
			Task {
				await self?.refreshDocumentState()
				noticed.refresh()
			}
		}
		link.set(DocumentLink(saver: saver, autosave: autosave, notice: notices, watch: watch, folders: folders, reload: reload))
		if let open = workingCopy.value { open.store.enterWriter(id: open.id, saver) }
	}

	/// Starts the lease and the folder watch, when Veritas has the folder grant.
	func startWatchingFolder() async {
		guard let link = link.value, let folder = link.folders.grantedFolder(await link.saver.documentURL) else { return }
		await link.watch.start(folder: folder)
	}

	/// The notice and the conflict cards, read again from the saver. The
	/// cards read the other version's file, so they are built once per stop:
	/// a stop is never replaced, only lifted, and the lift clears them.
	func refreshDocumentState() async {
		guard let link = link.value else { return }
		link.notice.set(await link.saver.notice)
		guard await link.saver.isStopped else {
			link.conflict.set(nil)
			return
		}
		guard link.conflict.value == nil else { return }
		link.conflict.set(await conflict(of: link))
	}

	/// iCloud's own conflict versions are asked about with or without the
	/// folder grant (D85 section 4), but only count as an extra signal.
	func checkCloudVersions() async {
		guard let link = link.value, !(await link.saver.isStopped) else { return }
		let binding = await link.saver.binding
		let here = await link.saver.documentURL
		let reader = ConflictReader(files: link.folders.files)
		guard await Blocking.run({ reader.cloudVersion(of: here, binding: binding) }) != nil else { return }
		await link.saver.keep(.cloudConflict)
	}

	/// Where the other version is, for the stop the saver keeps.
	func conflictSource(of link: DocumentLink) async -> ConflictSource? {
		let files = link.folders.files
		let here = await link.saver.locate()
		switch await link.saver.binding.stopped {
		case .changedOnDisk?:
			return .bookmarked(here)
		case .diverged(let copy, let bookmark)?:
			return .file(bookmark.flatMap { try? files.resolve($0).url } ?? URL(filePath: copy))
		case .cloudConflict?:
			let binding = await link.saver.binding
			let reader = ConflictReader(files: files)
			return await Blocking.run { reader.cloudVersion(of: here, binding: binding) }.map(ConflictSource.cloudVersion)
		case nil:
			return nil
		}
	}

	private func conflict(of link: DocumentLink) async -> DocumentConflict? {
		let here = await link.saver.locate()
		let name = DocumentNames.name(of: here)
		let other: ConflictVersion
		var otherGenerations: [String] = []
		let reader = ConflictReader(files: link.folders.files)
		if let source = await conflictSource(of: link), let read = await Blocking.run({ reader.read(source) }) {
			other = ConflictVersion(
				side: .other, device: read.header.savedBy ?? "Another Mac", fileName: source.url.lastPathComponent,
				savedAt: CoreTime.date(read.header.savedAt), transactions: read.transactions
			)
			otherGenerations = read.header.lineage
		} else {
			let copy = await link.saver.binding.stopped?.copyPath.map { URL(filePath: $0).lastPathComponent }
			other = ConflictVersion(side: .other, device: "Another Mac", fileName: copy ?? here.lastPathComponent, savedAt: nil, transactions: nil)
		}
		let header = try? await documentHeader()
		let count = try? await transactionCount()
		let thisMac = ConflictVersion(
			side: .thisMac, device: link.folders.device, fileName: nil, savedAt: CoreTime.date(header?.savedAt), transactions: count
		)
		let folder = here.deletingLastPathComponent()
		return DocumentConflict(
			name: name, thisMac: thisMac, other: other, folder: folder,
			setAsideName: link.folders.setAsideName(for: name, in: folder),
			watchesFolder: link.folders.grantedFolder(here) != nil,
			generations: await link.saver.binding.lineage, otherGenerations: otherGenerations
		)
	}

	func transactionCount() async throws -> UInt64 {
		let session = session
		return try await Core.run { try session.transactionCount() }
	}

	func renamed(to name: String) async throws {
		try await setBudgetName(name)
	}

	/// The working copy this window has open. `nil` for a look at a file that isn't bound.
	var workingCopyID: String? { workingCopy.value?.id }

	var document: DocumentLink? { link.value }

	func documentHeader() async throws -> DocumentHeader {
		let session = session
		return try await Core.run { try session.documentHeader() }
	}

	func isReadOnly() async throws -> Bool {
		try await readOnlyKind() != nil
	}

	func readOnlyKind() async throws -> ReadOnlyKind? {
		let session = session
		return try await Core.run { try session.state().readOnly }
	}

	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader {
		let session = session
		let path = url.path(percentEncoded: false)
		return try await Core.run { try session.writeDocument(to: path, device: device) }
	}

	func recordSaved(_ header: DocumentHeader) async throws {
		let session = session
		_ = try await Core.run { try session.recordSaved(header: header) }
	}

	func setBudgetName(_ name: String) async throws {
		let session = session
		_ = try await Core.run { try session.setBudgetName(name: name) }
	}

	func mintBudgetID() async throws -> String {
		let session = session
		return try await Core.run { try session.mintBudgetId() }
	}

	func saveDocument() async -> SaveOutcome? {
		await link.value?.autosave.flush()
	}

	func putBackDocument() async throws {
		guard let link = link.value else { return }
		try await link.saver.putBack()
		await link.autosave.carryUnsaved(uncounted: false)
		await retrySave()
	}

	func noticeShown(_ notice: DocumentNotice) async {
		await link.value?.saver.shown(notice)
	}

	func willReload() async {
		await link.value?.saver.repeatWrittenAgain()
	}

	func retrySave() async {
		_ = await link.value?.autosave.saveNow()
		await refreshDocumentState()
	}

	let canExport = true

	func overview() async throws -> BudgetOverview {
		let session = session
		let (state, overview, currencies) = try await gated { (try session.state(), try session.overview(today: WorkspaceModel.today()), try VeritasCore.currencies()) }
		let currency = overview.numberFormat?.currency.flatMap { code in currencies.first { $0.code == code } }
		await refreshDocumentState()
		let link = link.value
		// A second window has no saver of its own, so it follows the file by the binding.
		let bound = link == nil ? workingCopy.value.flatMap { $0.store.binding(id: $0.id)?.documentURL } : nil
		let document = await link?.saver.documentURL ?? bound ?? documentURL.value
		// A conflict replaces a reload held for a sheet: once it's resolved,
		// the file is this Mac's version and nothing is left to reload.
		if let link, link.conflict.value != nil { link.reload.set(false) }
		// An edit since the watch looked is saved, and stops, rather than reloaded over.
		var reloadNeeded = false
		if let link, link.reload.value, link.conflict.value == nil {
			reloadNeeded = await !link.autosave.holdsUnsavedWork()
		}
		var saveState: SaveState?
		if let link, link.notice.value?.needsAnswer == true {
			saveState = SaveState(lastSaved: await link.saver.binding.lastSavedAt, unsavedChanges: await link.autosave.unsavedChanges, canPutBack: await link.saver.canPutBack)
		}
		return BudgetOverview(
			name: await link?.saver.unwrittenName ?? overview.budgetName,
			document: document ?? URL(filePath: state.directory, directoryHint: .isDirectory),
			readOnly: state.readOnly,
			documentNotice: link?.notice.value,
			saveState: saveState,
			conflict: link?.conflict.value,
			reloadNeeded: reloadNeeded,
			canUndo: state.canUndo,
			canRedo: state.canRedo,
			undoName: state.undoName,
			redoName: state.redoName,
			isChecking: state.checking,
			accountGroups: overview.groups.filter { !$0.accounts.isEmpty }.map { group in
				SidebarGroup(name: group.group.title, accounts: group.accounts.map { account in
					SidebarAccount(id: account.id, name: account.name, balance: account.balance, isInactive: account.closed || account.deleted)
				}, isLiability: group.group == .credit || group.group == .loans, isLoans: group.group == .loans)
			},
			format: overview.numberFormat.map { MoneyFormat($0, currency: currency) },
			currencyCode: currency.flatMap { $0.code.isEmpty ? nil : $0.code },
			numberStyle: overview.numberFormat?.style ?? .commaDot,
			scheduleProblem: state.scheduleProblem,
			interestProblem: state.interestProblem,
			snapshotProblem: state.snapshotProblem,
			snapshotProblemIsImport: state.snapshotProblemIsImport
		)
	}

	func importPreview(_ request: ImportRequest) async throws -> ImportPreview {
		let session = session
		return try await gatedCancellable { try await session.importPreview(request: request, cancel: $0) }
	}

	func csvMapper(_ request: CsvMapperRequest) async throws -> CsvMapperView {
		let session = session
		return try await gatedCancellable { try await session.csvMapper(request: request, cancel: $0) }
	}

	func csvImportPreview(_ request: CsvImportRequest, choices: [ImportChoice]) async throws -> CsvImportPreview {
		let session = session
		return try await gatedCancellable { try await session.csvImportPreview(request: request, choices: choices, cancel: $0) }
	}

	func csvTransferPairs(_ request: CsvPairsRequest) async throws -> [CsvTransferPair] {
		let session = session
		return try await gatedCancellable { try await session.csvTransferPairs(request: request, cancel: $0) }
	}

	func ynabTransferPairs() async throws -> [CsvTransferPair] {
		let session = session
		return try await gated { try session.ynabTransferPairs() }
	}

	func csvSavedMappings() async throws -> [CsvSavedMapping] {
		let session = session
		return try await gated { try session.csvSavedMappings() }
	}

	func saveCsvMapping(_ request: CsvSaveMappingRequest) async throws {
		let session = session
		_ = try await gated { try session.saveCsvMapping(request: request) }
	}

	func deleteCsvMapping(id: String) async throws {
		let session = session
		_ = try await gated { try session.deleteCsvMapping(id: id) }
	}

	func csvMappingsUnreadable() async throws -> Bool {
		let session = session
		return try await gated { try session.csvMappingsUnreadable() }
	}

	func discardUnreadableCsvMappings() async throws {
		let session = session
		_ = try await gated { try session.discardUnreadableCsvMappings() }
	}

	func exportJson() async throws -> ExportedFile {
		let session = session
		return try await gatedCancellable(waitsOnClose: true) { try await session.exportJson(cancel: $0) }
	}

	func exportCsv(today: String) async throws -> ExportedFile {
		let session = session
		return try await gatedCancellable(waitsOnClose: true) { try await session.exportCsv(today: today, cancel: $0) }
	}

	func exportYnabCsv(today: String) async throws -> ExportedFile {
		let session = session
		return try await gatedCancellable(waitsOnClose: true) { try await session.exportYnabCsv(today: today, cancel: $0) }
	}

	func exportOfx(now: Int64) async throws -> ExportedFile {
		let session = session
		let today = WorkspaceModel.today(Date(timeIntervalSince1970: TimeInterval(now)))
		return try await gatedCancellable(waitsOnClose: true) { try await session.exportOfx(now: now, today: today, cancel: $0) }
	}

	func undo() async throws { _ = try await undoStep() }
	func redo() async throws { _ = try await redoStep() }

	func undoStep() async throws -> String? {
		let session = session
		return try await gated { try session.undo().name }
	}

	func redoStep() async throws -> String? {
		let session = session
		return try await gated { try session.redo().name }
	}

	func maintain() async throws { _ = try await maintainAddingInterest() }

	func maintainAddingInterest() async throws -> InterestAdded? {
		let session = session
		let today = WorkspaceModel.today()
		return try await gated { try session.maintain(today: today).interestAdded }
	}

	func accountInterest(_ accountID: String, today: String) async throws -> AccountInterest {
		let session = session
		return try await gated { try session.accountInterest(accountId: accountID, today: today) }
	}

	func interestOverview(today: String) async throws -> InterestOverview {
		let session = session
		return try await gated { try session.interestOverview(today: today) }
	}

	func interestRates(_ accountID: String) async throws -> InterestRates {
		let session = session
		return try await gated { try session.interestRates(accountId: accountID) }
	}

	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm {
		let session = session
		return try await gated { try session.loanDetails(accountId: accountID, today: today) }
	}

	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview {
		let session = session
		return try await gated { try session.loanDetailsPreview(accountId: accountID, details: details, today: today) }
	}

	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges? {
		let session = session
		return try await gated { try session.interestChanges(command: command, today: today) }
	}

	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd? {
		let session = session
		return try await gated { try session.interestToAdd(command: command, today: today) }
	}

	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap? {
		let session = session
		return try await gated { try session.loanStretchOverlap(accountId: accountID, old: old, stretch: stretch, today: today) }
	}

	func interestCountedElsewhere(_ draft: TransactionDraft, editing id: String?) async throws -> InterestCountedElsewhere? {
		let session = session
		return try await gated { try session.interestCountedElsewhere(draft: draft, editingId: id) }
	}

	func canFindInterestRate(_ accountID: String, today: String) async throws -> Bool {
		let session = session
		return try await gated { try session.canFindInterestRate(accountId: accountID, today: today) }
	}

	func interestAskDate(_ accountID: String, from: String, today: String) async throws -> String {
		let session = session
		return try await gated { try session.interestAskDate(accountId: accountID, from: from, today: today) }
	}

	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer {
		let session = session
		return try await gated { try session.findInterestRate(accountId: accountID, reading: reading, today: today) }
	}

	func lostLoanInterest() async throws -> UInt32 {
		let session = session
		return try await gated { try session.lostLoanInterest() }
	}

	var actualEdits: [ActualEdit] { importedEdits.value }

	func actualExportReview(hasStatementPages: Bool) async throws -> ActualExportReview {
		let session = session
		return try await gated { try session.actualExportReview(hasStatementPages: hasStatementPages) }
	}

	func packetsAndPins() async throws -> PacketsAndPins {
		let session = session
		return try await gated { PacketsAndPins(packets: try session.statementPackets(), pins: try session.pins()) }
	}

	/// In the sandbox the core writes only in the app's own folders (contract v2), so
	/// the zip is made in the temporary directory, then moved onto the file the user chose.
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] {
		await link.value?.autosave.flush()
		let files = FileManager.default
		let staging = files.temporaryDirectory.appending(path: "export-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? files.removeItem(at: staging) }
		let staged = staging.appending(path: destination.lastPathComponent)
		do {
			try files.createDirectory(at: staging, withIntermediateDirectories: true)
		} catch {
			throw FfiError.Io(message: "We couldn't start the export, so no file was saved. If your Mac's drive is full, free up some space and export again.")
		}
		let session = session
		let findings = try await gatedCancellable(waitsOnClose: true) { try await session.exportActualZip(to: staged.path(percentEncoded: false), options: options, cancel: $0) }
		do {
			try Self.place(staged, at: destination)
		} catch {
			throw FfiError.Io(message: DocumentWords.exportNotSaved(destination.lastPathComponent))
		}
		return findings
	}

	/// Copies onto the destination's volume first, so the final replace is atomic there.
	private static func place(_ file: URL, at destination: URL) throws {
		let files = FileManager.default
		let nearby = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
		defer { try? files.removeItem(at: nearby) }
		let copy = nearby.appending(path: destination.lastPathComponent)
		try files.copyItem(at: file, to: copy)
		if files.fileExists(atPath: destination.path(percentEncoded: false)) {
			_ = try files.replaceItemAt(destination, withItemAt: copy)
		} else {
			try files.moveItem(at: copy, to: destination)
		}
	}

	func observeNotices(_ noticed: @escaping @Sendable () -> Void) async {
		notices.set(noticed)
	}

	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {
		listener.set(changed)
		let session = session
		let listener = listener
		_ = try await gated { try session.subscribe(listener: listener) }
	}

	var closedInConflict: Bool { stoppedAsItClosed.value }

	func savedGenerations() async -> Set<String> {
		guard let binding = await link.value?.saver.binding else { return [] }
		return Set([binding.pendingGeneration, binding.lastGeneration].compactMap(\.self))
	}

	/// No command runs once closing starts, so the binding is final before
	/// the core lets the writer lock go: only the lock holder writes it.
	func close() async {
		await gate.close()
		let link = link.value
		if let link {
			await link.watch.stop()
			await link.autosave.flush()
			let unsaved = await link.autosave.closeOut()
			await link.saver.markClosed(cleanly: !unsaved)
			stoppedAsItClosed.set(await link.saver.isStopped)
			// Before the core lets the lock go: a read-only window's backup
			// is written by this saver only while this window holds the lock.
			if let open = workingCopy.value { open.store.leaveWriter(id: open.id, link.saver) }
		}
		let session = session
		_ = try? await Core.run { try session.close() }
		if let open = workingCopy.value {
			workingCopy.set(nil)
			open.store.leave(id: open.id, window: ObjectIdentifier(self))
		}
		await afterCoreCloses.value?()
		await link?.saver.release()
		if let scratch { try? FileManager.default.removeItem(at: scratch) }
	}

	func wallet(today: String) async throws -> WalletPage {
		let session = session
		return try await gated { try session.wallet(today: today) }
	}

	func walletPicture(_ cardID: String) async throws -> Data? {
		let session = session
		return try await gated { try session.walletPicture(cardId: cardID) }
	}

	func cardDetails() async throws -> CardDetails {
		let session = session
		return try await gated { try session.cardDetails() }
	}

	func lockCards() async throws {
		let session = session
		try await gated { try session.lockCards() }
	}

	func cardDetail(_ cardID: String, field: CardDetailField) async throws -> String {
		let session = session
		return try await gated { try session.cardDetail(cardId: cardID, field: field) }
	}

	func eraseCardDetails() async throws -> Change {
		let session = session
		return try await gated { try session.eraseCardDetails() }
	}

	func perform(_ command: WalletCommand, number: CardDetailEdit, pin: CardDetailEdit, today: String) async throws -> Change {
		let session = session
		return try await gated { try session.performWithDetails(command: command, number: number, pin: pin, today: today) }
	}

	func cardChoices() async throws -> CardChoices {
		let session = session
		return try await gated { try session.cardChoices() }
	}

	func cardLoadSource(cardID: String?, kind: CardKind, envelopeID: String?, amount: Int64, date: String, today: String) async throws -> BudgetPlace? {
		let session = session
		return try await gated {
			try session.cardLoadSource(cardId: cardID, kind: kind, envelopeId: envelopeID, amount: amount, date: date, today: today)
		}
	}

	func cardEnvelopeChange(cardID: String, envelopeID: String?, today: String) async throws -> CardSetAside? {
		let session = session
		return try await gated { try session.cardEnvelopeChange(cardId: cardID, envelopeId: envelopeID, today: today) }
	}

	func cardEffects() async throws -> CardEffects {
		let session = session
		return try await gated { try session.cardEffects() }
	}

	func cardPreview(_ command: WalletCommand, today: String) async throws -> CardPreview {
		let session = session
		return try await gated { try session.cardPreview(command: command, today: today) }
	}

	func cardShortfall(cardID: String, amount: Int64, today: String) async throws -> Int64 {
		let session = session
		return try await gated { try session.cardShortfall(cardId: cardID, amount: amount, today: today) }
	}

	func cardLastPaidFrom(cardID: String) async throws -> String? {
		let session = session
		return try await gated { try session.cardLastPaidFrom(cardId: cardID) }
	}

	func setCardPassword(_ password: CardPassword) async throws -> Change {
		let session = session
		return try await gatedCancellable { try await session.setCardPassword(password: password.text, cancel: $0) }
	}

	func unlockCards(_ password: CardPassword) async throws {
		let session = session
		try await gatedCancellable { try await session.unlockCards(password: password.text, cancel: $0) }
	}

	func changeCardPassword(from old: CardPassword, to new: CardPassword) async throws -> Change {
		let session = session
		return try await gatedCancellable {
			try await session.changeCardPassword(old: old.text, new: new.text, cancel: $0)
		}
	}

	private func gated<T: Sendable>(_ call: @escaping @Sendable () throws -> T) async throws -> T {
		try gate.enter()
		defer { gate.leave() }
		let (session, today, offsets) = (session, WorkspaceModel.today(), TimeZone.current.offsets(through: .now))
		let turn = ReadTurn.current
		return try await Core.run {
			try session.setToday(today: today)
			try session.setTimeZone(offsets: offsets)
			// The lines above are where it waited its turn.
			if turn?.isOvertaken.value == true { throw FfiError.Cancelled }
			return try call()
		}
	}

	/// Long reads that closing the window cancels rather than waits for.
	/// An export the person asked for still finishes: `waitsOnClose`.
	func gatedCancellable<T>(waitsOnClose: Bool = false, _ work: (CancelToken) async throws -> T) async throws -> T {
		let token = CancelToken()
		try gate.enter(cancelling: waitsOnClose ? nil : token)
		defer { gate.leave(cancelling: waitsOnClose ? nil : token) }
		return try await Core.cancellable(token: token, work)
	}

	func backupStatus() async throws -> BackupStatus {
		let session = session
		let state = try await gated { try session.state() }
		return BackupStatus(
			folder: state.backupFolder.map { URL(filePath: $0, directoryHint: .isDirectory) },
			lastAt: CoreTime.date(state.lastBackup?.at),
			lastFile: state.lastBackup?.file,
			lastProblem: state.lastBackup?.problem,
			lastNote: state.lastBackup?.note
		)
	}

	func setBackupFolder(_ folder: URL?) async throws {
		let session = session
		let path = folder?.path(percentEncoded: false)
		try await gated {
			try session.setVolumeReader(reader: VolumeUUIDs())
			try session.setBackupFolder(folder: path)
		}
	}

	func backUpNow(today: String) async throws {
		if scratch != nil { throw DocumentError.io(DocumentWords.backupWhileOpenElsewhere) }
		let session = session
		try gate.enter()
		defer { gate.leave() }
		let info = try await Core.run { try session.backUpNow(today: today, device: DeviceName.current) }
		await remember(info, on: today)
	}

	/// A look at another Mac's open file has no binding to remember its copy
	/// in, so a restored one would look like a conflict: that Mac backs it up.
	func backUpIfDue(today: String, weekly: Bool) async throws -> BackupOutcome {
		if scratch != nil { return .notDue }
		let session = session
		try gate.enter()
		defer { gate.leave() }
		guard let info = try await Core.run({ try session.backUpIfDue(today: today, device: DeviceName.current, weekly: weekly) }) else {
			return .notDue
		}
		await remember(info, on: today)
		return info.document == nil ? .wroteNothing : .backedUp
	}

	func observeSaves(_ saved: @escaping @Sendable () -> Void) async {
		saves.set(saved)
	}

	/// The copy a backup wrote carries a generation this Mac never saved, so
	/// the binding keeps it: restored beside its budget, it's a copy. A
	/// read-only window hands it to the window that has the budget open for
	/// writing, so only that window writes the binding. With no such window,
	/// as for a tracking budget, nothing else writes it, and it's written here.
	private func remember(_ info: BackupInfo, on day: String) async {
		#if DEBUG
		await beforeRememberingBackup.value?()
		#endif
		let generation = info.document == nil ? nil : info.documentGeneration
		guard let folder = info.folder ?? info.document.map({ URL(filePath: $0).deletingLastPathComponent().path(percentEncoded: false) }),
			generation != nil || info.renamedFrom != nil || !info.prunedDocumentDays.isEmpty
		else { return }
		let open = workingCopy.value
		if let saver = link.value?.saver ?? open.flatMap({ $0.store.writer(id: $0.id) }),
			await saver.rememberBackup(generation: generation, day: day, folder: folder, renamedFrom: info.renamedFrom, pruned: info.prunedDocumentDays)
		{
			return
		}
		guard let open else { return }
		open.store.rememberBackup(
			id: open.id, generation: generation, day: day, folder: folder, renamedFrom: info.renamedFrom, pruned: info.prunedDocumentDays
		)
	}

	func integrityFindings() async throws -> [AuditFinding]? {
		let session = session
		return try await gated { try session.auditReport() }
	}

	func snapshots() async throws -> [SnapshotInfo] {
		let session = session
		return try await gated { try session.snapshots() }
	}

	func restoreSnapshot(id: String) async throws {
		let session = session
		_ = try await gated { try session.restoreSnapshot(id: id) }
	}

	func retention() async throws -> Retention {
		let session = session
		return try await gated { try session.retention() }
	}

	func refreshBudgetRange(today: String) async throws {
		let session = session
		try await gated { try session.refreshBudgetRange(today: today) }
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		let session = session
		return try await gated { try session.budgetMonth(month: month, today: today) }
	}

	func budgetMonths(from first: Month, count: Int, today: String) async throws -> [BudgetMonth] {
		let session = session
		let count = UInt32(clamping: count)
		return try await gated { try session.budgetMonths(first: first, count: count, today: today) }
	}

	func toBudgetActions(_ month: Month, today: String) async throws -> ToBudgetActions {
		let session = session
		return try await gated { try session.toBudgetActions(month: month, today: today) }
	}

	func holdPreview(_ month: Month, amount: Int64, today: String) async throws -> HoldPreview? {
		let session = session
		return try await gated { try session.holdPreview(month: month, amount: amount, today: today) }
	}

	func withholdingOffer(transactionID: String, today: String) async throws -> WithholdingOffer? {
		let session = session
		return try await gated { try session.withholdingOffer(transactionId: transactionID, today: today) }
	}

	func goals(today: String) async throws -> GoalList {
		let session = session
		return try await gated { try session.goals(today: today) }
	}

	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview {
		let session = session
		return try await gated { try session.closePreview(categoryId: categoryID, rows: rows, moveLaterTo: moveLaterTo, today: today) }
	}

	func coverPreview(_ categoryID: String, month: Month, rows: [SplitDraft], today: String) async throws -> CoverPreview {
		let session = session
		return try await gated { try session.coverPreview(categoryId: categoryID, month: month, rows: rows, today: today) }
	}

	func archivedBalances(today: String) async throws -> [ArchivedBalance] {
		let session = session
		return try await gated { try session.archivedBalances(today: today) }
	}

	func categoryHistory(_ categoryID: String) async throws -> CategoryHistory {
		let session = session
		return try await gated { try session.categoryHistory(categoryId: categoryID) }
	}

	func netProfit(first: Month, last: Month) async throws -> NetProfitReport {
		let session = session
		return try await gatedCancellable { try await session.netProfit(first: first, last: last, cancel: $0) }
	}

	func netWorth(first: Month, last: Month) async throws -> [NetWorthMonth] {
		let session = session
		return try await gatedCancellable { try await session.netWorth(first: first, last: last, cancel: $0) }
	}

	func cashFlow(first: Month, last: Month) async throws -> [CashFlowColumn] {
		let session = session
		return try await gatedCancellable { try await session.cashFlow(first: first, last: last, cancel: $0) }
	}

	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn {
		let session = session
		return try await gatedCancellable { try await session.cashFlowStatement(first: first, last: last, cancel: $0) }
	}

	func sankey(first: String, last: String) async throws -> SankeyReport {
		let session = session
		return try await gatedCancellable { try await session.sankey(first: first, last: last, cancel: $0) }
	}

	func reportTransactions(_ drill: ReportDrill) async throws -> [ReportTransaction] {
		let session = session
		return try await gatedCancellable { try await session.reportTransactions(drill: drill, cancel: $0) }
	}

	func customReports() async throws -> [CustomReportItem] {
		let session = session
		return try await gated { try session.customReports() }
	}

	func customReport(_ id: String, today: String) async throws -> CustomReportView {
		let session = session
		return try await gatedCancellable { try await session.customReport(id: id, today: today, cancel: $0) }
	}

	func previewCustomReport(_ settings: CustomReportSettings, today: String) async throws -> CustomReportView {
		let session = session
		return try await gatedCancellable { try await session.previewCustomReport(settings: settings, today: today, cancel: $0) }
	}

	func dashboards(today: String, fiscalYearStart: Int) async throws -> [DashboardPage] {
		let session = session
		return try await gatedCancellable { try await session.dashboards(today: today, fiscalYearStart: UInt32(fiscalYearStart), cancel: $0) }
	}

	func widgetPreview(_ id: String?, kind: WidgetKind, config: WidgetConfig?, today: String) async throws -> DashboardCard {
		let session = session
		let fiscalYearStart = UInt32(DatePreferences.fiscalYearStart)
		return DashboardCard(try await gatedCancellable {
			try await session.widgetPreview(widgetId: id, kind: kind.rawValue, config: config, today: today, fiscalYearStart: fiscalYearStart, cancel: $0)
		})
	}

	func cardDates(_ period: CardPeriod, today: String) async throws -> CardDates {
		let session = session
		let fiscalYearStart = UInt32(DatePreferences.fiscalYearStart)
		return try await gatedCancellable { try await session.cardDates(period: period, today: today, fiscalYearStart: fiscalYearStart, cancel: $0) }
	}

	func envelopeSorting(_ categoryID: String) async throws -> EnvelopeSorting {
		let session = session
		return try await gatedCancellable { try await session.envelopeSorting(categoryId: categoryID, cancel: $0) }
	}

	func accountTotals(today: String) async throws -> AccountTotals {
		let session = session
		return try await gatedCancellable { try await session.accountTotals(today: today, cancel: $0) }
	}

	func accounts() async throws -> AccountList {
		let session = session
		return try await gated { try session.accounts() }
	}

	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) async throws -> RegisterPage {
		let session = session
		return try await gated { try session.register(scope: scope, filter: filter, sort: sort, offset: offset, limit: limit) }
	}

	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) async throws -> RegisterTotals {
		let session = session
		return try await gated { try session.registerTotals(scope: scope, filter: filter) }
	}

	func registerRow(_ id: String) async throws -> RegisterRow {
		let session = session
		return try await gated { try session.registerRow(transactionId: id) }
	}

	func canMakeTransfer(_ ids: [String]) async throws -> Bool {
		let session = session
		return try await gated { try session.canMakeTransfer(transactionIds: ids) }
	}

	func payees() async throws -> [PayeeDetail] {
		let session = session
		return try await gated { try session.payees() }
	}

	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? {
		let session = session
		return try await gated { try session.payeeMemory(payeeId: payeeID) }
	}

	func reconciliation(_ accountID: String, statementBalance: Int64) async throws -> Reconciliation {
		let session = session
		return try await gated { try session.reconciliation(accountId: accountID, statementBalance: statementBalance) }
	}

	/// Contract v9: Move money, category kinds and loans.
	let canPlanTransfers = true

	func transferPreview(from: String, to: String, amount: Int64) async throws -> TransferPreview {
		let session = session
		return try await gated { try session.transferPreview(fromAccountId: from, toAccountId: to, amount: amount) }
	}

	func kindTarget(_ kind: CategoryKind) async throws -> KindTarget {
		let session = session
		return try await gated { try session.kindTarget(kind: kind) }
	}

	func kindCategoryPlan(_ kind: CategoryKind) async throws -> KindCategoryPlan {
		let session = session
		return try await gated { try session.kindCategoryPlan(kind: kind) }
	}

	func kindChangePreview(_ categoryID: String, kind: CategoryKind) async throws -> UInt64 {
		let session = session
		return try await gated { try session.kindChangePreview(categoryId: categoryID, kind: kind) }
	}

	func setCategoryKind(_ categoryID: String, kind: CategoryKind) async throws {
		try await perform(.setCategoryKind(categoryId: categoryID, kind: kind))
	}

	func createKindCategory(kind: CategoryKind, name: String, unhideGroup: Bool) async throws -> String {
		try await created(.category, by: .createKindCategory(kind: kind, name: name, unhideGroup: unhideGroup))
	}

	func loanTerms(_ accountID: String) async throws -> LoanTerms? {
		let session = session
		return try await gated { try session.loanTerms(accountId: accountID) }
	}

	func setLoanTerms(_ accountID: String, _ terms: LoanTerms) async throws {
		try await perform(.setLoanTerms(accountId: accountID, terms: terms))
	}

	func loanPaymentDefaults(_ loanAccountID: String, today: String) async throws -> LoanPaymentDefaults {
		let session = session
		return try await gated { try session.loanPaymentDefaults(loanAccountId: loanAccountID, today: today) }
	}

	func loanPaymentPreview(_ payment: LoanPaymentDraft) async throws -> LoanPaymentPreview {
		let session = session
		return try await gated { try session.loanPaymentPreview(payment: payment) }
	}

	func transferQuestion(from: String, to: String, categoryID: String?, isTransfer: Bool) async throws -> TransferQuestion? {
		let session = session
		return try await gated { try session.transferQuestion(fromAccountId: from, toAccountId: to, categoryId: categoryID, isTransfer: isTransfer) }
	}

	func linkingQuestion(_ transactionIDs: [String]) async throws -> TransferQuestion? {
		let session = session
		return try await gated { try session.linkingQuestion(transactionIds: transactionIDs) }
	}

	func billPaymentPreview(_ payment: BillPayment, today: String) async throws -> BillPaymentPreview {
		let session = session
		return try await gated { try session.billPaymentPreview(payment: payment, today: today) }
	}

	func recordLoanPayment(_ payment: LoanPaymentDraft) async throws -> InterestEffect? {
		try await performAddingInterest(.recordLoanPayment(payment: payment))
	}

	func evaluateRate(_ text: String, style: NumberStyle) async throws -> Int64 {
		try await gated { try VeritasCore.evaluateRate(text: text, style: style) }
	}

	func balanceHistory(_ accountID: String, from: String, to: String) async throws -> BalanceHistory {
		let session = session
		return try await gated { try session.balanceHistory(accountId: accountID, from: from, to: to) }
	}

	func registerBalanceHistory(_ scope: RegisterScope, from: String, to: String) async throws -> BalanceHistory {
		let session = session
		return try await gated { try session.registerBalanceHistory(scope: scope, from: from, to: to) }
	}

	func registerFirstDate(_ scope: RegisterScope, today: String) async throws -> String? {
		let session = session
		return try await gated { try session.registerFirstDate(scope: scope, today: today) }
	}

	func assetValues(_ accountID: String) async throws -> [AssetValue] {
		let session = session
		return try await gated { try session.assetValues(accountId: accountID) }
	}

	func assetValueStatus(_ accountID: String, today: String) async throws -> AssetValueStatus {
		let session = session
		return try await gated { try session.assetValueStatus(accountId: accountID, today: today) }
	}

	func valueBelowZero(_ transactionID: String) async throws -> [ValueBelowZero] {
		let session = session
		return try await gated { try session.valueBelowZero(transactionId: transactionID) }
	}

	func valueBelowZeroForImport(_ command: Command) async throws -> [ValueBelowZero] {
		let session = session
		return try await gated { try session.valueBelowZeroForImport(command: command) }
	}

	func overdueAssetValues(today: String) async throws -> [AssetValueStatus] {
		let session = session
		return try await gated { try session.overdueAssetValues(today: today) }
	}

	func assetValuePreview(_ accountID: String, date: String, value: Int64, editing: String?, today: String) async throws -> AssetValuePreview {
		let session = session
		return try await gated {
			try session.assetValuePreview(accountId: accountID, dateText: date, value: value, editingValueId: editing, today: today)
		}
	}

	func assetValueDeletePreview(_ valueID: String, today: String) async throws -> AssetValueDelete {
		let session = session
		return try await gated { try session.assetValueDeletePreview(valueId: valueID, today: today) }
	}

	func assetStatementValue(_ accountID: String, file: Data, today: String) async throws -> AssetStatementValue {
		let session = session
		return try await gated { try session.assetStatementValue(accountId: accountID, file: file, today: today) }
	}

	func assetValueNotes(today: String) async throws -> AssetValueNotes {
		let session = session
		return try await gated { try session.assetValueNotes(today: today) }
	}

	func tags() async throws -> [TagSummary] {
		let session = session
		return try await gated { try session.tags() }
	}

	func tagList(search: String, withHidden: Bool) async throws -> TagList {
		let session = session
		return try await gated { try session.tagList(search: search, withHidden: withHidden) }
	}

	func suggestTags(text: String, cursor: UInt32) async throws -> TagCompletion? {
		let session = session
		return try await gated { try session.suggestTags(text: text, cursor: cursor) }
	}

	func createAccount(_ account: NewAccount, loan: LoanTerms?) async throws -> String {
		var account = account
		account.loan = loan
		return try await created(.account, by: .createAccount(account: account))
	}

	/// Contract v7: dashboards, widgets and report filters are editable.
	let canEditDashboards = true

	func dashboardSheets(today: String) async throws -> [DashboardSheet] {
		try await dashboards(today: today, fiscalYearStart: DatePreferences.fiscalYearStart).map(DashboardSheet.init)
	}

	func addWidget(page: String, kind: WidgetKind, x: Int64, y: Int64, width: Int64, height: Int64, config: WidgetConfig) async throws -> String {
		try await created(kind.isOwn ? .reportCard : .widget, by: .addWidget(pageId: page, kind: kind.rawValue, x: x, y: y, width: width, height: height, config: config))
	}

	func removeWidget(_ id: String) async throws { try await perform(.removeWidget(widgetId: id)) }
	func setWidgetConfig(_ id: String, _ config: WidgetConfig) async throws { try await perform(.setWidgetConfig(widgetId: id, config: config)) }
	func moveWidget(_ id: String, toPage page: String) async throws { try await perform(.moveWidgetToPage(widgetId: id, pageId: page)) }

	func duplicateWidget(_ id: String) async throws -> String {
		let session = session
		let change = try await gated { try session.perform(command: .duplicateWidget(widgetId: id)) }
		guard let copy = change.entities.first(where: { ($0.kind == .reportCard || $0.kind == .widget) && $0.id != id })?.id else {
			throw FfiError.Invalid(message: "The core saved it but didn't name it. Reopen the budget to see it.")
		}
		return copy
	}
	func monteCarloRun(_ widgetID: String, percentile: Double) async throws -> MonteCarloRun {
		let session = session
		return try await gatedCancellable { try await session.monteCarloRun(widgetId: widgetID, percentile: percentile, cancel: $0) }
	}
	func monteCarloRunAt(_ widgetID: String, simulationIndex: UInt32) async throws -> MonteCarloRun {
		let session = session
		return try await gatedCancellable { try await session.monteCarloRunAt(widgetId: widgetID, simulationIndex: simulationIndex, cancel: $0) }
	}
	func monteCarloReport(_ widgetID: String) async throws -> MonteCarloReport {
		let session = session
		return try await gatedCancellable { try await session.monteCarloReport(widgetId: widgetID, cancel: $0) }
	}
	func createDashboard(named name: String) async throws -> String { try await created(.dashboardPage, by: .createDashboard(name: name)) }
	func renameDashboard(_ id: String, to name: String) async throws { try await perform(.renameDashboard(pageId: id, name: name)) }
	func moveDashboard(_ id: String, before: String?) async throws { try await perform(.moveDashboard(pageId: id, beforePageId: before)) }
	func deleteDashboard(_ id: String) async throws { try await perform(.deleteDashboard(pageId: id)) }
	func createReport(_ draft: ReportDraft) async throws -> String { try await created(.customReport, by: .createCustomReport(settings: draft.settings)) }

	func reportDraft(_ id: String) async throws -> ReportDraft {
		ReportDraft(settings: try await customReport(id, today: WorkspaceModel.today()).settings)
	}

	func previewReport(_ draft: ReportDraft, today: String) async throws -> CustomReportView {
		try await previewCustomReport(draft.settings, today: today)
	}

	func saveReport(_ draft: ReportDraft) async throws {
		try await perform(.saveCustomReport(settings: draft.settings))
	}

	func bills(today: String) async throws -> [BillSummary] {
		let session = session
		return try await gated { try session.bills(today: today) }
	}

	func budgetAge(today: String) async throws -> UInt32? {
		let session = session
		return try await gated { try session.budgetAge(today: today) }
	}

	func bill(_ id: String, today: String) async throws -> BillDetail {
		let session = session
		return try await gated { try session.bill(billId: id, today: today) }
	}

	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill] {
		let session = session
		return try await gated { try session.upcoming(days: days, today: today) }
	}

	func billsOverview(today: String) async throws -> BillsOverview {
		let session = session
		return try await gated { try session.billsOverview(today: today) }
	}

	func automationsOverview(today: String) async throws -> AutomationsOverview {
		let session = session
		return try await gated { try session.automationsOverview(today: today) }
	}

	func billsCalendar(_ month: Month, today: String) async throws -> BillsCalendar {
		let session = session
		return try await gated { try session.billsCalendar(month: month, today: today) }
	}

	func billPictures() async throws -> [BillPicture] {
		let session = session
		return try await gated { try session.billPictures() }
	}

	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm {
		let session = session
		return try await gated { try session.billForm(billId: billID, bill: bill, today: today) }
	}

	func rules() async throws -> [RuleSentence] {
		let session = session
		return try await gated { try session.rules() }
	}

	func rulePreview(_ source: RuleSource) async throws -> [RuleMatch] {
		let session = session
		return try await gatedCancellable { try await session.rulePreview(source: source, cancel: $0) }
	}

	func statementEntity() async throws -> StatementEntity {
		let session = session
		return try await gated { try session.statementEntity() }
	}

	func incomeStatement(first: String, last: String) async throws -> IncomeStatement {
		let session = session
		return try await gatedCancellable { try await session.incomeStatement(first: first, last: last, cancel: $0) }
	}

	func wrapped(year: Int32, today: String) async throws -> WrappedReport {
		let session = session
		return try await gatedCancellable { try await session.wrapped(year: year, today: today, cancel: $0) }
	}

	func wrappedYears(today: String) async throws -> [Int32] {
		let session = session
		return try await gatedCancellable { try await session.wrappedYears(today: today, cancel: $0) }
	}

	func balanceSheet(asOf: String) async throws -> BalanceSheet {
		let session = session
		return try await gatedCancellable { try await session.balanceSheet(asOf: asOf, cancel: $0) }
	}

	func ownersEquity(first: String, last: String) async throws -> OwnersEquity {
		let session = session
		return try await gatedCancellable { try await session.ownersEquity(first: first, last: last, cancel: $0) }
	}

	func taxSetup() async throws -> TaxSetup {
		let session = session
		return try await gated { try session.taxSetup() }
	}

	func taxSummary(year: Int32) async throws -> TaxSummary {
		let session = session
		return try await gatedCancellable { try await session.taxSummary(year: year, cancel: $0) }
	}

	func forecast(today: String, scenarioIDs: [String]) async throws -> Forecast {
		let session = session
		return try await gatedCancellable { try await session.forecast(today: today, scenarioIds: scenarioIDs, cancel: $0) }
	}

	func scenarios(today: String) async throws -> [ScenarioSummary] {
		let session = session
		return try await gated { try session.scenarios(today: today) }
	}

	func createScenario(named name: String, firstEvent: ScenarioChange?, today: String) async throws -> String {
		try await created(.scenario, by: .createScenario(name: name, firstEvent: firstEvent, today: today))
	}

	/// Runs a command that makes one row and returns that row's id.
	private func created(_ kind: EntityKind, by command: Command) async throws -> String {
		let session = session
		let change = try await gated { try session.perform(command: command) }
		guard let id = change.entities.first(where: { $0.kind == kind })?.id else {
			throw FfiError.Invalid(message: "The core saved it but didn't name it. Reopen the budget to see it.")
		}
		return id
	}

	func perform(_ command: Command) async throws { _ = try await performAddingInterest(command) }

	func performAddingInterest(_ command: Command) async throws -> InterestEffect? {
		let session = session
		let change = switch command {
		case .importTransactions, .importCsv: try await importing(command)
		default: try await gated { try session.perform(command: command) }
		}
		return change.interestAdded.map(InterestEffect.added) ?? change.unpaidMovedTo.map(InterestEffect.movedUnpaid) ?? change.interestChanged.map(InterestEffect.changed)
	}

	private func importing(_ command: Command) async throws -> Change {
		let session = session
		try await gated {}
		let change = try await gatedCancellable(waitsOnClose: true) { try await session.performImport(command: command, cancel: $0) }
		CoreProgress.current?.finish()
		return change
	}

	func migrationAccounts(today: String, pending: [PendingAccountType]) async throws -> [MigrationAccount] {
		let session = session
		return try await gated { try session.migrationAccounts(today: today, pending: pending) }
	}

	func accountType(_ accountID: String, today: String) async throws -> AccountTypeInfo {
		let session = session
		return try await gated { try session.accountType(accountId: accountID, today: today) }
	}

	func offBudgetFlipPreview(_ accountID: String, today: String) async throws -> OffBudgetFlipPreview {
		let session = session
		return try await gated { try session.offBudgetFlipPreview(accountId: accountID, today: today) }
	}

	func goalOffer(categoryID: String, today: String) async throws -> GoalOffer {
		let session = session
		return try await gated { try session.goalOffer(categoryId: categoryID, today: today) }
	}

	func turnIntoGoal(_ request: GoalRequest) async throws {
		let session = session
		_ = try await gated { try session.turnIntoGoal(request: request) }
	}

	func envelopeOffer(goalID: String, today: String) async throws -> EnvelopeOffer {
		let session = session
		return try await gated { try session.envelopeOffer(goalId: goalID, today: today) }
	}

	func turnIntoEnvelope(goalID: String, groupID: String?, today: String) async throws -> MigrationRevert {
		let session = session
		return try await gated { try session.turnIntoEnvelope(goalId: goalID, groupId: groupID, today: today) }
	}

	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion] {
		let session = session
		return try await gated { try session.migrationSuggestions(today: today, accountTypes: accountTypes) }
	}

	func migrationPreview(_ selection: MigrationSelection, today: String) async throws -> [MigrationSuggestion] {
		let session = session
		return try await gated { try session.migrationPreview(selection: selection, today: today) }
	}

	func applyMigration(_ selection: MigrationSelection, today: String) async throws {
		let session = session
		_ = try await gated { try session.applyMigration(selection: selection, today: today) }
	}

	func revertMigration(key: String, groupID: String?, confirmed: Bool, today: String) async throws -> MigrationRevert {
		let session = session
		return try await gated { try session.revertMigration(key: key, groupId: groupID, confirmed: confirmed, today: today) }
	}

	func appliedMigrations() async throws -> [AppliedMigration] {
		let session = session
		return try await gated { try session.appliedMigrations() }
	}

	func accountIdentities() async throws -> [AccountIdentityView] {
		let session = session
		return try await gated { try session.accountIdentities() }
	}

	func categoryEmojis() async throws -> [CategoryEmojiView] {
		let session = session
		return try await gated { try session.categoryEmojis() }
	}

	func aiSnapshot(_ options: AiSnapshotOptions, today: String, asOf: String) async throws -> AiSnapshotExport {
		let session = session
		return try await gated { try session.aiSnapshot(options: options, today: today, asOf: asOf) }
	}

	func budgetId() async throws -> String? {
		let session = session
		return try await gated { try session.budgetId() }
	}

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {
		let session = session
		try await gated { try session.writeBridgeView(folder: folder.path(percentEncoded: false), options: options, today: today, asOf: asOf) }
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		let session = session
		return try await gated { try session.ingestBridgeInbox(inboxFolder: inbox.path(percentEncoded: false), refusedFolder: refused.path(percentEncoded: false)) }
	}

	func importProposal(text: String, source: ProposalSource) async throws -> ProposalImported {
		let session = session
		return try await gated { try session.importProposal(text: text, source: source) }
	}

	func proposals() async throws -> [ProposalSummary] {
		let session = session
		return try await gated { try session.proposals() }
	}

	func proposalPendingChanges() async throws -> UInt32 {
		let session = session
		return try await gated { try session.proposalPendingChanges() }
	}

	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail {
		let session = session
		return try await gated { try session.proposal(proposalId: id, today: today, picks: picks) }
	}

	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval {
		let session = session
		return try await gated {
			try session.approveProposalChange(proposalId: proposalId, changeId: changeId, picks: picks, fingerprint: fingerprint, applyAnyway: applyAnyway, today: today)
		}
	}

	func rejectProposalChange(proposalId: String, changeId: String) async throws {
		let session = session
		_ = try await gated { try session.rejectProposalChange(proposalId: proposalId, changeId: changeId) }
	}

	func proposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], today: String) async throws -> ProposalGroup? {
		let session = session
		return try await gated { try session.proposalGroup(proposalId: proposalId, month: month, checked: checked, picks: picks, today: today) }
	}

	func approveProposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], fingerprint: String, today: String) async throws -> ProposalGroupApproval {
		let session = session
		return try await gated {
			try session.approveProposalGroup(proposalId: proposalId, month: month, checked: checked, picks: picks, fingerprint: fingerprint, today: today)
		}
	}

	func rejectProposalChanges(proposalId: String, changeIds: [String]) async throws {
		let session = session
		_ = try await gated { try session.rejectProposalChanges(proposalId: proposalId, changeIds: changeIds) }
	}

	func rejectWaitingChanges(proposalId: String) async throws {
		let session = session
		_ = try await gated { try session.rejectWaitingChanges(proposalId: proposalId) }
	}

	func removeProposal(id: String) async throws {
		let session = session
		_ = try await gated { try session.removeProposal(proposalId: id) }
	}

	func migrationOfferDue(today: String) async throws -> Bool {
		let session = session
		return try await gated { try session.migrationOfferDue(today: today) }
	}

	func markMigrationOffered() async throws {
		let session = session
		_ = try await gated { try session.markMigrationOffered() }
	}

	func setMigrationDismissed(_ key: String, dismissed: Bool) async throws {
		let session = session
		_ = try await gated { try session.setMigrationDismissed(key: key, dismissed: dismissed) }
	}

	func dismissOldScaleNotice() async throws {
		let session = session
		_ = try await gated { try session.dismissOldScaleNotice() }
	}

	func setRetention(_ retention: Retention) async throws {
		let session = session
		try await gated { try session.setRetention(retention: retention) }
	}
}

/// The core calls this on whichever thread made the call that changed something.
final class ChangeRelay: ChangeListener, @unchecked Sendable {
	private let lock = NSLock()
	private var handler: (@Sendable () -> Void)?

	func set(_ handler: @escaping @Sendable () -> Void) {
		lock.withLock { self.handler = handler }
	}

	func changed(change: Change) {
		refresh()
	}

	/// The window reads the overview again: a save's outcome changes the notice.
	func refresh() {
		lock.withLock { handler }?()
	}
}

/// A session's `.veritas` file, its saves and what the window says about them.
final class DocumentLink: Sendable {
	let saver: DocumentSaver
	let autosave: Autosave
	let notice: Locked<DocumentNotice?>
	let watch: DocumentWatch
	let folders: DocumentFolders
	let conflict = Locked<DocumentConflict?>(nil)
	/// The file moved on and the working copy had nothing unsaved.
	let reload: Locked<Bool>

	init(
		saver: DocumentSaver, autosave: Autosave, notice: Locked<DocumentNotice?>, watch: DocumentWatch,
		folders: DocumentFolders, reload: Locked<Bool>
	) {
		self.saver = saver
		self.autosave = autosave
		self.notice = notice
		self.watch = watch
		self.folders = folders
		self.reload = reload
	}
}

/// What a document's watch and conflict cards need from the library.
struct DocumentFolders: Sendable {
	let files: any DocumentFiles
	let watching: any FolderWatching
	let leaseClock: LeaseClock
	let device: String
	let deviceID: String
	let grants: FolderGrants

	/// The document's folder as its grant resolves, `nil` without one.
	func grantedFolder(_ document: URL) -> URL? {
		grants.resolve(document.deletingLastPathComponent(), files: files)
	}

	/// The first `{name} (not kept, {Mon d})` name free in `folder`.
	func setAsideName(for name: String, in folder: URL, on date: Date? = nil) -> String {
		let day = date ?? leaseClock.now()
		var attempt = 1
		while files.exists(folder.appending(path: DocumentWords.setAsideName(name, on: day, attempt: attempt))) {
			attempt += 1
		}
		return DocumentWords.setAsideName(name, on: day, attempt: attempt)
	}
}

/// Counts the commands under way and, once closed, refuses new ones.
final class CommandGate: @unchecked Sendable {
	private let lock = NSLock()
	private var closed = false
	private var running = 0
	private var drained: [CheckedContinuation<Void, Never>] = []
	/// The long reads under way, which closing cancels.
	private var cancellable: [ObjectIdentifier: CancelToken] = [:]

	/// `cancelling`: a long read that closing cancels.
	func enter(cancelling token: CancelToken? = nil) throws {
		try lock.withLock {
			guard !closed else { throw FfiError.Invalid(message: "this budget is closed. Open it again to keep working") }
			running += 1
			if let token { cancellable[ObjectIdentifier(token)] = token }
		}
	}

	func leave(cancelling token: CancelToken? = nil) {
		let ready = lock.withLock {
			running -= 1
			if let token { cancellable[ObjectIdentifier(token)] = nil }
			guard closed, running == 0 else { return [CheckedContinuation<Void, Never>]() }
			defer { drained = [] }
			return drained
		}
		ready.forEach { $0.resume() }
	}

	/// Cancels the long reads under way, then returns once every command
	/// already under way is done.
	func close() async {
		await withCheckedContinuation { continuation in
			let (idle, reads) = lock.withLock {
				closed = true
				if running > 0 { drained.append(continuation) }
				return (running == 0, Array(cancellable.values))
			}
			reads.forEach { $0.cancel() }
			if idle { continuation.resume() }
		}
	}

	/// Closing, and waiting for a command under way.
	var isDraining: Bool {
		lock.withLock { closed && running > 0 }
	}

	var inFlight: Int {
		lock.withLock { running }
	}

	/// How far the long reads under way have got, in cancel checks made.
	var readChecks: [UInt64] {
		lock.withLock { cancellable.values.map { $0.checksMade() } }
	}
}

final class Locked<Value: Sendable>: @unchecked Sendable {
	private let lock = NSLock()
	private var stored: Value

	init(_ value: Value) {
		stored = value
	}

	var value: Value { lock.withLock { stored } }

	func set(_ value: Value) {
		lock.withLock { stored = value }
	}

	func update(_ change: (inout Value) -> Void) {
		lock.withLock { change(&stored) }
	}
}
