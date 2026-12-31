import Foundation
import VeritasCore

extension TimeZone {
	/// Every offset from UTC since 2015, before Actual kept the moment an account was reconciled.
	func offsets(through end: Date) -> [TimeZoneOffset] {
		var found: [TimeZoneOffset] = []
		var next: Date? = Date(timeIntervalSince1970: 1_420_070_400)
		while let from = next, from <= end {
			found.append(TimeZoneOffset(fromMs: Int64(from.timeIntervalSince1970 * 1000), seconds: Int32(secondsFromGMT(for: from))))
			next = nextDaylightSavingTimeTransition(after: from)
		}
		return found
	}
}
