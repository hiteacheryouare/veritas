import Foundation
import Observation
import VeritasCore

/// Magic Money (D87 phase 3): whether AI apps on this Mac may
/// read the open budget, what they are shown, and the folder the helper reads.
/// The core writes everything in the folder; this model decides when.
@MainActor
@Observable
public final class BridgeModel {
	public nonisolated static let sharedFolder = "Library/Application Support/Veritas Bridge"
	public nonisolated static let helperName = "veritas-mcp"
	public nonisolated static var bundledHelper: URL {
		Bundle.main.bundleURL.appending(path: "Contents/MacOS/\(helperName)")
	}

	/// `sharedFolder` in the person's real home, which both sandboxes reach
	/// through their entitlements. `homeDirectoryForCurrentUser` would be the
	/// app's own container. A Debug build keeps to `debug/` inside it, so a test
	/// run killed before it cleans up never leaves a budget AI apps can see.
	public nonisolated static var sharedRoot: URL? {
		guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
		var root = URL(filePath: String(cString: home), directoryHint: .isDirectory)
			.appending(path: sharedFolder, directoryHint: .isDirectory)
		#if DEBUG
		root.append(path: "debug", directoryHint: .isDirectory)
		#endif
		return root.appending(path: "bridge", directoryHint: .isDirectory)
	}

	public private(set) var budgetId: String?
	public private(set) var isOn = false
	public private(set) var isTurningOn = false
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
	/// Called when the core refuses the inbox because the budget turned read-only
	/// before the window heard, so the window can say so.
	@ObservationIgnored public var onReadOnly: (@MainActor (ReadOnlyKind) -> Void)?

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
	/// `becameReadOnly` is waiting for work in flight while it still holds the lock.
	@ObservationIgnored private var isLettingGo = false
	@ObservationIgnored private var coreSaysReadOnly = false

	public init(
		session: any BudgetSession,
		root: URL?,
		defaults: UserDefaults = .standard,
		debounce: Duration = .seconds(1),
		inboxPoll: Duration = .seconds(2),
		helper: URL = BridgeModel.bundledHelper,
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

	public var canTurnOn: Bool { folder != nil && canWrite }

	/// Why access can't be turned on, or `nil` when it can or already is.
	public var unavailableReason: String? {
		if budgetId == nil { return "Save this budget first, so AI apps can find it." }
		if root == nil { return "This copy of Veritas can't share a folder with AI apps." }
		if !isOn, !canWrite { return Self.readOnlyProblem }
		return nil
	}

	public var configSnippet: String? {
		guard let budgetId else { return nil }
		return try? bridgeConfigSnippet(helperPath: helper.path(percentEncoded: false), budgetId: budgetId)
	}

	/// The setup as a prompt an AI app can follow itself, from the same snippet.
	public var setupPrompt: String? {
		guard let budgetId, let snippet = configSnippet, let serverName = Self.serverName(in: snippet) else { return nil }
		return MagicMoneyWords.setupPrompt(serverName: serverName, command: helper.path(percentEncoded: false), budgetId: budgetId, snippet: snippet)
	}

	static func serverName(in snippet: String) -> String? {
		let object = try? JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any]
		return (object?["mcpServers"] as? [String: Any])?.keys.first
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
		isTurningOn = true
		defer { isTurningOn = false }
		await engage()
		if isEngaged {
			defaults.set(true, forKey: Self.onKey(budgetId))
		} else {
			isOn = false
		}
	}

