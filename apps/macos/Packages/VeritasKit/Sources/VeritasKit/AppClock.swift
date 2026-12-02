import Foundation

/// The one place the app asks what time it is. Debug builds launched with
/// `-VeritasToday YYYY-MM-DD` read that day at noon instead, so UI tests
/// don't depend on the date they run on. Release builds always read the clock.
public struct AppClock: Sendable {
	public static let launchKey = "VeritasToday"

	public static let shared: AppClock = {
		#if DEBUG
		AppClock(defaults: .standard)
		#else
		AppClock(defaults: nil)
		#endif
	}()

	private let pinned: Date?

	public init(defaults: UserDefaults?) {
		pinned = defaults?.string(forKey: Self.launchKey)
			.flatMap { CivilDate.date($0, calendar: Calendar(identifier: .gregorian)) }
			.map { $0.addingTimeInterval(12 * 3600) }
	}

	public var now: Date { pinned ?? Date() }
}
