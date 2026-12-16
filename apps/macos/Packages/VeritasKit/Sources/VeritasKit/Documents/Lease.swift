import Foundation

/// The small file beside an open document that says which Mac has it open
/// (D85 section 4, Ryan 2026-12-14). Sync delay makes it advisory only: the
/// every-save generation check is the real guard.
public struct Lease: Codable, Hashable, Sendable {
	/// The Mac's name, for the prompt only: two Macs can share a name.
	public var device: String
	/// Which Mac it is, from `DeviceID`.
	public var deviceID: String
	public var budgetID: String
	/// When that Mac opened it.
	public var since: Date
	/// Rewritten every 60 seconds while it stays open.
	public var heartbeat: Date

	public init(device: String, deviceID: String, budgetID: String, since: Date, heartbeat: Date) {
		self.device = device
		self.deviceID = deviceID
		self.budgetID = budgetID
		self.since = since
		self.heartbeat = heartbeat
	}

	public static let heartbeatInterval: TimeInterval = 60
	/// A lease this old was left by a Mac that crashed or lost its disk.
	public static let staleAfter: TimeInterval = 600

	public static func url(for document: URL) -> URL {
		document.deletingLastPathComponent().appending(path: ".\(document.lastPathComponent).lease")
	}

	public func isStale(at now: Date) -> Bool {
		now.timeIntervalSince(heartbeat) >= Self.staleAfter
	}

	/// What an open does with the lease it finds: a stale one is removed,
	/// one from this device or for another budget is no one else's, and a
	/// fresh one from another Mac is the one to ask about.
	public static func blocking(at document: URL, budgetID: String, deviceID: String, now: Date, files: any DocumentFiles) -> Lease? {
		let url = url(for: document)
		guard let data = files.contents(of: url), let lease = try? decoder.decode(Lease.self, from: data) else { return nil }
		if lease.isStale(at: now) {
			files.remove(url)
			return nil
		}
		guard lease.deviceID != deviceID, lease.budgetID == budgetID else { return nil }
		return lease
	}

	static let encoder: JSONEncoder = {
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		encoder.outputFormatting = [.sortedKeys]
		return encoder
	}()

	static let decoder: JSONDecoder = {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return decoder
	}()
}

/// What the lease reads the time from and waits on. Tests pass one they move by hand.
/// This Mac's own id for leases, made once and kept beside the working
/// copies, which never sync.
public enum DeviceID {
	public static func stored(in folder: URL) -> String {
		let file = folder.appending(path: "DeviceID")
		if let id = read(file) { return id }
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let made = folder.appending(path: "DeviceID-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: made) }
		// A link never replaces a file, so two windows starting at once agree on the first id.
		if (try? UUID().uuidString.write(to: made, atomically: true, encoding: .utf8)) != nil {
			_ = link(made.path(percentEncoded: false), file.path(percentEncoded: false))
		}
		return read(file) ?? UUID().uuidString
	}

	private static func read(_ file: URL) -> String? {
		let id = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
		return id?.isEmpty == false ? id : nil
	}
}

public struct LeaseClock: Sendable {
	public let now: @Sendable () -> Date
	public let sleep: @Sendable (Date) async throws -> Void

	public init(now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Date) async throws -> Void) {
		self.now = now
		self.sleep = sleep
	}

	public static let system = LeaseClock(now: { Date() }, sleep: { due in
		try await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)))
	})
}

/// What a folder presenter reports about the folder's items.
public enum FolderEvent: Hashable, Sendable {
	case changed(URL)
	case moved(from: URL, to: URL)
}

public protocol FolderWatch: Sendable {
	func cancel()
}

/// Watches a granted folder. The app uses an `NSFilePresenter`; tests fire
/// events by hand.
public protocol FolderWatching: Sendable {
	func watch(_ folder: URL, _ report: @escaping @Sendable (FolderEvent) -> Void) -> any FolderWatch
}

public struct SystemFolderWatching: FolderWatching {
	public init() {}

	public func watch(_ folder: URL, _ report: @escaping @Sendable (FolderEvent) -> Void) -> any FolderWatch {
		let presenter = FolderPresenter(folder: folder, report: report)
		NSFileCoordinator.addFilePresenter(presenter)
		return presenter
	}
}

private final class FolderPresenter: NSObject, NSFilePresenter, FolderWatch, @unchecked Sendable {
	let presentedItemURL: URL?
	let presentedItemOperationQueue: OperationQueue
	private let report: @Sendable (FolderEvent) -> Void

	init(folder: URL, report: @escaping @Sendable (FolderEvent) -> Void) {
		presentedItemURL = folder
		let queue = OperationQueue()
		queue.maxConcurrentOperationCount = 1
		presentedItemOperationQueue = queue
		self.report = report
	}

	func cancel() {
		NSFileCoordinator.removeFilePresenter(self)
	}

	func presentedSubitemDidAppear(at url: URL) {
		report(.changed(url))
	}

	func presentedSubitemDidChange(at url: URL) {
		report(.changed(url))
	}

	func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
		report(.moved(from: oldURL, to: newURL))
	}
}
