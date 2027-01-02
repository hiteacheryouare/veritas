import Foundation
import VeritasCore

/// The seasonal touches in design/system.md §9, each with its own switch. They
/// decorate the sidebar header, the month's title and Wrapped's row on real dates
/// in the person's time zone, and never touch a budget date: they read their own
/// clock, which "Pretend it's" can move.
public enum SeasonalLayer: String, CaseIterable, Identifiable, Sendable {
	case newYear
	case autumnLeaves
	case halloween
	/// December: the snowflake coin and the frost.
	case snow
	case wrappedRibbon
	case independenceDay
	case seasonStart
	case monthEnd
	case budgetBirthday
	case christmas
	case hanukkah
	case eid

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .newYear: "The year rolling over in January"
		case .autumnLeaves: "Leaves falling in October and November"
		case .halloween: "A jack-o'-lantern coin on Halloween"
		case .snow: "A snowflake coin and frost in December"
		case .wrappedRibbon: "A ribbon on Reports when this year's Wrapped opens"
		case .independenceDay: "A firework coin on July 4"
		case .seasonStart: "A new coin on the first day of each season"
		case .monthEnd: "A turned-up corner on the last day of the month"
		case .budgetBirthday: "The budget's birthday"
		case .christmas: "A tree coin on Christmas"
		case .hanukkah: "A dreidel coin during Hanukkah"
		case .eid: "A crescent coin on Eid"
		}
	}

	public var storageKey: String { "seasonal.\(rawValue)" }
}

public enum Season: String, CaseIterable, Sendable {
	case spring, summer, autumn, winter

	public var opposite: Season {
		switch self {
		case .spring: .autumn
		case .summer: .winter
		case .autumn: .spring
		case .winter: .summer
		}
	}
}

public enum CoinSide: Equatable, Hashable, Sendable {
	case year(Int)
	case pumpkin, firework, snowflake
	case tree, dreidel, crescent
	case season(Season)
}

/// Settings › Appearance › "Pretend it's", for seeing a touch on any day.
public enum PretendDay: String, CaseIterable, Identifiable, Sendable {
	case real
	case newYearsDay
	case firstDayOfSpring
	case firstDayOfSummer
	case independenceDay
	case firstDayOfAutumn
	case autumn
	case halloween
	case december
	case firstDayOfWinter
	case lastDayOfMonth
	case budgetBirthday
	case christmas
	case hanukkah
	case eid

	public static let storageKey = "seasonal.pretend"
	/// `-VeritasPretendDate 2026-12-24` on launch; it wins over the setting.
	public static let argumentKey = "VeritasPretendDate"

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .real: "Real date"
		case .newYearsDay: "New Year's Day"
		case .firstDayOfSpring: "First day of spring"
		case .firstDayOfSummer: "First day of summer"
		case .independenceDay: "July 4"
		case .firstDayOfAutumn: "First day of autumn"
		case .autumn: "October"
		case .halloween: "Halloween"
		case .december: "December"
		case .firstDayOfWinter: "First day of winter"
		case .lastDayOfMonth: "Last day of the month"
		case .budgetBirthday: "Budget birthday"
		case .christmas: "Christmas"
		case .hanukkah: "Hanukkah"
		case .eid: "Eid"
		}
	}

	/// The touch this day is for. A day whose touch is off has nothing to show.
	public var layer: SeasonalLayer? {
		switch self {
		case .real: nil
		case .newYearsDay: .newYear
		case .firstDayOfSpring, .firstDayOfSummer, .firstDayOfAutumn, .firstDayOfWinter: .seasonStart
		case .independenceDay: .independenceDay
		case .autumn: .autumnLeaves
		case .halloween: .halloween
		case .december: .snow
		case .lastDayOfMonth: .monthEnd
		case .budgetBirthday: .budgetBirthday
		case .christmas: .christmas
		case .hanukkah: .hanukkah
		case .eid: .eid
		}
	}

	var season: Season? {
		switch self {
		case .firstDayOfSpring: .spring
		case .firstDayOfSummer: .summer
		case .firstDayOfAutumn: .autumn
		case .firstDayOfWinter: .winter
		default: nil
		}
	}
}

