import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class BridgeFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var id: String? = "budget-1"
	@Guarded var writes: [(folder: URL, options: AiSnapshotOptions)] = []
	@Guarded var ingests = 0
	@Guarded var writeFailure: (any Error)?
	@Guarded var readOnly: ReadOnlyKind?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func budgetId() async throws -> String? { id }

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {
		if let writeFailure { throw writeFailure }
		guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { throw FfiError.Io(message: "The bridge folder isn't there.") }
		writes.append((folder, options))
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		ingests += 1
		let files = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
		for file in files { try FileManager.default.removeItem(at: file) }
		return BridgeIngest(taken: UInt32(files.count), refused: 0, change: Change(entities: [], everything: false))
	}
}

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct BridgeModelTests {
	let session = BridgeFakeSession()
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: "veritas-bridge-tests-\(UUID().uuidString)")!

	func model(_ session: (any BudgetSession)? = nil, root: URL? = nil, isWritable: @escaping @MainActor () -> Bool = { true }) -> BridgeModel {
		BridgeModel(session: session ?? self.session, root: root ?? self.root, defaults: defaults, debounce: .milliseconds(60), inboxPoll: .milliseconds(40), isWritable: isWritable)
	}

	var folder: URL { root.appending(path: "budget-1", directoryHint: .isDirectory) }

	func leaveProposal(named name: String) throws -> URL {
		let inbox = folder.appending(path: "inbox", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
		let file = inbox.appending(path: name)
		try Data("{}".utf8).write(to: file)
		return file
	}

	func settle(_ condition: @MainActor () -> Bool) async {
		for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
	}

	@Test func itIsOffUntilTheBudgetIsTurnedOn() async {
		let model = model()
		await model.start()
		#expect(!model.isOn)
		#expect(session.writes.isEmpty)
		#expect(!FileManager.default.fileExists(atPath: root.path(percentEncoded: false)))
	}

	@Test func turningOnHoldsPresenceWritesTheViewAndShowsTheSnippet() async throws {
		let model = model()
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		let folder = try #require(model.folder)
		#expect(folder.lastPathComponent == "budget-1")
		#expect(model.isOn)
		#expect(session.writes.count == 1)
		#expect(session.writes.first?.folder == folder)
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "inbox").path(percentEncoded: false)))
		#expect(throws: (any Error).self) { _ = try holdBridgePresence(folder: folder.path(percentEncoded: false)) }
		#expect(model.configSnippet?.contains("budget-1") == true)
		#expect(defaults.bool(forKey: BridgeModel.onKey("budget-1")))
	}

	@Test func theSnippetNamesTheBundledHelperUnlessGivenAnother() async throws {
		let bundled = model()
		defer { bundled.stop() }
		await bundled.start()
		#expect(try #require(bundled.configSnippet).contains(BridgeModel.bundledHelper.path(percentEncoded: false)))
		let sample = URL(filePath: "/Applications/Veritas.app/Contents/MacOS/veritas-mcp")
		let given = BridgeModel(session: session, root: root, defaults: defaults, helper: sample)
		defer { given.stop() }
		await given.start()
		let snippet = try #require(given.configSnippet)
		#expect(snippet.contains(sample.path(percentEncoded: false)))
		#expect(!snippet.contains(BridgeModel.bundledHelper.path(percentEncoded: false)))
	}

	@Test func theSetupPromptCarriesTheManualSetupWordForWord() async throws {
		let sample = URL(filePath: "/Applications/Veritas Copy.app/Contents/MacOS/veritas-mcp")
		let model = BridgeModel(session: session, root: root, defaults: defaults, helper: sample)
		defer { model.stop() }
		await model.start()
		let snippet = try #require(model.configSnippet)
		let prompt = try #require(model.setupPrompt)
		#expect(prompt.contains(snippet), "the JSON entry, exactly as the manual setup shows it")
		#expect(prompt.contains("named veritas-budget-1 "), "the server name the snippet uses")
		#expect(prompt.contains("```\n\(sample.path(percentEncoded: false))\n```"), "the command in its own fence, spaces and all")
		#expect(prompt.contains("--budget and budget-1"))
		for online in ["http", "npm", "npx", "pip", "brew", "curl", "download it", " I "] {
			#expect(!prompt.contains(online), "nothing to fetch, and never \"I\": \(online)")
		}
	}

	@Test func aFileInTheInboxIsTakenInAndTheViewWrittenAgain() async throws {
		let model = model()
		var ingested = 0
		model.onIngested = { ingested += 1 }
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		let inbox = try #require(model.folder).appending(path: "inbox")
		try Data("{}".utf8).write(to: inbox.appending(path: "one.json"))
		await settle { ingested > 0 }
		#expect(ingested == 1)
		#expect(session.ingests >= 1)
		await settle { session.writes.count >= 2 }
		#expect(session.writes.count >= 2)
	}

	@Test func manyChangesInARowMakeOneWrite() async {
		let model = model()
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		for _ in 0..<6 { model.noteChange() }
		await settle { session.writes.count >= 2 }
		try? await Task.sleep(for: .milliseconds(250))
		#expect(session.writes.count == 2)
	}

	@Test func turningOffRemovesTheFolderAndReleasesPresence() async throws {
		let model = model()
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		await model.turnOff()
		#expect(!model.isOn)
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
		#expect(!defaults.bool(forKey: BridgeModel.onKey("budget-1")))
		let before = session.writes.count
		model.noteChange()
		try? await Task.sleep(for: .milliseconds(200))
		#expect(session.writes.count == before, "nothing is written once it is off")
		let again = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		_ = again
		try removeBridgeFolder(folder: folder.path(percentEncoded: false))
	}

	@Test func aStrayTempFileInTheInboxCostsNoCoreCall() async throws {
		let model = model()
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		_ = try leaveProposal(named: ".half-written.json")
		try? await Task.sleep(for: .milliseconds(300))
		#expect(session.ingests == 0)
		_ = try leaveProposal(named: "one.json")
		await settle { session.ingests > 0 }
		#expect(session.ingests == 1)
	}

	@Test func aReadOnlyWindowNeitherWritesNorTakesInProposals() async throws {
		defaults.set(true, forKey: BridgeModel.onKey("budget-1"))
		let waiting = try leaveProposal(named: "one.json")
		let model = model(isWritable: { false })
		await model.start()
		defer { model.stop() }
		try? await Task.sleep(for: .milliseconds(300))
		#expect(model.isOn, "the budget is still shared by its other window")
		#expect(!model.isEngaged)
		#expect(model.problem == "AI apps can't use this budget while it's read-only.")
		#expect(session.writes.isEmpty)
		#expect(session.ingests == 0)
		#expect(FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)), "the proposal stays for the window that can take it")
		let free = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		_ = free
		model.noteChange()
		try? await Task.sleep(for: .milliseconds(200))
		#expect(session.writes.isEmpty)
	}

	@Test func aWindowThatBecomesReadOnlyStopsLetsGoAndStartsAgainLater() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		#expect(model.isEngaged)
		let written = session.writes.count

		writable = false
		await model.becameReadOnly()
		#expect(model.isOn, "the setting stays on")
		#expect(!model.isEngaged)
		#expect(model.problem == "AI apps can't use this budget while it's read-only.")
		let waiting = try leaveProposal(named: "one.json")
		model.noteChange()
		try? await Task.sleep(for: .milliseconds(300))
		#expect(session.writes.count == written)
		#expect(session.ingests == 0)
		#expect(FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)), "the proposal waits")
		do {
			let free = try holdBridgePresence(folder: folder.path(percentEncoded: false))
			_ = free
		}

		writable = true
		await model.becameWritable()
		#expect(model.isEngaged)
		#expect(model.problem == nil)
		await settle { !FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)) }
		#expect(!FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)), "taken in once the window can change the budget")
	}

	@Test func theInboxWatchNoticesAWindowThatBecameReadOnly() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		writable = false
		_ = try leaveProposal(named: "one.json")
		await settle { !model.isEngaged }
		#expect(!model.isEngaged)
		#expect(model.problem == "AI apps can't use this budget while it's read-only.")
		#expect(session.ingests == 0)
		let free = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		_ = free
	}

	@Test func aReadOnlyWindowCannotTurnItOn() async throws {
		let model = model(isWritable: { false })
		await model.start()
		await model.turnOn()
		#expect(!model.isOn)
		#expect(!defaults.bool(forKey: BridgeModel.onKey("budget-1")))
		#expect(model.problem != nil)
		#expect(session.writes.isEmpty)
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
	}

	@Test func aBudgetAnotherWindowIsSharingIsLeftAlone() async throws {
		defaults.set(true, forKey: BridgeModel.onKey("budget-1"))
		let other = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		defer { _ = other }
		let waiting = try leaveProposal(named: "one.json")
		let model = model()
		await model.start()
		defer { model.stop() }
		try? await Task.sleep(for: .milliseconds(300))
		#expect(model.isOn)
		#expect(!model.isEngaged)
		#expect(model.problem == "Another Veritas window is already sharing this budget with AI apps. Close that window to share it from this one.")
		#expect(session.writes.isEmpty)
		#expect(session.ingests == 0)
		#expect(FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)))
		await model.turnOff()
		#expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)), "this window can't take the other window's folder away")
		#expect(defaults.bool(forKey: BridgeModel.onKey("budget-1")))
	}

	@Test func aFolderMacOSWontLetUsWriteSaysSoInsteadOfBlamingAnotherWindow() async throws {
		let parent = root.deletingLastPathComponent()
		try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path(percentEncoded: false))
		defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path(percentEncoded: false)) }
		let model = model()
		await model.start()
		await model.turnOn()
		#expect(!model.isOn)
		#expect(!defaults.bool(forKey: BridgeModel.onKey("budget-1")))
		#expect(model.problem == "AI apps can't reach this budget right now because macOS blocked the shared folder.")
		#expect(session.writes.isEmpty)
	}

	@Test func theSharedFolderIsInTheRealHomeNotTheSandboxContainer() throws {
		let root = try #require(BridgeModel.sharedRoot).path(percentEncoded: false)
		#expect(root.hasSuffix("/Library/Application Support/Veritas Bridge/debug/bridge/"), "a Debug build keeps out of the folder AI apps read")
		#expect(!root.contains("/Library/Containers/"))
	}

	@Test func turningOnWhileAnotherWindowSharesChangesNothing() async throws {
		let other = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		defer { _ = other }
		let model = model()
		await model.start()
		await model.turnOn()
		#expect(!model.isOn)
		#expect(!defaults.bool(forKey: BridgeModel.onKey("budget-1")))
		#expect(model.problem == "Another Veritas window is already sharing this budget with AI apps. Close that window to share it from this one.")
		#expect(session.writes.isEmpty)
		#expect(session.ingests == 0)
	}

	@Test func theChoicesAreKeptPerBudgetAndWrittenIntoTheView() async throws {
		let model = model()
		await model.start()
		await model.turnOn()
		model.choices.hidePayees = true
		model.choices.amounts = .percent
		model.choices.setLeftOut(account: "a1", true)
		await settle { session.writes.count >= 2 }
		model.stop()
		let options = try #require(session.writes.last?.options)
		#expect(options.hidePayees)
		#expect(options.amounts == .percent)
		#expect(options.leftOutAccountIds == ["a1"])
		#expect(!options.appendInstructions)

		let reopened = self.model()
		await reopened.start()
		defer { reopened.stop() }
		#expect(reopened.isOn, "on stays on for this budget")
		#expect(reopened.choices.hidePayees)
		#expect(reopened.choices.amounts == .percent)
		let other = BridgeFakeSession()
		other.id = "budget-2"
		let second = self.model(other)
		await second.start()
		#expect(!second.isOn)
		#expect(!second.choices.hidePayees)
	}

	@Test func aBudgetThatIsNotSavedCannotTurnItOn() async {
		session.id = nil
		let model = model()
		await model.start()
		await model.turnOn()
		#expect(!model.canTurnOn)
		#expect(!model.isOn)
		#expect(model.unavailableReason != nil)
	}

	@Test func aReadOnlyBudgetSaysWhyBeforeAnyoneIsAskedAndCanStillBeTurnedOff() async {
		var writable = false
		let model = model(isWritable: { writable })
		await model.start()
		#expect(!model.canTurnOn)
		#expect(model.unavailableReason == BridgeModel.readOnlyProblem)

		writable = true
		#expect(model.canTurnOn)
		#expect(model.unavailableReason == nil)
		await model.turnOn()
		#expect(model.isOn)

		writable = false
		#expect(model.unavailableReason == nil, "access that is on says what is wrong in its own problem line")
		await model.turnOff()
		#expect(!model.isOn)
	}

	@Test func aFailedWriteIsOneQuietLine() async {
		session.writeFailure = FfiError.Io(message: "The disk is full.")
		let model = model()
		await model.start()
		await model.turnOn()
		defer { model.stop() }
		#expect(model.problem == "The disk is full.")
		session.writeFailure = nil
		await model.writeView()
		#expect(model.problem == nil)
	}
}

