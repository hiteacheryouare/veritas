import Foundation
import Observation
import VeritasCore

/// Settings › AI › Other AI apps (D87 phase 3): whether AI apps on this Mac may
/// read the open budget, what they are shown, and the folder the helper reads.
/// The core writes everything in the folder; this model decides when.
@MainActor
@Observable
public final class BridgeModel {
	public nonisolated static let appGroup = "app.veritas"
	public nonisolated static let helperName = "veritas-mcp"

	public nonisolated static var appGroupRoot: URL? {
		FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appending(path: "bridge", directoryHint: .isDirectory)
	}

	public private(set) var budgetId: String?
	public private(set) var isOn = false
	public private(set) var problem: String?
	public private(set) var access: [BridgeAccessEntry] = []
	public var choices = SnapshotChoices() {
		didSet {
			guard !isLoadingChoices, choices != oldValue else { return }
			store(choices)
			noteChange()
		}
	}

	/// Called after inbox files were taken in, so the window reads the budget again.
	@ObservationIgnored public var onIngested: (@MainActor () async -> Void)?

	@ObservationIgnored private let session: any BudgetSession
	@ObservationIgnored private let root: URL?
	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private let debounce: Duration
	@ObservationIgnored private let inboxPoll: Duration
	@ObservationIgnored private let helper: URL
	@ObservationIgnored private let today: @Sendable () -> String
	@ObservationIgnored private let now: @Sendable () -> Date
	@ObservationIgnored private var presence: BridgePresence?
	@ObservationIgnored private var scheduledWrite: Task<Void, Never>?
	@ObservationIgnored private var watching: Task<Void, Never>?
	@ObservationIgnored private var isRunning = false
	@ObservationIgnored private var isLoadingChoices = false
	@ObservationIgnored private var isWriting = false
	@ObservationIgnored private var changedWhileWriting = false

	public init(
		session: any BudgetSession,
		root: URL?,
		defaults: UserDefaults = .standard,
		debounce: Duration = .seconds(1),
		inboxPoll: Duration = .seconds(2),
		helper: URL = Bundle.main.bundleURL.appending(path: "Contents/MacOS/\(BridgeModel.helperName)"),
		today: @escaping @Sendable () -> String = { WorkspaceModel.today() },
		now: @escaping @Sendable () -> Date = { AppClock.shared.now }
	) {
		self.session = session
		self.root = root
		self.defaults = defaults
		self.debounce = debounce
		self.inboxPoll = inboxPoll
		self.helper = helper
		self.today = today
		self.now = now
	}

	public var folder: URL? {
		guard let budgetId, let root else { return nil }
		return root.appending(path: budgetId, directoryHint: .isDirectory)
	}

	private var inbox: URL? { folder?.appending(path: "inbox", directoryHint: .isDirectory) }
	private var refused: URL? { folder?.appending(path: "refused", directoryHint: .isDirectory) }

	public var canTurnOn: Bool { folder != nil }

	/// Why the toggle is unavailable, or `nil` when it isn't.
	public var unavailableReason: String? {
		if budgetId == nil { return "Save this budget first. AI apps find it by its saved id." }
		if root == nil { return "This copy of Veritas can't share a folder with AI apps." }
		return nil
	}

	public var configSnippet: String? {
		guard let budgetId else { return nil }
		return try? bridgeConfigSnippet(helperPath: helper.path(percentEncoded: false), budgetId: budgetId)
	}

	public var lastRead: Date? {
		access.first.flatMap { try? Date($0.at, strategy: .iso8601) }
	}

	public func start() async {
		budgetId = try? await session.budgetId()
		guard let budgetId else { return }
		isLoadingChoices = true
		choices = load(for: budgetId)
		isLoadingChoices = false
		guard defaults.bool(forKey: Self.onKey(budgetId)), folder != nil else { return }
		isOn = true
		await engage()
	}

	public func turnOn() async {
		guard let budgetId, folder != nil, !isOn else { return }
		defaults.set(true, forKey: Self.onKey(budgetId))
		isOn = true
		await engage()
	}

	public func turnOff() async {
		guard let budgetId, let folder, isOn else { return }
		release()
		defaults.set(false, forKey: Self.onKey(budgetId))
		isOn = false
		access = []
		problem = nil
		do {
			try removeBridgeFolder(folder: folder.path(percentEncoded: false))
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
	}

	/// The window closes or another budget opens: nothing stays held, and the folder stays as it is.
	public func stop() {
		release()
	}

	/// A change was committed: the view is written again, once per debounce interval at most.
	public func noteChange() {
		guard isOn, isRunning else { return }
		if isWriting {
			changedWhileWriting = true
			return
		}
		guard scheduledWrite == nil else { return }
		scheduledWrite = Task { [debounce] in
			try? await Task.sleep(for: debounce)
			guard !Task.isCancelled else { return }
			await writeView()
		}
	}

	public func refreshAccess() {
		guard isOn, let folder else { return }
		access = (try? bridgeAccess(folder: folder.path(percentEncoded: false), limit: 20)) ?? []
	}

	public func writeView() async {
		scheduledWrite = nil
		guard isOn, let folder else { return }
		isWriting = true
		defer { isWriting = false }
		do {
			try await session.writeBridgeView(folder: folder, options: choices.options(), today: today(), asOf: Self.asOf(now()))
			problem = nil
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
		refreshAccess()
		if changedWhileWriting {
			changedWhileWriting = false
			noteChange()
		}
	}

	public func takeInInbox() async {
		guard isOn, let inbox, let refused, hasWaitingFiles(in: inbox) else { return }
		do {
			let ingest = try await session.ingestBridgeInbox(inbox: inbox, refused: refused)
			problem = nil
			guard ingest.taken + ingest.refused > 0 else { return }
			await onIngested?()
			await writeView()
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
	}

	private func engage() async {
		guard let folder, let inbox, let refused else { return }
		isRunning = true
		do {
			let manager = FileManager.default
			try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
			try manager.createDirectory(at: refused, withIntermediateDirectories: true)
			presence = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
		await writeView()
		await takeInInbox()
		watching = Task { [inboxPoll] in
			while !Task.isCancelled {
				try? await Task.sleep(for: inboxPoll)
				guard !Task.isCancelled else { return }
				await takeInInbox()
			}
		}
	}

	private func release() {
		isRunning = false
		scheduledWrite?.cancel()
		scheduledWrite = nil
		watching?.cancel()
		watching = nil
		presence = nil
		changedWhileWriting = false
	}

	private func hasWaitingFiles(in inbox: URL) -> Bool {
		let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path(percentEncoded: false))) ?? []
		return names.contains { $0.hasSuffix(".json") }
	}

	private func load(for budgetId: String) -> SnapshotChoices {
		defaults.data(forKey: Self.choicesKey(budgetId)).flatMap { try? JSONDecoder().decode(SnapshotChoices.self, from: $0) } ?? SnapshotChoices()
	}

	private func store(_ choices: SnapshotChoices) {
		guard let budgetId, let data = try? JSONEncoder().encode(choices) else { return }
		defaults.set(data, forKey: Self.choicesKey(budgetId))
	}

	static func onKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).on" }
	static func choicesKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).choices" }

	private static func asOf(_ date: Date) -> String {
		ShareWithAIModel.asOf(date)
	}
}