public enum SeasonalCalendar {
	/// The touches whose dates include `date`, before any switch. The budget birthday comes from the core.
	public static func layers(at date: Date, calendar: Calendar, budgetAge: UInt32?, isSouthern: Bool = false) -> Set<SeasonalLayer> {
		let parts = calendar.dateComponents([.month, .day, .hour], from: date)
		guard let month = parts.month, let day = parts.day, let hour = parts.hour else { return [] }
		var layers: Set<SeasonalLayer> = []
		if month == 1 { layers.insert(.newYear) }
		if month == 7, day == 4 { layers.insert(.independenceDay) }
		if month == 10 || month == 11 { layers.insert(.autumnLeaves) }
		if month == 10, day == 31 { layers.insert(.halloween) }
		if month == 12 { layers.formUnion([.snow, .wrappedRibbon]) }
		if month == 12, day == 25 { layers.insert(.christmas) }
		if isHanukkah(date, hour: hour, calendar: calendar) { layers.insert(.hanukkah) }
		if isEid(date, calendar: calendar) { layers.insert(.eid) }
		if season(startingOn: date, calendar: calendar, isSouthern: isSouthern) != nil { layers.insert(.seasonStart) }
		if calendar.range(of: .day, in: .month, for: date)?.last == day { layers.insert(.monthEnd) }
		if let budgetAge, budgetAge > 0 { layers.insert(.budgetBirthday) }
		return layers
	}

	/// The eight days of Hanukkah, and the evening it starts.
	static func isHanukkah(_ date: Date, hour: Int, calendar: Calendar) -> Bool {
		let hebrew = sibling(.hebrew, of: calendar)
		func isDay(_ date: Date) -> Bool {
			(0..<8).contains { back in
				guard let day = calendar.date(byAdding: .day, value: -back, to: date) else { return false }
				let parts = hebrew.dateComponents([.month, .day], from: day)
				return parts.month == 3 && parts.day == 25
			}
		}
		if isDay(date) { return true }
		guard hour >= 17, let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return false }
		return isDay(tomorrow)
	}

	/// Eid al-Fitr and Eid al-Adha, by the Umm al-Qura calendar.
	static func isEid(_ date: Date, calendar: Calendar) -> Bool {
		let parts = sibling(.islamicUmmAlQura, of: calendar).dateComponents([.month, .day], from: date)
		return (parts.month == 10 && parts.day == 1) || (parts.month == 12 && parts.day == 10)
	}

	private static func sibling(_ identifier: Calendar.Identifier, of calendar: Calendar) -> Calendar {
		var other = Calendar(identifier: identifier)
		other.timeZone = calendar.timeZone
		return other
	}

	/// The season whose equinox or solstice falls on this day in the person's time zone.
	public static func season(startingOn date: Date, calendar: Calendar, isSouthern: Bool) -> Season? {
		let year = calendar.component(.year, from: date)
		return Season.allCases.first { calendar.isDate(start(of: $0, year: year), inSameDayAs: date) }
			.map { isSouthern ? $0.opposite : $0 }
	}

	/// The moment the March equinox (`.spring`), June solstice, September equinox or December
	/// solstice happens, to the minute: Meeus, Astronomical Algorithms, chapter 27, for 2000 to 3000.
	static func start(of season: Season, year: Int) -> Date {
		let y = Double(year - 2000) / 1000
		let mean = switch season {
		case .spring: 2_451_623.80984 + y * (365_242.37404 + y * (0.05169 - y * (0.00411 + y * 0.00057)))
		case .summer: 2_451_716.56767 + y * (365_241.62603 + y * (0.00325 + y * (0.00888 - y * 0.00030)))
		case .autumn: 2_451_810.21715 + y * (365_242.01767 - y * (0.11575 - y * (0.00337 + y * 0.00078)))
		case .winter: 2_451_900.05952 + y * (365_242.74049 - y * (0.06223 + y * (0.00823 - y * 0.00032)))
		}
		let centuries = (mean - 2_451_545) / 36_525
		let turn = (35_999.373 * centuries - 2.47) * .pi / 180
		let sway = solarTerms.reduce(0) { $0 + $1.size * cos(($1.phase + $1.rate * centuries) * .pi / 180) }
		let day = mean + 0.00001 * sway / (1 + 0.0334 * cos(turn) + 0.0007 * cos(2 * turn))
		// Dynamical time runs about 70 seconds ahead of the clock this century.
		return Date(timeIntervalSince1970: (day - 2_440_587.5) * 86_400 - 70)
	}

	private static let solarTerms: [(size: Double, phase: Double, rate: Double)] = [
		(485, 324.96, 1934.136), (203, 337.23, 32964.467), (199, 342.08, 20.186), (182, 27.85, 445_267.112), (156, 73.14, 45036.886), (136, 171.52, 22518.443),
		(77, 222.54, 65928.934), (74, 296.72, 3034.906), (70, 243.58, 9037.513), (58, 119.81, 33718.147), (52, 297.17, 150.678), (50, 21.02, 2281.226),
		(45, 247.54, 29929.562), (44, 325.15, 31555.956), (29, 60.93, 4443.417), (18, 155.12, 67555.328), (17, 288.79, 4562.452), (16, 198.04, 62894.029),
		(14, 199.76, 31436.921), (12, 95.39, 14577.848), (12, 287.11, 31931.756), (12, 320.81, 34777.259), (9, 227.73, 1222.114), (8, 15.45, 16859.074)
	]

	/// The moment a pretend day stands for, in the person's time zone.
	public static func date(for pretend: PretendDay, now: Date, calendar: Calendar, isSouthern: Bool = false) -> Date {
		let year = calendar.component(.year, from: now)
		func at(_ month: Int, _ day: Int) -> Date {
			calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? now
		}
		func day(where matches: (Date) -> Bool) -> Date {
			(0..<366).lazy.compactMap { calendar.date(byAdding: .day, value: $0, to: at(1, 1)) }.first(where: matches) ?? now
		}
		if let season = pretend.season {
			return day { Self.season(startingOn: $0, calendar: calendar, isSouthern: isSouthern) == season }
		}
		switch pretend {
		case .newYearsDay: return at(1, 1)
		case .independenceDay: return at(7, 4)
		case .autumn: return at(10, 15)
		case .halloween: return at(10, 31)
		case .december: return at(12, 15)
		case .christmas: return at(12, 25)
		case .hanukkah: return day { isHanukkah($0, hour: 12, calendar: calendar) }
		case .eid: return day { isEid($0, calendar: calendar) }
		case .lastDayOfMonth:
			let parts = calendar.dateComponents([.month], from: now)
			return at(parts.month ?? 1, calendar.range(of: .day, in: .month, for: now)?.last ?? 28)
		default: return now
		}
	}

	/// A `YYYY-MM-DD` launch argument, read as noon that day.
	public static func date(argument: String, calendar: Calendar) -> Date? {
		CivilDate.date(argument, calendar: calendar).flatMap { calendar.date(byAdding: .hour, value: 12, to: $0) }
	}
}

