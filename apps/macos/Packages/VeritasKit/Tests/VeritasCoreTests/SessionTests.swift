import Foundation
import Testing
import VeritasCore

private let repoRoot = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()
	.deletingLastPathComponent()

private final class Scratch {
	let url: URL

	init() throws {
		url = FileManager.default.temporaryDirectory.appending(path: "veritas-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
	}

	var budget: String { url.appending(path: "budget").path }

	deinit {
		try? FileManager.default.removeItem(at: url)
	}
}

private func importSmall(into scratch: Scratch) async throws -> Session {
	let zip = repoRoot.appending(path: "fixtures/synthetic/small.zip").path
	return try await Session.importActualZip(
		zip: zip, intoDirectory: scratch.budget, today: "2026-11-18", cancel: CancelToken())
}

/// The full integrity check runs in the background after opening.
private func settled(_ session: Session) async throws -> SessionState {
	for _ in 0..<400 {
		let state = try session.state()
		if !state.checking { return state }
		try await Task.sleep(for: .milliseconds(25))
	}
	Issue.record("the background check never finished")
	return try session.state()
}

private final class Recorder: ChangeListener, @unchecked Sendable {
	private let lock = NSLock()
	private var heard: [Change] = []

	func changed(change: Change) {
		lock.withLock { heard.append(change) }
	}

	var changes: [Change] { lock.withLock { heard } }
}

@Test func importingABudgetOpensItWritableAndSnapshotsIt() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)

	let state = try await settled(session)

	#expect(state.readOnly == nil)
	#expect(!state.canUndo)
	#expect(state.snapshotProblem == nil)
	#expect(!state.snapshotProblemIsImport)
	#expect(state.auditFindings == 0)
	#expect(try session.auditReport() == [])
	let reasons = try session.snapshots().map(\.reason)
	#expect(reasons.count == 2)
	#expect(Set(reasons) == [.import, .open])
}

@Test func aSecondWindowShowsTheOpenElsewhereBanner() async throws {
	let scratch = try Scratch()
	let first = try await importSmall(into: scratch)
	let second = try await Session.open(directory: scratch.budget, today: "2026-11-18", cancel: CancelToken())

	#expect(try second.state().readOnly == .openElsewhere)
	#expect {
		try second.perform(command: .renameAccount(accountId: "any", name: "Everyday"))
	} throws: { error in
		guard case FfiError.ReadOnly(let reason) = error else { return false }
		return reason == .openElsewhere
	}
	_ = first
}

@Test func closingABudgetFreesItForTheNextWindow() async throws {
	let scratch = try Scratch()
	let first = try await importSmall(into: scratch)
	_ = try await settled(first)

	try first.close()

	#expect(try await Session.open(directory: scratch.budget, today: "2026-11-18", cancel: CancelToken()).state().readOnly == nil)
	#expect(throws: FfiError.self) { try first.state() }
}

@Test func anUnknownAccountComesBackAsNotFound() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)
	#expect {
		try session.perform(command: .renameAccount(accountId: "no-such-account", name: "Everyday"))
	} throws: { error in
		guard case FfiError.NotFound(let entity, _) = error else { return false }
		return entity == "account"
	}
}

@Test func restoringASnapshotTellsListenersToRefetchEverything() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)
	_ = try await settled(session)
	let recorder = Recorder()
	_ = try session.subscribe(listener: recorder)
	let opened = try #require(try session.snapshots().first)

	let change = try session.restoreSnapshot(id: opened.id)

	#expect(change.everything)
	#expect(recorder.changes == [change])
	#expect(try session.snapshots().map(\.reason).contains(.restore))
}

@Test func theShellGetsAnOverviewAnExportABackupAndTheBudgetList() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)

	let overview = try session.overview(today: "2026-11-18")
	#expect(overview.budgetName != nil)
	#expect(overview.groups.map(\.group) == [.cash, .credit, .investments, .loans])

	let zip = scratch.url.appending(path: "export.zip").path
	_ = try await session.exportActualZip(to: zip, options: ActualExportOptions(noteLines: true), cancel: CancelToken())
	#expect(FileManager.default.fileExists(atPath: zip))

	let folder = scratch.url.appending(path: "Backups")
	try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	try session.setBackupFolder(folder: folder.path)
	let info = try session.backUpNow(today: "2026-12-14", device: "Test Mac")
	#expect(try session.state().lastBackup == info)
	#expect(info.problem == nil)
	#expect(info.document?.hasSuffix(".veritas") == true)
}

