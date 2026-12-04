import Foundation
import Synchronization

/// The one place the app asks what time it is. A UI-test launch pins a day
/// with `pin(day:)` so tests don't depend on the date they run on. Nothing
/// else pins it, so every other launch reads the clock.
public struct AppClock: Sendable {
	private static let current = Mutex(AppClock(day: nil))

	@TaskLocal public static var override: AppClock?

	public static var shared: AppClock { override ?? current.withLock { $0 } }

	public static func pin(day: String) {
		current.withLock { $0 = AppClock(day: day) }
	}

	private let pinned: Date?

	public init(day: String?) {
		pinned = day
			.flatMap { CivilDate.date($0, calendar: Calendar(identifier: .gregorian)) }
			.map { $0.addingTimeInterval(12 * 3600) }
	}

	public var now: Date { pinned ?? Date() }
}