/// Which touches are switched on. Appearance › "Seasonal touches" is the
/// master switch, with one switch per touch under it.
public enum SeasonalSettings {
	public static let enabledKey = "seasonal.enabled"

	/// Regions mostly south of the equator, where December is summer: frost starts off and the seasons swap.
	static let southernRegions: Set<String> = [
		"AR", "AU", "BO", "BR", "BW", "CL", "FJ", "LS", "MG", "MU", "MW", "MZ", "NA", "NZ", "PE", "PY", "SZ", "UY", "ZA", "ZM", "ZW"
	]

	public static func isSouthern(region: String?) -> Bool {
		region.map { southernRegions.contains($0.uppercased()) } ?? false
	}

	public static func defaultIsOn(_ layer: SeasonalLayer, region: String?) -> Bool {
		switch layer {
		case .snow: !isSouthern(region: region)
		case .independenceDay: region?.uppercased() == "US"
		case .christmas, .hanukkah, .eid: false
		default: true
		}
	}

	/// Every seasonal preference as it's stored, to tell when one changes.
	public static func stored(in defaults: UserDefaults = AppPreferences.store) -> [String] {
		([enabledKey, PretendDay.storageKey] + SeasonalLayer.allCases.map(\.storageKey)).map { key in
			defaults.object(forKey: key).map { "\($0)" } ?? ""
		}
	}

	public static func isOn(_ layer: SeasonalLayer, in defaults: UserDefaults = AppPreferences.store, region: String? = Locale.current.region?.identifier) -> Bool {
		guard defaults.object(forKey: enabledKey) as? Bool ?? true else { return false }
		return defaults.object(forKey: layer.storageKey) as? Bool ?? defaultIsOn(layer, region: region)
	}
}

public struct SeasonalState: Equatable, Sendable {
	/// The coin is dated for this many days of January.
	static let datedDays = 10

	public let layers: Set<SeasonalLayer>
	/// The budget's age on its birthday, for its stamp and the switcher's subtitle.
	public let budgetAge: UInt32?
	public let season: Season?
	/// The year whose Wrapped is open, in December.
	public private(set) var wrappedYear: Int?
	/// The seasonal clock's day, `YYYY-MM-DD`.
	public let day: String
	/// Whether "Pretend it's" or the launch argument moved the clock.
	public let isPretend: Bool

	public static let none = SeasonalState(layers: [], budgetAge: nil)

	public init(layers: Set<SeasonalLayer>, budgetAge: UInt32?, season: Season? = nil, wrappedYear: Int? = nil, day: String = CivilDate.text(Date()), isPretend: Bool = false) {
		self.layers = layers
		self.budgetAge = budgetAge
		self.season = season
		self.wrappedYear = wrappedYear
		self.day = day
		self.isPretend = isPretend
	}

	private var month: Month? { Month(date: day) }
	private var dayOfMonth: Int { Int(day.suffix(2)) ?? 0 }

