import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Suggestions arriving the two ways a person gets them, an AI app's MCP
/// inbox and a pasted reply, decided one change at a time on the real core,
/// with the wand's count following along.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct MagicMoneyJourneyTests {
	typealias F = AllFeatures

	let scratch = URL.temporaryDirectory.appending(path: "veritas-magic-journey-\(UUID().uuidString)", directoryHint: .isDirectory)
	let suite = "veritas-magic-journey-\(UUID().uuidString)"

	private func withWindow(_ body: (WorkspaceModel, URL) async throws -> Void) async throws {
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: scratch)
		}
		let (library, panels) = RealBudget.library(in: scratch)
		let root = scratch.appending(path: "Shared/bridge", directoryHint: .isDirectory)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, bridgeRoot: root, bridgeDefaults: defaults, preferences: InMemoryDefaults())
		await workspace.importActualZip(RealBudget.fixture("all-features"))
		try #require(workspace.phase == .open)
		do {
			try await body(workspace, root)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func budgetId(_ workspace: WorkspaceModel) async throws -> String {
		let asOf = ShareWithAIModel.asOf(Date())
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		return try #require(snapshot["budgetId"] as? String)
	}

	private func suggestion(_ budgetId: String, title: String, changes: String) -> String {
		"""
		{
		  "format": "veritas.proposal", "version": 1,
		  "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(ShareWithAIModel.asOf(Date()))" },
		  "title": "\(title)",
		  "changes": [\(changes)]
		}
		"""
	}

	private static let threeChanges = """
	{ "id": "c1", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(F.groceries)", "name": "Groceries" }, "amount": "500.00", "reason": "Groceries ran over." },
	{ "id": "c2", "op": "budget.move", "month": "2026-11", "from": { "categoryId": "\(F.groceries)", "name": "Groceries" }, "to": { "categoryId": "\(F.interest)", "name": "Interest" }, "amount": "10.00", "reason": "Park it in income." },
	{ "id": "c3", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(F.diningOut)", "name": "Dining Out" }, "amount": "80.00", "reason": "Eat out less." }
	"""

	/// The bridge's own inbox poll can take a file in first, so an explicit
	/// `takeInInbox()` may return while that ingest's refresh is still running.
	private func pendingChanges(_ workspace: WorkspaceModel, settleAt expected: Int) async -> Int {
		for _ in 0..<400 where workspace.pendingProposalChanges != expected {
			try? await Task.sleep(for: .milliseconds(25))
		}
		return workspace.pendingProposalChanges
	}

	private func budgeted(_ workspace: WorkspaceModel, _ id: String) async throws -> Int64 {
		try #require(await workspace.budgetMonth(F.november)).row(id).budgeted
	}

	private func card(_ model: ProposalsModel, _ id: String) throws -> ProposalCard {
		try #require(model.detail?.cards.first { $0.changeId == id })
	}

	@Test func aSuggestionFromTheInboxIsDecidedOneChangeAtATimeAndTheWandCountsDown() async throws {
		try await withWindow { workspace, root in
			let bridge = try #require(workspace.bridge)
			for _ in 0..<200 where bridge.budgetId == nil { try await Task.sleep(for: .milliseconds(25)) }
			await bridge.turnOn()
			#expect(bridge.isOn && bridge.isEngaged, "\(String(describing: bridge.problem))")
			let id = try await budgetId(workspace)
			#expect(bridge.folder == root.appending(path: id, directoryHint: .isDirectory))
			let groceriesWas = try await budgeted(workspace, F.groceries)
			let diningWas = try await budgeted(workspace, F.diningOut)

			let inbox = root.appending(path: "\(id)/inbox", directoryHint: .isDirectory)
			try Data(suggestion(id, title: "Tidy November", changes: Self.threeChanges).utf8).write(to: inbox.appending(path: "tidy.json"))
			await bridge.takeInInbox()
			#expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path(percentEncoded: false)).isEmpty, "the inbox file was taken in")
			#expect(await pendingChanges(workspace, settleAt: 3) == 3, "the wand counts every change waiting for a decision")

			let model = ProposalsModel(workspace: workspace, pasteboard: RecordingPasteboard())
			await model.load()
			#expect(model.summaries.count == 1)
			let income = try card(model, "c2")
			#expect(income.status == .refused(message: "Income categories have no budget to move."))
			#expect(!model.canApprove(income), "a move into income has no approve button")

			await model.approve(try card(model, "c1"))
			#expect(try card(model, "c1").state == .approved)
			#expect(try card(model, "c3").state == .pending, "approving one change approves only that change")
			#expect(try await budgeted(workspace, F.groceries) == 50_000)
			#expect(try await budgeted(workspace, F.diningOut) == diningWas)
			#expect(workspace.pendingProposalChanges == 2)
			#expect(workspace.overview?.undoName == "Approve Change")

			await model.reject(try card(model, "c3"))
			#expect(try card(model, "c3").state == .rejected)
			#expect(try await budgeted(workspace, F.diningOut) == diningWas, "dismissing changes nothing")
			#expect(workspace.pendingProposalChanges == 1)
			#expect(workspace.overview?.undoName == "Dismiss Change")

			await model.reject(income)
			#expect(workspace.pendingProposalChanges == 0, "the wand's count is gone once every change is decided")

			await workspace.undo()
			await workspace.undo()
			await workspace.undo()
			await model.load()
			#expect(workspace.pendingProposalChanges == 3, "each decision was its own undo step")
			#expect(try await budgeted(workspace, F.groceries) == groceriesWas)
		}
	}

	@Test func aPastedReplyAndAnInboxFileAddUpOnTheWand() async throws {
		try await withWindow { workspace, root in
			let bridge = try #require(workspace.bridge)
			for _ in 0..<200 where bridge.budgetId == nil { try await Task.sleep(for: .milliseconds(25)) }
			await bridge.turnOn()
			let id = try await budgetId(workspace)

			let pasteboard = RecordingPasteboard()
			pasteboard.contents = "Here's what I'd change.\n```json\n\(suggestion(id, title: "Raise groceries", changes: Self.threeChanges.components(separatedBy: ",\n")[0]))\n```"
			let model = ProposalsModel(workspace: workspace, pasteboard: pasteboard)
			workspace.perform(.pasteAIReply)
			#expect(workspace.isReplyPastePending)
			await model.paste()
			#expect(model.problem == nil, "\(String(describing: model.problem))")
			#expect(workspace.pendingProposalChanges == 1)

			try Data(suggestion(id, title: "Tidy November", changes: Self.threeChanges).utf8)
				.write(to: root.appending(path: "\(id)/inbox/tidy.json"))
			await bridge.takeInInbox()
			#expect(await pendingChanges(workspace, settleAt: 4) == 4)
			await model.load()
			#expect(Set(model.summaries.map(\.source)) == [.paste, .otherApp])
		}
	}

	@Test func anOutOfDateChangeAsksOnceMoreThenAppliesAnyway() async throws {
		try await withWindow { workspace, _ in
			let id = try await budgetId(workspace)
			let stale = """
			{ "id": "c1", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(F.groceries)", "name": "Groceries" }, "amount": "500.00", "expect": { "budgeted": "1.00" }, "reason": "Groceries ran over." }
			"""
			let pasteboard = RecordingPasteboard()
			pasteboard.contents = suggestion(id, title: "Raise groceries", changes: stale)
			let model = ProposalsModel(workspace: workspace, pasteboard: pasteboard)
			await model.paste()
			let card = try card(model, "c1")
			#expect(!card.stale.isEmpty)
			let firstTitle = model.approveTitle(card)

			await model.approve(card)
			#expect(try self.card(model, "c1").state == .pending, "the first click on an out-of-date change applies nothing")
			let second = try self.card(model, "c1")
			#expect(model.approveTitle(second) == "Approve Anyway", "was \(firstTitle), now \(model.approveTitle(second))")

			await model.approve(second)
			#expect(try self.card(model, "c1").state == .approved)
			#expect(try await budgeted(workspace, F.groceries) == 50_000)
		}
	}
}