	/// Works whether or not this window is sharing, read-only included, unless
	/// another window holds the budget: that window turns it off.
	public func turnOff() async {
		guard let budgetId, let folder, isOn else { return }
		let path = folder.path(percentEncoded: false)
		if presence == nil {
			do {
				presence = try hold(folder)
			} catch {
				problem = Self.presenceProblem(error)
				return
			}
		}
		isOn = false
		defaults.set(false, forKey: Self.onKey(budgetId))
		access = []
		problem = nil
		stopWork()
		await finishWorkInFlight()
		defer { presence = nil }
		do {
			try removeBridgeFolder(folder: path)
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
	}

	/// The window became read-only while it shared the budget: stop writing the
	/// view and taking in proposals, take the view away, and let go of the
	/// budget so another window can share it. The setting stays on, so it starts
	/// again once the window can change the budget, including while this waits.
	public func becameReadOnly() async {
		guard isOn, isEngaged else { return }
		isLettingGo = true
		defer { isLettingGo = false }
		stopWork()
		await finishWorkInFlight()
		guard isOn, let folder else { return }
		if canWrite {
			await engage()
			return
		}
		do {
			try removeBridgeView(folder: folder.path(percentEncoded: false))
			problem = Self.readOnlyProblem
		} catch {
			problem = ErrorPresentation.coreMessage(error)
		}
		presence = nil
	}

	/// The window can change the budget again. While `becameReadOnly` is still
	/// waiting, it sees this and shares again itself, keeping the lock it holds.
	public func becameWritable() async {
		coreSaysReadOnly = false
		guard isOn, !isEngaged, !isLettingGo else { return }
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
		let read = (try? bridgeAccess(folder: folder.path(percentEncoded: false), limit: 20)) ?? []
		if read != access { access = read }
	}

	public func writeView() async {
		scheduledWrite = nil
		if isOn, isEngaged, !canWrite {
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
		if isOn, isEngaged, !canWrite {
			await becameReadOnly()
			return
		}
		// One pass at a time: turning read-only waits for the one in flight and knows of no other.
		if let inFlightIngest {
			_ = await inFlightIngest.result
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
			if case .readOnly(let kind) = ErrorPresentation(error) {
				coreSaysReadOnly = true
				onReadOnly?(kind)
				await becameReadOnly()
			} else {
				problem = ErrorPresentation.coreMessage(error)
			}
		}
	}

	private var canWrite: Bool { isWritable() && !coreSaysReadOnly }
	private var isActive: Bool { isOn && isEngaged && canWrite }

	private func finishWorkInFlight() async {
		inFlightWrite?.cancel()
		inFlightIngest?.cancel()
		_ = await inFlightWrite?.result
		_ = await inFlightIngest?.result
	}

	private func engage() async {
		guard !isEngaged, let folder, let inbox, let refused else { return }
		guard canWrite else {
			problem = Self.readOnlyProblem
			return
		}
		if presence == nil {
			do {
				presence = try hold(folder)
			} catch {
				problem = Self.presenceProblem(error)
				return
			}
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

	private func hold(_ folder: URL) throws -> BridgePresence {
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		return try holdBridgePresence(folder: folder.path(percentEncoded: false))
	}

	static func presenceProblem(_ error: any Error) -> String {
		switch error {
		case FfiError.ReadOnly(.openElsewhere): sharedElsewhereProblem
		case let error as CocoaError where error.code == .fileWriteNoPermission: blockedProblem
		case let error as CocoaError where error.code == .fileWriteFileExists: occupiedProblem
		case is FfiError: ErrorPresentation.coreMessage(error)
		default: unreachableProblem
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

	static let readOnlyProblem = "AI apps can't use this budget while it's read-only."
	static let sharedElsewhereProblem = "Another Veritas window is already sharing this budget with AI apps. Close that window to share it from this one."
	static let blockedProblem = "AI apps can't reach this budget right now because macOS blocked the shared folder."
	static let occupiedProblem = "AI apps can't reach this budget because a file sits where its folder should be, in Application Support › Veritas Bridge › bridge. Move that file, then turn access back on."
	static let unreachableProblem = "AI apps can't reach this budget right now because we couldn't set up its folder in Application Support › Veritas Bridge."

	public nonisolated static func onKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).on" }
	static func choicesKey(_ budgetId: String) -> String { "ai.bridge.\(budgetId).choices" }

	private static func asOf(_ date: Date) -> String {
		ShareWithAIModel.asOf(date)
	}
}
