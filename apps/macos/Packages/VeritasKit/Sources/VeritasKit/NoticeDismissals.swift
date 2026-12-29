import CryptoKit
import Foundation
import Observation

/// The notices a person closed in one budget's window (design/layouts.md §9). A dismissal
/// belongs to one message: the same notice with something new to say shows again.
@MainActor
@Observable
public final class NoticeDismissals {
	public enum Lasts: Sendable {
		/// Until the budget closes.
		case thisOpening
		/// Until the notice has something new to say.
		case untilItChanges
		/// Until the budget next opens, and for good once it has been closed this many times.
		case openings(Int)
	}

	public static let backup = "backupBanner"
	public static let backupFolderUnavailable = "backupFolderUnavailableBanner"
	public static let schedules = "scheduleBanner"
	public static let lostInterest = "lostInterestBanner"
	public static let snapshots = "snapshotBanner"

	private var closedNow: [String: String] = [:]
	private var kept: [String: String]
	@ObservationIgnored private let save: ([String: String]) -> Void

	init(kept: [String: String], save: @escaping ([String: String]) -> Void) {
		self.kept = kept
		self.save = save
	}

	public func hides(_ id: String, saying message: String) -> Bool {
		let fingerprint = Self.fingerprint(message)
		return closedNow[id] == fingerprint || kept[id] == fingerprint
	}

	public func dismiss(_ id: String, saying message: String, lasts: Lasts) {
		let fingerprint = Self.fingerprint(message)
		closedNow[id] = fingerprint
		switch lasts {
		case .thisOpening:
			return
		case .untilItChanges:
			kept[id] = fingerprint
		case .openings(let limit):
			let times = "\(id).times"
			let count = (kept[times].flatMap { Int($0) } ?? 0) + 1
			kept[times] = String(count)
			if count >= limit { kept[id] = fingerprint }
		}
		save(kept)
	}

	/// Shows a closed notice again, or forgets it once its problem is solved.
	public func restore(_ id: String) {
		closedNow[id] = nil
		guard kept[id] != nil || kept["\(id).times"] != nil else { return }
		kept[id] = nil
		kept["\(id).times"] = nil
		save(kept)
	}

	/// A message can name accounts and files, so what is stored can't be read back.
	private static func fingerprint(_ message: String) -> String {
		SHA256.hash(data: Data(message.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
	}
}
