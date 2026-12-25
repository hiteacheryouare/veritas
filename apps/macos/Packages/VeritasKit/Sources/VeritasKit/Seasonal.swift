import Foundation
import VeritasCore

/// The seasonal layers in design/system.md §9. They decorate the sidebar header
/// and Wrapped on real dates in the person's time zone, and never touch a
/// budget date: they read their own clock, which "Pretend it's" can move.
public enum SeasonalLayer: String, CaseIterable, Identifiable, Sendable {
	case snow
	case newYear
	case autumnLeaves
	case halloween
	case budgetBirthday

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .snow: "Snow in December"
		case .newYear: "Fireworks for the New Year"
		case .autumnLeaves: "Leaves in Thanksgiving week"
		case .halloween: "A jack-o'-lantern coin on Halloween"
		case .budgetBirthday: "The budget's birthday"
		}
	}

	public var storageKey: String { "seasonal.\(rawValue)" }
}

/// Settings › Appearance › "Pretend it's", for seeing a layer on any day.
public enum PretendDay: String, CaseIterable, Identifiable, Sendable {
	case real
	case december
	case newYearsEve
	case newYearsDay
	case thanksgivingWeek
	case halloween
	case budgetBirthday

	public static let storageKey = "seasonal.pretend"
	/// `-VeritasPretendDate 2026-12-24` on launch; it wins over the setting.
	public static let argumentKey = "VeritasPretendDate"

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .real: "Real date"
		case .december: "December"
		case .newYearsEve: "New Year's Eve"
		case .newYearsDay: "New Year's Day"
		case .thanksgivingWeek: "Thanksgiving week"
		case .halloween: "Halloween"
		case .budgetBirthday: "Budget birthday"
		}
	}
}

public enum SeasonalCalendar {
	/// The layers whose dates include `date`. The budget birthday comes from the core.
	public static func layers(at date: Date, calendar: Calendar, budgetAge: UInt32?) -> Set<SeasonalLayer> {
		let parts = calendar.dateComponents([.year, .month, .day, .hour], from: date)
		guard let year = parts.year, let month = parts.month, let day = parts.day, let hour = parts.hour else { return [] }
		var layers: Set<SeasonalLayer> = []
		if month == 12 { layers.insert(.snow) }
		if (month == 12 && day == 31 && hour >= 18) || (month == 1 && day == 1) { layers.insert(.newYear) }
		if month == 10 && day == 31 { layers.insert(.halloween) }
		if let thursday = thanksgiving(year: year, calendar: calendar), month == 11, (thursday - 3...thursday + 3).contains(day) {
			layers.insert(.autumnLeaves)
		}
		if let budgetAge, budgetAge > 0 { layers.insert(.budgetBirthday) }
		return layers
	}

	/// The day of November that US Thanksgiving falls on: its fourth Thursday.
	public static func thanksgiving(year: Int, calendar: Calendar) -> Int? {
		var parts = DateComponents(year: year, month: 11, weekday: 5, weekdayOrdinal: 4)
		parts.calendar = calendar
		guard let date = calendar.date(from: parts) else { return nil }
		return calendar.component(.day, from: date)
	}

	/// The moment a pretend day stands for, in the person's time zone.
	public static func date(for pretend: PretendDay, now: Date, calendar: Calendar) -> Date {
		let year = calendar.component(.year, from: now)
		func at(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
			calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? now
		}
		switch pretend {
		case .real, .budgetBirthday: return now
		case .december: return at(12, 15)
		case .newYearsEve: return at(12, 31, hour: 20)
		case .newYearsDay: return at(1, 1)
		case .thanksgivingWeek: return at(11, thanksgiving(year: year, calendar: calendar) ?? 26)
		case .halloween: return at(10, 31)
		}
	}

	/// A `YYYY-MM-DD` launch argument, read as noon that day.
	public static func date(argument: String, calendar: Calendar) -> Date? {
		CivilDate.date(argument, calendar: calendar).flatMap { calendar.date(byAdding: .hour, value: 12, to: $0) }
	}
}

/// Which layers are switched on. Appearance › "Seasonal touches" is the
/// master switch, with one switch per layer under it.
public enum SeasonalSettings {
	public static let enabledKey = "seasonal.enabled"

	/// Regions mostly south of the equator, where December is summer, so snow starts off.
	static let southernRegions: Set<String> = [
		"AR", "AU", "BO", "BR", "BW", "CL", "FJ", "LS", "MG", "MU", "MW", "MZ", "NA", "NZ", "PE", "PY", "SZ", "UY", "ZA", "ZM", "ZW"
	]

	public static func isSouthern(region: String?) -> Bool {
		region.map { southernRegions.contains($0.uppercased()) } ?? false
	}

	public static func defaultIsOn(_ layer: SeasonalLayer, region: String?) -> Bool {
		layer == .snow ? !isSouthern(region: region) : true
	}

	public static func isOn(_ layer: SeasonalLayer, in defaults: UserDefaults = AppPreferences.store, region: String? = Locale.current.region?.identifier) -> Bool {
		guard defaults.object(forKey: enabledKey) as? Bool ?? true else { return false }
		return defaults.object(forKey: layer.storageKey) as? Bool ?? defaultIsOn(layer, region: region)
	}
}