@MainActor
struct RealCoreBridgeTests {
	@Test func anAiAppsProposalComesInThroughTheInboxAndTurningOffRemovesTheFolder() async throws {
		try await RealBudget.with { budget in
			let root = budget.budgets.appending(path: "bridge", directoryHint: .isDirectory)
			let defaults = UserDefaults(suiteName: "veritas-bridge-real-\(UUID().uuidString)")!
			let session = try #require(budget.workspace.session)
			let model = BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(60), inboxPoll: .milliseconds(40))
			await model.start()
			#expect(model.canTurnOn, "an imported budget has an id")
			await model.turnOn()
			let folder = try #require(model.folder)
			#expect(model.problem == nil)
			#expect(FileManager.default.fileExists(atPath: folder.appending(path: "ai-view.sqlite").path(percentEncoded: false)))

			try await budget.proposalText().write(to: folder.appending(path: "inbox/from-app.json"), atomically: true, encoding: .utf8)
			for _ in 0..<200 where try await session.proposals().isEmpty { try? await Task.sleep(for: .milliseconds(25)) }
			let list = try await session.proposals()
			#expect(list.first?.source == .otherApp)
			#expect(try await session.proposalPendingChanges() == 1)

			await model.turnOff()
			#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
		}
	}
}

@MainActor
struct BridgeInASecondWindowTests {
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-second-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: "veritas-bridge-second-\(UUID().uuidString)")!

	@Test func aWindowOpenedReadOnlyDoesNotRunTheBridge() async throws {
		defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
		defaults.set(true, forKey: BridgeModel.onKey("budget-1"))
		let folder = root.appending(path: "budget-1", directoryHint: .isDirectory)
		let inbox = folder.appending(path: "inbox", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
		try Data("{}".utf8).write(to: inbox.appending(path: "one.json"))

		let session = BridgeFakeSession()
		session.readOnly = .openElsewhere
		let workspace = WorkspaceModel(library: SharedBudgetLibrary(session: session), format: MoneyFormat(), bridgeRoot: root, bridgeDefaults: defaults)
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		for _ in 0..<100 where workspace.bridge?.problem == nil { try? await Task.sleep(for: .milliseconds(10)) }
		try? await Task.sleep(for: .milliseconds(300))

		let bridge = try #require(workspace.bridge)
		#expect(workspace.readOnly == .openElsewhere)
		#expect(!bridge.isEngaged)
		#expect(bridge.problem != nil)
		#expect(session.writes.isEmpty)
		#expect(session.ingests == 0)
		#expect(FileManager.default.fileExists(atPath: inbox.appending(path: "one.json").path(percentEncoded: false)))
		await workspace.closeBudget()
	}

	@Test func aWindowThatTurnsReadOnlyStopsTheBridgeAndSaysSo() async throws {
		defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
		defaults.set(true, forKey: BridgeModel.onKey("budget-1"))
		let folder = root.appending(path: "budget-1", directoryHint: .isDirectory)
		let inbox = folder.appending(path: "inbox", directoryHint: .isDirectory)
		let session = BridgeFakeSession()
		let workspace = WorkspaceModel(library: SharedBudgetLibrary(session: session), format: MoneyFormat(), bridgeRoot: root, bridgeDefaults: defaults)
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let bridge = try #require(workspace.bridge)
		for _ in 0..<100 where !bridge.isEngaged { try? await Task.sleep(for: .milliseconds(10)) }
		#expect(bridge.isEngaged)

		session.readOnly = .openElsewhere
		await workspace.refresh()
		#expect(workspace.readOnly == .openElsewhere)
		for _ in 0..<100 where bridge.isEngaged { try? await Task.sleep(for: .milliseconds(10)) }
		#expect(!bridge.isEngaged)
		#expect(bridge.problem == "AI apps can't use this budget while it's read-only.")
		#expect(
			workspace.readOnlyNotice?.message
				== "This budget is open in another window, so it's read-only here. Close it there to edit it. AI apps can't use this budget while it's read-only."
		)
		do {
			let free = try holdBridgePresence(folder: folder.path(percentEncoded: false))
			_ = free
		}
		try Data("{}".utf8).write(to: inbox.appending(path: "one.json"))
		try? await Task.sleep(for: .milliseconds(300))
		#expect(session.ingests == 0)

		session.readOnly = nil
		await workspace.refresh()
		for _ in 0..<200 where session.ingests == 0 { try? await Task.sleep(for: .milliseconds(10)) }
		#expect(bridge.isEngaged)
		#expect(session.ingests > 0)
		#expect(workspace.readOnlyNotice == nil)
		await workspace.closeBudget()
	}
}

final class SharedBudgetLibrary: BudgetLibrary, @unchecked Sendable {
	let session: any BudgetSession

	init(session: any BudgetSession) {
		self.session = session
	}

	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
