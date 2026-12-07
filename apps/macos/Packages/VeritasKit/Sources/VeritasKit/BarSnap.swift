import Foundation
import VeritasCore

/// When an envelope's drain bar glows once: the envelope in the month on
/// screen stops being overspent, which says the cover or assignment worked.
/// Moving to another month never counts.
public enum BarSnap {
	public struct Reading: Equatable, Sendable {
		public let month: Month
		public let overspent: Bool

		public init(month: Month, overspent: Bool) {
			self.month = month
			self.overspent = overspent
		}
	}

	public static func plays(from old: Reading, to new: Reading) -> Bool {
		old.month == new.month && old.overspent && !new.overspent
	}
}