/// What the seasonal layers show right now.
public struct SeasonalState: Equatable, Sendable {
	public let layers: Set<SeasonalLayer>
	/// The budget's age on its birthday, for the switcher's subtitle.
	public let budgetAge: UInt32?
	/// While the New Year layer is on, the year that is starting: its January's title sparkles.
	public let newYear: Int?
	/// The seasonal clock's day, `YYYY-MM-DD`.
	public let day: String
	/// Whether "Pretend it's" or the launch argument moved the clock.
	public let isPretend: Bool

	public static let none = SeasonalState(layers: [], budgetAge: nil)

	public init(layers: Set<SeasonalLayer>, budgetAge: UInt32?, newYear: Int? = nil, day: String = CivilDate.text(Date()), isPretend: Bool = false) {
		self.layers = layers
		self.budgetAge = budgetAge
		self.newYear = layers.contains(.newYear) ? newYear : nil
		self.day = day
		self.isPretend = isPretend
	}

	/// What a one-time effect records once it has played, so it plays once per
	/// event: the New Year by the year starting (Dec 31's evening and Jan 1 are
	/// one event), the rest by day. A pretend clock records apart from the real
	/// one, so previewing never uses up the real event. `nil` while the layer is off.
	public func marker(for layer: SeasonalLayer) -> String? {
		guard layers.contains(layer) else { return nil }
		let event = layer == .newYear ? newYear.map(String.init) : day
		return event.map { isPretend ? "pretend \($0)" : $0 }
	}

	/// Whether a budget month is the January that is starting.
	public func sparkles(year: Int32, month: UInt32) -> Bool {
		newYear == Int(year) && month == 1
	}

	/// The real clock, unless a launch argument or "Pretend it's" moves it.
	/// Only the layers read this date; the budget's own today is `AppClock`.
	public static func resolve(
		now: Date = Date(),
		calendar: Calendar = .current,
		budgetAge: UInt32?,
		defaults: UserDefaults = AppPreferences.store,
		argument: String? = UserDefaults.standard.string(forKey: PretendDay.argumentKey),
		region: String? = Locale.current.region?.identifier
	) -> SeasonalState {
		let pretend = defaults.string(forKey: PretendDay.storageKey).flatMap(PretendDay.init(rawValue:)) ?? .real
		let date = argument.flatMap { SeasonalCalendar.date(argument: $0, calendar: calendar) }
			?? SeasonalCalendar.date(for: pretend, now: now, calendar: calendar)
		let age = pretend == .budgetBirthday ? max(budgetAge ?? 1, 1) : budgetAge
		let layers = SeasonalCalendar.layers(at: date, calendar: calendar, budgetAge: age)
			.filter { SeasonalSettings.isOn($0, in: defaults, region: region) }
		let parts = calendar.dateComponents([.year, .month], from: date)
		let newYear = parts.year.map { $0 + (parts.month == 12 ? 1 : 0) }
		return SeasonalState(
			layers: layers,
			budgetAge: layers.contains(.budgetBirthday) ? age : nil,
			newYear: newYear,
			day: CivilDate.text(date, calendar: calendar),
			isPretend: argument != nil || pretend != .real
		)
	}
}

public enum SeasonalWords {
	public static let masterTitle = "Seasonal touches"
	public static let pretendTitle = "Pretend it's"

	public static func birthday(_ age: UInt32) -> String {
		age == 1 ? "One year old today" : "\(age) years old today"
	}
}

/// Settings › Celebrations & nudges keeps one switch per celebration
/// (design/system.md §9). All assigned keeps its older key.
public enum Celebrations {
	public static let monthCoveredKey = "celebrate.monthCovered"
	public static let monthCoveredTitle = "Glow when an overspent envelope is covered"
	public static let goalReachedKey = "celebrate.goalReached"
	public static let goalReachedTitle = "Celebrate when a goal is reached"

	/// The small burst from a goal's ring (design/motion.md, Goal reached).
	public static let goalReachedPieces = 40

	/// CEL-3: only the change from active into reached, never a card that opens already reached.
	public static func goalReached(from old: GoalState, to new: GoalState) -> Bool {
		old == .active && new == .reached
	}

	/// The one decision behind the ring's `settle`, the check's growth and the
	/// burst: all three play together, or the ring closes plainly.
	public static func goalReachedPlays(
		from old: GoalState,
		to new: GoalState,
		isOn: Bool,
		reduceMotion: Bool,
		isOwnEdit: @autoclosure () -> Bool
	) -> Bool {
		goalReached(from: old, to: new) && isOn && !reduceMotion && isOwnEdit()
	}

	/// CEL-3: the person's own actions that can reach a goal. Undo, redo,
	/// imports, sync, reconciling, deleting and the daily run never celebrate.
	public static func mayReachGoal(after command: Command) -> Bool {
		switch command {
		case .setBudget, .moveBudget, .coverOverspending, .assignToUnderfunded, .fundGoalsMonthly,
			.addTransaction, .editTransaction, .saveTransactionWithEnvelope, .duplicateTransaction, .makeTransfer, .payBill, .postBillNow, .recordLoanPayment:
			true
		default:
			false
		}
	}
}
