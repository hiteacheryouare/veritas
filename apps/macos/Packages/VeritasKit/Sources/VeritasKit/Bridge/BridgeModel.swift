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
	/// Whether this window runs the bridge: it is writable and holds the budget's presence lock.
	public private(set) var isEngaged = false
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
	@ObservationIgnored private let isWritable: @MainActor () -> Bool
	@ObservationIgnored private var presence: BridgePresence?
	@ObservationIgnored private var scheduledWrite: Task<Void, Never>?
	@ObservationIgnored private var watching: Task<Void, Never>?
	@ObservationIgnored private var inFlightWrite: Task<Void, any Error>?
	@ObservationIgnored private var inFlightIngest: Task<BridgeIngest, any Error>?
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
		now: @escaping @Sendable () -> Date = { AppClock.shared.now },
		isWritable: @escaping @MainActor () -> Bool = { true }
	) {
		self.session = session
		self.root = root
		self.defaults = defaults
		self.debounce = debounce
		self.inboxPoll = inboxPoll
		self.helper = helper
		self.today = today
		self.now = now
		self.isWritable = isWritable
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
		isOn = true
		await engage()
		if isEngaged {
			defaults.set(true, forKey: Self.onKey(budgetId))
		} else {
			isOn = false
		}
	}

	public func turnOff() async {
		guard let budgetId, let folder, isOn, isEngaged else { return }
		isOn = false
		defaults.set(false, forKey: Self.onKey(budgetId))
		access = []
		problem = nil
		stopWork()
		inFlightWrite?.cancel()
		inFlightIngest?.cancel()
		_ = await inFlightWrite?.result
		_ = await inFlightIngest?.result
		presence = nil
		do {
			try removeBridgeFolder(folder: folder.path(percentEncoded: false))
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
	}

	/// The window became read-only while it shared the budget: stop writing the
	/// view and taking in proposals, and let go of the budget so another window
	/// can share it. The setting stays on, so it starts again once the window
	/// can change the budget.
	public func becameReadOnly() async {
		guard isOn, isEngaged else { return }
		stopWork()
		inFlightWrite?.cancel()
		inFlightIngest?.cancel()
		_ = await inFlightWrite?.result
		_ = await inFlightIngest?.result
		presence = nil
		problem = Self.readOnlyProblem
	}

	/// The window can change the budget again.
	public func becameWritable() async {
		guard isOn, !isEngaged else { return }
		await engage()
	}

	/// The window closes or another budget opens: nothing stays held, and the folder stays as it is.
	public func stop() {
		stopWork()
		presence = nil
	}

	/// A change was committed: the view is written again, once per debounce interval at most.
	public func noteChange() {
		guard isOn, isEngaged else { return }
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
		if isOn, isEngaged, !isWritable() {
			await becameReadOnly()
			return
		}
		guard isActive, let folder else { return }
		guard !isWriting else {
			changedWhileWriting = true
			return
		}
		isWriting = true
		defer { isWriting = false }
		let options = choices.options()
		let today = today()
		let asOf = Self.asOf(now())
		let write = Task { [session] in
			try await session.writeBridgeView(folder: folder, options: options, today: today, asOf: asOf)
		}
		inFlightWrite = write
		let result = await write.result
		inFlightWrite = nil
		guard isOn else {
			if !isEngaged { try? removeBridgeFolder(folder: folder.path(percentEncoded: false)) }
			return
		}
		guard isEngaged else { return }
		switch result {
		case .success: problem = nil
		case .failure(let error): problem = ErrorPresentation.coreMessage(error)
		}
		refreshAccess()
		if changedWhileWriting {
			changedWhileWriting = false
			noteChange()
		}
	}

	public func takeInInbox() async {
		if isOn, isEngaged, !isWritable() {
			await becameReadOnly()
			return
		}
		guard isActive, let inbox, let refused, hasWaitingFiles(in: inbox) else { return }
		let ingest = Task { [session] in
			try await session.ingestBridgeInbox(inbox: inbox, refused: refused)
		}
		inFlightIngest = ingest
		let result = await ingest.result
		inFlightIngest = nil
		guard isActive else { return }
		switch result {
		case .success(let taken):
			problem = nil
			guard taken.taken + taken.refused > 0 else { return }
			await onIngested?()
			await writeView()
		case .failure(let error):
			problem = ErrorPresentation.coreMessage(error)
		}
	}

	private var isActive: Bool { isOn && isEngaged && isWritable() }

	private func engage() async {
		guard let folder, let inbox, let refused else { return }
		guard isWritable() else {
			problem = Self.readOnlyProblem
			return
		}
		do {
			presence = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		} catch {
			problem = Self.sharedElsewhereProblem
			return
		}
		do {
			let manager = FileManager.default
			try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
			try manager.createDirectory(at: refused, withIntermediateDirectories: true)
		} catch {
			presence = nil
			problem = ErrorPresentation.coreMessage(error)
			return
		}
		problem = nil
		isEngaged = true
		await writeView()
		await takeInInbox()
		guard isEngaged else { return }
		watching = Task { [inboxPoll] in
			while !Task.isCancelled {
				try? await Task.sleep(for: inboxPoll)
				guard !Task.isCancelled else { return }
				await takeInInbox()
			}
		}
	}

	private func stopWork() {
		isEngaged = false
		scheduledWrite?.cancel()
		scheduledWrite = nil
		watching?.cancel()
		watching = nil
		changedWhileWriting = false
	}

	private func hasWaitingFiles(in inbox: URL) -> Bool {
		let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path(percentEncoded: false))) ?? []
		return names.contains { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
	}

	private func load(for budgetId: String) -> SnapshotChoices {
		defaults.data(forKey: Self.choicesKey(budgetId)).flatMap { try? JSONDecoder().decode(SnapshotChoices.self, from: $0) } ?? SnapshotChoices()
	}

	private func store(_ choices: SnapshotChoices) {
		guard let budgetId, let data = try? JSONEncoder().encode(choices) else { return }
		defaults.set(data, forKey: Self.choicesKey(budgetId))
	}

	static let readOnlyProblem = "AI apps can't use this budget while it is read-only."
	static let sharedElsewhereProblem = "Another Veritas window is sharing this budget with AI apps."

	static func onKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).on" }
	static func choicesKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).choices" }

	private static func asOf(_ date: Date) -> String {
		ShareWithAIModel.asOf(date)
	}
}