@Test func creatingABudgetStartsItWithItsAccounts() async throws {
	let scratch = try Scratch()
	let format = NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false)
	let options = NewBudgetOptions(
		retirement401k: true, hsa: false,
		accounts: [
			NewAccount(name: "Checking", kind: .checking, startingBalance: 250_000),
			NewAccount(name: "Visa", kind: .creditCard, startingBalance: 45_000),
		])

	let session = try await Session.createBudget(
		name: "Household", directory: scratch.budget, format: format, options: options,
		today: "2026-11-18", cancel: CancelToken())

	#expect(try session.state().readOnly == nil)
	let overview = try session.overview(today: "2026-11-18")
	#expect(overview.budgetName == "Household")
	let credit = try #require(overview.groups.first { $0.group == .credit })
	#expect(credit.accounts.map(\.balance) == [-45_000])
	let investments = try #require(overview.groups.first { $0.group == .investments })
	#expect(investments.accounts.map(\.name) == ["401(k)"])
	let shown = try #require(overview.numberFormat)
	#expect(shown.symbolFirst == true)
	#expect(shown.symbolSpace == false)
}

@Test func setupListsActualsCurrenciesAndAmountFieldsDoArithmetic() throws {
	let all = try currencies()
	#expect(all.count == 55)
	#expect(all.first { $0.code == "USD" }?.symbol == "$")
	#expect(try evaluateAmount(text: "12.50+3", style: .commaDot) == 1_550)
	#expect(try evaluateAmount(text: "1.234,5", style: .dotComma) == 123_450)
	#expect(throws: FfiError.self) { try evaluateAmount(text: "abc", style: .commaDot) }
}

@Test func categoriesAndGoalsAreEditedThroughCommands() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)
	_ = try await settled(session)
	let today = "2026-11-15"
	let november = Month(year: 2026, month: 11)

	let group = try session.perform(command: .createCategoryGroup(name: "Travel"))
	let groupId = try #require(group.entities.first { $0.kind == .categoryGroup }?.id)
	let category = try session.perform(command: .createCategory(groupId: groupId, name: "Flights"))
	let categoryId = try #require(category.entities.first { $0.kind == .category }?.id)
	#expect(
		try session.categoryHistory(categoryId: categoryId)
			== CategoryHistory(transactions: 0, budgetedMonths: 0, taxBucket: nil))
	_ = try session.perform(command: .deleteCategory(categoryId: categoryId))

	_ = try session.goals(today: today).goals
	let created = try session.perform(
		command: .createGoal(
			name: "New laptop", target: 100_000, targetDate: "2027-06-30", icon: nil, color: nil))
	let goalId = try #require(created.entities.first { $0.kind == .goal }?.id)
	let goal = try #require(try session.goals(today: today).goals.first { $0.id == goalId })
	#expect(goal.state == .active)
	#expect(goal.monthsLeft == 8)

	_ = try session.perform(
		command: .setBudget(month: november, categoryId: goal.categoryId, amount: 100_000))
	let reached = try #require(try session.goals(today: today).goals.first { $0.id == goalId })
	#expect(reached.state == .reached)
	#expect(reached.progressPercent == 100)
	#expect(reached.progressAmount == 100_000)
	#expect(reached.tone == .available)
	#expect(reached.spent == 0)
	let month = try session.budgetMonth(month: november, today: today)
	#expect(month.oldScaleNotice == nil)

	let toBudget = BudgetPlace(categoryId: nil)
	let preview = try session.closePreview(
		categoryId: goal.categoryId, rows: [SplitDraft(place: toBudget, amount: nil)], moveLaterTo: nil, today: today)
	#expect(preview.split.balance == 100_000)
	#expect(preview.split.ready)
	_ = try session.perform(
		command: .closeGoal(goalId: goalId, balance: 100_000, rows: [SplitRow(place: toBudget, amount: 100_000)], moveLaterTo: nil))
	#expect(try session.goals(today: today).goals.first { $0.id == goalId }?.state == .closed)

	#expect(throws: FfiError.self) {
		try session.perform(command: .retargetGoal(goalId: goalId, target: 150_000, targetDate: nil))
	}
	_ = try session.perform(command: .reopenGoal(goalId: goalId))
	_ = try session.perform(command: .retargetGoal(goalId: goalId, target: 150_000, targetDate: nil))
	let retargeted = try #require(try session.goals(today: today).goals.first { $0.id == goalId })
	#expect(retargeted.state == .active)
	#expect(retargeted.reachedMonth == november)
	#expect(retargeted.target == 150_000)

	#expect(try evaluateAmount(text: "5000", style: .commaDot) == 500_000)
	#expect(try evaluateAmount(text: "12.50+3", style: .commaDot) == 1_550)
	let yen = try budgetAmountEditText(amount: 500_000, style: .commaDot, currency: "JPY")
	#expect(yen == "5,000")
	#expect(try evaluateAmount(text: yen, style: .commaDot) == 500_000)
	#expect(try budgetAmountEditText(amount: 150_050, style: .commaDot, currency: "JPY") == "1,500.50")
	#expect(
		try budgetAmountEditText(amount: 150_050, style: .commaDot, currency: "JPY", hideDecimals: true) == "1,501")
	#expect(
		try budgetAmountEditText(amount: 123_450, style: .commaDot, currency: "USD", hideDecimals: true)
			== "1,235")
	#expect(try amountEditText(amount: 123_400, style: .commaDot, hideDecimals: true) == "1,234")
}