/// Ask when the Apple Intelligence plug-in is missing or won't load, as with
/// the ad-hoc build's Team ID refusal: Mo Nee reads as unable to run, says
/// to reinstall, and never offers a Turn On that can't work.
@MainActor
struct AskWithoutItsPlugInTests {
	let scratch = URL.temporaryDirectory.appending(path: "veritas-ask-plugin-\(UUID().uuidString)", directoryHint: .isDirectory)
	let suite = "veritas-ask-plugin-\(UUID().uuidString)"

	/// A `VeritasAI.bundle` whose executable is not a Mach-O file, so `Bundle.load` refuses it.
	private func brokenBundle() throws -> URL {
		let bundle = scratch.appending(path: "VeritasAI.bundle", directoryHint: .isDirectory)
		let macOS = bundle.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
		let info: [String: Any] = ["CFBundleExecutable": "VeritasAI", "CFBundleIdentifier": "app.veritas.Veritas.ai", "CFBundlePackageType": "BNDL"]
		try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: bundle.appending(path: "Contents/Info.plist"))
		try Data("not a library".utf8).write(to: macOS.appending(path: "VeritasAI"))
		return bundle
	}

	@Test(arguments: ["missing", "broken bundle", "broken dylib"])
	func moNeeThatWasOnSaysItCantRunAndHowToFixIt(plugIn: String) throws {
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer {
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: scratch)
		}
		try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		let url: URL = switch plugIn {
		case "missing": scratch.appending(path: "Nowhere/VeritasAI.bundle")
		case "broken bundle": try brokenBundle()
		default: scratch.appending(path: "libVeritasAIPlugin.dylib")
		}
		if plugIn == "broken dylib" { try Data("not a library".utf8).write(to: url) }
		defaults.set(true, forKey: AssistantSettings.storageKey)

		let settings = AssistantSettings(defaults: defaults, availability: PluginAvailability(plugin: AssistantPlugin(url: url)))
		#expect(settings.availability == .unavailable(.pluginDidNotLoad))
		#expect(!settings.isOn && !settings.offersPanel, "Ask shows its can't-run page, not a chat that can't answer")
		#expect(!settings.canTurnOn, "no Turn On button that would fail again")
		#expect(settings.availability?.explanation == "We couldn't start Apple Intelligence because part of the app didn't load. Reinstall Veritas to put it back.")

		settings.isOn = true
		#expect(!settings.isOn)
		#expect(defaults.bool(forKey: AssistantSettings.storageKey), "the person's choice is kept for when the plug-in comes back")
	}
}