	/// The one thing on the coin: a one-day holiday, then Halloween or July 4,
	/// the New Year, the first day of a season, and December last.
	public var coin: (layer: SeasonalLayer, side: CoinSide)? {
		if layers.contains(.christmas) { return (.christmas, .tree) }
		if layers.contains(.eid) { return (.eid, .crescent) }
		if layers.contains(.hanukkah) { return (.hanukkah, .dreidel) }
		if layers.contains(.halloween) { return (.halloween, .pumpkin) }
		if layers.contains(.independenceDay) { return (.independenceDay, .firework) }
		if layers.contains(.newYear), dayOfMonth <= Self.datedDays, let month { return (.newYear, .year(Int(month.year))) }
		if layers.contains(.seasonStart), let season { return (.seasonStart, season == .winter ? .snowflake : .season(season)) }
		if layers.contains(.snow) { return (.snow, .snowflake) }
		return nil
	}

	/// What a one-time effect records once it has played, so it plays once per event.
	/// A touch that lasts days counts by its year, the rest by day. `nil` while it's off.
	public func marker(for layer: SeasonalLayer) -> String? {
		guard layers.contains(layer) else { return nil }
		switch layer {
		case .snow, .newYear, .autumnLeaves, .hanukkah, .wrappedRibbon: return String(day.prefix(4))
		default: return day
		}
	}

	/// Ties the ribbon while Wrapped has this December's year among `years`.
	public mutating func openWrapped(in years: [Int]) {
		wrappedYear = month.map { Int($0.year) }.flatMap { layers.contains(.wrappedRibbon) && years.contains($0) ? $0 : nil }
	}

	public func rollsYear(_ shown: Month) -> Bool {
		layers.contains(.newYear) && shown == month
	}

	public func turnsCorner(_ shown: Month) -> Bool {
		layers.contains(.monthEnd) && shown == month
	}

	/// The real clock, unless a launch argument or "Pretend it's" moves it.
	/// Only the touches read this date; the budget's own today is `AppClock`.
	public static func resolve(
		now: Date = Date(),
		calendar: Calendar = .current,
		budgetAge: UInt32?,
		defaults: UserDefaults = AppPreferences.store,
		argument: String? = UserDefaults.standard.string(forKey: PretendDay.argumentKey),
		region: String? = Locale.current.region?.identifier
	) -> SeasonalState {
		let isSouthern = SeasonalSettings.isSouthern(region: region)
		let pretend = defaults.string(forKey: PretendDay.storageKey).flatMap(PretendDay.init(rawValue:)) ?? .real
		let date = argument.flatMap { SeasonalCalendar.date(argument: $0, calendar: calendar) }
			?? SeasonalCalendar.date(for: pretend, now: now, calendar: calendar, isSouthern: isSouthern)
		let age = pretend == .budgetBirthday ? max(budgetAge ?? 1, 1) : budgetAge
		let layers = SeasonalCalendar.layers(at: date, calendar: calendar, budgetAge: age, isSouthern: isSouthern)
			.filter { SeasonalSettings.isOn($0, in: defaults, region: region) }
		return SeasonalState(
			layers: layers,
			budgetAge: layers.contains(.budgetBirthday) ? age : nil,
			season: layers.contains(.seasonStart) ? SeasonalCalendar.season(startingOn: date, calendar: calendar, isSouthern: isSouthern) : nil,
			day: CivilDate.text(date, calendar: calendar),
			isPretend: argument != nil || pretend != .real
		)
	}
}

/// Remembers which one-time effects have played. A preview records in its own
/// slot, so previewing never uses up the real event.
public struct SeasonalPlays {
	private let defaults: UserDefaults

	public init(_ defaults: UserDefaults = AppPreferences.store) {
		self.defaults = defaults
	}

	private func key(_ effect: String, isPreview: Bool) -> String {
		"seasonal.\(isPreview ? "previewed" : "played").\(effect)"
	}

	public func isDue(_ effect: String, marker: String, isPreview: Bool) -> Bool {
		defaults.string(forKey: key(effect, isPreview: isPreview)) != marker
	}

	public func record(_ effect: String, marker: String, isPreview: Bool) {
		defaults.set(marker, forKey: key(effect, isPreview: isPreview))
	}

	/// Lets every preview play again, for a new "Pretend it's" day.
	public func forgetPreviews() {
		for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("seasonal.previewed.") { defaults.removeObject(forKey: key) }
	}
}

public enum SeasonalWords {
	public static let masterTitle = "Seasonal touches"
	public static let masterHelp = "Small drawings in the sidebar and the month title on holidays and at the turn of each season."
	public static let pretendTitle = "Pretend it's"
	public static let pretendHelp = "Shows the seasonal touches as they'd look on that day."

	public static func birthday(_ age: UInt32) -> String {
		age == 1 ? "One year old today" : "\(age) years old today"
	}
}