@Test func accountsAndTheRegisterAreEditedThroughCommands() async throws {
	let scratch = try Scratch()
	let session = try await importSmall(into: scratch)
	_ = try await settled(session)

	let created = try session.perform(
		command: .createAccount(
			account: NewAccount(name: "Everyday", kind: .checking, startingBalance: 100_000)))
	let accountId = try #require(created.entities.first { $0.kind == .account }?.id)
	let rowId = UUID().uuidString
	_ = try session.perform(
		command: .addTransaction(
			transaction: TransactionDraft(
				id: rowId, accountId: accountId, date: "2026-11-12", amount: -1_250, payeeId: nil,
				payeeName: "Corner Cafe", categoryId: nil, notes: "lunch #work", cleared: false,
				splits: [])))

	let page = try session.register(
		scope: .account(accountId: accountId), filter: RegisterFilter(
			search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil,
			uncategorized: false),
		sort: RegisterSort(key: .date, ascending: false),
		offset: 0, limit: 50)
	#expect(page.total == 2)
	let row = try session.registerRow(transactionId: rowId)
	#expect(row.payeeName == "Corner Cafe")
	#expect(row.tags == ["work"])

	_ = try session.perform(command: .setCleared(transactionIds: [rowId], cleared: true))
	let state = try session.reconciliation(accountId: accountId, statementBalance: 98_750)
	#expect(state.difference == 0)
	_ = try session.perform(command: .finishReconcile(accountId: accountId, statementBalance: 98_750))
	#expect(try session.registerRow(transactionId: rowId).reconciled)

	let account = try #require(try session.accounts().accounts.first { $0.id == accountId })
	#expect(account.total == 98_750)
	#expect(account.lastReconciled != nil)
	let cafe = try #require(try session.payees().first { $0.name == "Corner Cafe" })
	#expect(try session.payeeMemory(payeeId: cafe.id)?.amount == -1_250)
}

/// What VeritasKit's wrapper does: the Swift task's cancellation reaches the
/// core through the token, because UniFFI never cancels the Rust side itself.
private func importCancellably(zip: String, into directory: String) async throws -> Session {
	let token = CancelToken()
	return try await withTaskCancellationHandler {
		try await Session.importActualZip(zip: zip, intoDirectory: directory, today: "2026-11-18", cancel: token)
	} onCancel: {
		token.cancel()
	}
}

/// The suite runs hundreds of tests at once, so the cooperative pool can be busy
/// for longer than the import takes and a sleeping task would resume after it ended.
/// A thread of its own cancels on time either way, and the cancel still goes
/// through the task's cancellation handler.
private func cancelFromItsOwnThread(_ task: Task<Session, any Error>, after seconds: TimeInterval) {
	Thread.detachNewThread {
		Thread.sleep(forTimeInterval: seconds)
		task.cancel()
	}
}

@Test func cancellingAnImportMidFlightLeavesNothingBehind() async throws {
	let scratch = try Scratch()
	let zip = repoRoot.appending(path: "fixtures/synthetic/perf-100k.zip").path
	let task = Task { try await importCancellably(zip: zip, into: scratch.budget) }
	cancelFromItsOwnThread(task, after: 0.02)

	await #expect {
		_ = try await task.value
	} throws: { error in
		guard case FfiError.Cancelled = error else { return false }
		return true
	}
	let left = try FileManager.default.contentsOfDirectory(atPath: scratch.url.path)
	#expect(left.isEmpty, "left behind: \(left)")
}
