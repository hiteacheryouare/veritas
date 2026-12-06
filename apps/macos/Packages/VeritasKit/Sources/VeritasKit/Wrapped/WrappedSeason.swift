import Foundation
import VeritasCore

/// When Wrapped is on offer. The current year's Wrapped (year to date) opens
/// only in December; every other time the archive lists finished years, which
/// from January 1 includes the year just ended. The day comes from the app's
/// clock (`WorkspaceModel.today()`), so a test pins it with `AppClock`.
public struct WrappedSeason: Equatable, Sendable {
	public let today: String
	public let thisYear: Int32
	public let isDecember: Bool

	public init(today: String) {
		self.today = today
		let month = Month(date: today)
		thisYear = month?.year ?? 0
		isDecember = month?.month == 12
	}

	public static var current: WrappedSeason { WrappedSeason(today: WorkspaceModel.today()) }

	/// The core's years with data, newest first, narrowed to the ones on offer.
	public func offered(_ yearsWithData: [Int32]) -> [Int32] {
		yearsWithData
			.filter { isDecember ? $0 <= thisYear : $0 < thisYear }
			.sorted(by: >)
	}

	public func isArchived(_ year: Int32) -> Bool { year < thisYear }

	/// The year the December story opens on, when there is data for it.
	public func openYear(in offered: [Int32]) -> Int32? {
		isDecember && offered.contains(thisYear) ? thisYear : nil
	}
}
