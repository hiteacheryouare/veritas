import Foundation
import VeritasCore

/// Where the app's own preferences live: the standard defaults, or a
/// throwaway suite that UI test launches swap in so they never touch real ones.
public enum AppPreferences {
	nonisolated(unsafe) public static var store: UserDefaults = defaultStore()

	/// The key prefixes these preferences use, so a test launch can seed them from its arguments.
	public static let keyPrefixes = ["sidebar.", "budget.", "dates.", "nudges.", "bills.", "seasonal.", "celebrate.", "details.", "reports.", ExperienceLevel.storageKey]

	#if DEBUG
	private static let testFolder = FileManager.default.temporaryDirectory.appending(path: "veritas-unit-test-prefs-\(getpid())", directoryHint: .isDirectory)
	#endif

	private static func defaultStore() -> UserDefaults {
		#if DEBUG
		// A unit test process starts from an empty suite of its own, in a
		// temporary folder that goes with it, so runs side by side never share one.
		if ["swiftpm-testing-helper", "xctest"].contains(ProcessInfo.processInfo.processName) {
			try? FileManager.default.removeItem(at: testFolder)
			try? FileManager.default.createDirectory(at: testFolder, withIntermediateDirectories: true)
			atexit { try? FileManager.default.removeItem(at: AppPreferences.testFolder) }
			if let defaults = UserDefaults(suiteName: testFolder.appending(path: "prefs").path(percentEncoded: false)) { return defaults }
		}
		#endif
		return .standard
	}
}

#if DEBUG
/// Preferences kept in memory only, for tests that change a setting without
/// reaching any other test or the next run.
public final class InMemoryDefaults: UserDefaults, @unchecked Sendable {
	private var values: [String: Any] = [:]

	public init() {
		super.init(suiteName: nil)!
	}

	override public func object(forKey key: String) -> Any? { values[key] }
	override public func set(_ value: Any?, forKey key: String) { values[key] = value }
	override public func set(_ value: Bool, forKey key: String) { values[key] = value }
	override public func set(_ value: Int, forKey key: String) { values[key] = value }
	override public func removeObject(forKey key: String) { values[key] = nil }
	override public func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
	override public func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
	override public func string(forKey key: String) -> String? { values[key] as? String }
	override public func dictionaryRepresentation() -> [String: Any] { values }
}
#endif

/// How much plain-English help the app shows. Onboarding's "Have you budgeted
/// this way before?" sets it; Settings, Celebrations & nudges changes it later.
/// Someone who skipped onboarding gets the middle.
public enum ExperienceLevel: String, CaseIterable, Sendable, Identifiable {
	case new
	case some
	case experienced

	public static let storageKey = "experienceLevel"
	public static let `default` = ExperienceLevel.some

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .new: "New to budgeting"
		case .some: "Some experience"
		case .experienced: "Experienced"
		}
	}

	/// What Settings says each level shows.
	public var detail: String {
		switch self {
		case .new: "Short explanations under the main parts of each screen, and an ⓘ beside terms you might not know."
		case .some: "An ⓘ beside terms you might not know, which explains the term when you click it."
		case .experienced: "No extra help on screen, just the tooltip on each control."
		}
	}

	/// Short explanations written into the screen.
	public var showsExplainers: Bool { self == .new }

	/// The small ⓘ buttons that open an explanation.
	public var showsWhatsThis: Bool { self != .experienced }

	/// Whether a Details starts open, before someone opens or closes one of its kind.
	public var opensDetails: Bool { self == .experienced }

	public init(_ answer: OnboardingFlow.Experience) {
		switch answer {
		case .new: self = .new
		case .some: self = .some
		case .experienced: self = .experienced
		}
	}

	public static func stored(in defaults: UserDefaults = AppPreferences.store) -> ExperienceLevel {
		defaults.string(forKey: storageKey).flatMap(ExperienceLevel.init(rawValue:)) ?? .default
	}
}

/// What a Details hides. Opening or closing one is remembered for its kind, across every page.
public enum DetailsKind: String, CaseIterable, Sendable {
	case suggestion
	case clearing
	case forecast
	case card
	case account
	case tax
	case document

	public var storageKey: String { "details.\(rawValue)" }

	/// Choosing another experience level puts every Details back to how that level starts.
	public static func forgetChoices(in defaults: UserDefaults = AppPreferences.store) {
		for kind in allCases { defaults.removeObject(forKey: kind.storageKey) }
	}
}

public extension DetailsKind {
	/// For a list of cards, where each one opens on its own and only the ones
	/// still to come follow the last choice.
	func startsOpen(at level: ExperienceLevel, in defaults: UserDefaults = AppPreferences.store) -> Bool {
		defaults.object(forKey: storageKey) as? Bool ?? level.opensDetails
	}

	func remember(isOpen: Bool, in defaults: UserDefaults = AppPreferences.store) {
		defaults.set(isOpen, forKey: storageKey)
	}
}

/// The sidebar's sections: their order, the ones hidden, and the screen a
/// budget opens on. Hidden sections stay in the Go menu and Go to Anything.
public struct SidebarLayout: Equatable, Sendable {
	public static let orderKey = "sidebar.order"
	public static let hiddenKey = "sidebar.hidden"
	public static let startScreenKey = "sidebar.startScreen"

	public var order: [Screen]
	public var hidden: Set<Screen>
	public var startScreen: Screen

	public init(order: [Screen] = Screen.sections, hidden: Set<Screen> = [], startScreen: Screen = .budget) {
		self.order = Self.normalized(order)
		var hidden = hidden.intersection(Screen.sections)
		if hidden.count == Screen.sections.count, let first = self.order.first {
			hidden.remove(first)
		}
		self.hidden = hidden
		self.startScreen = Screen.sections.contains(startScreen) ? startScreen : .budget
	}

	/// Reads the stored text. Unknown names drop out. A missing Wallet comes back after Budget, and any other missing section at the end.
	public init(order: String, hidden: String, startScreen: String) {
		self.init(
			order: order.split(separator: ",").compactMap { Screen(rawValue: String($0)) },
			hidden: Set(hidden.split(separator: ",").compactMap { Screen(rawValue: String($0)) }),
			startScreen: Screen(rawValue: startScreen) ?? .budget
		)
	}

	public static func stored(in defaults: UserDefaults = AppPreferences.store) -> SidebarLayout {
		SidebarLayout(
			order: defaults.string(forKey: orderKey) ?? "",
			hidden: defaults.string(forKey: hiddenKey) ?? "",
			startScreen: defaults.string(forKey: startScreenKey) ?? ""
		)
	}

	public func save(to defaults: UserDefaults = AppPreferences.store) {
		defaults.set(order.map(\.rawValue).joined(separator: ","), forKey: Self.orderKey)
		defaults.set(Screen.sections.filter(hidden.contains).map(\.rawValue).joined(separator: ","), forKey: Self.hiddenKey)
		defaults.set(startScreen.rawValue, forKey: Self.startScreenKey)
	}

	/// The sections the sidebar lists, in order.
	public var visible: [Screen] { order.filter { !hidden.contains($0) } }

	/// What the sidebar lists, in order. Accounts brings its combined
	/// registers and account rows, so hiding it hides them too.
	public var entries: [SidebarEntry] {
		visible.flatMap { screen in
			screen == .accounts ? [.section(screen), .combinedRegisters, .accountGroups] : [SidebarEntry.section(screen)]
		}
	}

	/// The screen a budget opens on. A hidden one gives way to the first section shown.
	public var start: Screen {
		visible.contains(startScreen) ? startScreen : (visible.first ?? .budget)
	}

	/// ⌘1 to ⌘9 follow the sidebar's order; a hidden section has no shortcut.
	public func shortcutNumber(of screen: Screen) -> Int? {
		visible.firstIndex(of: screen).map { $0 + 1 }
	}

	public func isHidden(_ screen: Screen) -> Bool { hidden.contains(screen) }

	/// Hiding the last visible section is refused, so the sidebar never goes empty.
	public mutating func setHidden(_ screen: Screen, _ isHidden: Bool) {
		guard Screen.sections.contains(screen) else { return }
		if isHidden {
			guard visible.count > 1 || !visible.contains(screen) else { return }
			hidden.insert(screen)
		} else {
			hidden.remove(screen)
		}
	}

	public func canMove(_ screen: Screen, by offset: Int) -> Bool {
		guard let index = order.firstIndex(of: screen) else { return false }
		return order.indices.contains(index + offset)
	}

	public mutating func move(_ screen: Screen, by offset: Int) {
		guard canMove(screen, by: offset), let index = order.firstIndex(of: screen) else { return }
		order.swapAt(index, index + offset)
	}

	/// Whether the section can move up or down among the ones the sidebar shows.
	public func canMoveVisible(_ screen: Screen, by offset: Int) -> Bool {
		guard let index = visible.firstIndex(of: screen) else { return false }
		return visible.indices.contains(index + offset)
	}

	/// Moves past the next shown section, so a hidden one in between never
	/// makes a click look like it did nothing.
	public mutating func moveVisible(_ screen: Screen, by offset: Int) {
		guard canMoveVisible(screen, by: offset), let index = visible.firstIndex(of: screen) else { return }
		let neighbor = visible[index + offset]
		if offset < 0 {
			place(screen, before: neighbor)
		} else {
			let after = visible.indices.contains(index + offset + 1) ? visible[index + offset + 1] : nil
			place(screen, before: after)
		}
	}

	/// Puts a section just before another, or last when `target` is nil, as a drag in the sidebar drops it.
	public mutating func place(_ screen: Screen, before target: Screen?) {
		guard screen != target, order.contains(screen) else { return }
		order.removeAll { $0 == screen }
		let index = target.flatMap { order.firstIndex(of: $0) } ?? order.endIndex
		order.insert(screen, at: index)
	}

	public mutating func resetOrder() {
		order = Screen.sections
	}

	private static func normalized(_ order: [Screen]) -> [Screen] {
		var seen: [Screen] = []
		for screen in order where Screen.sections.contains(screen) && !seen.contains(screen) {
			seen.append(screen)
		}
		if let budget = seen.firstIndex(of: .budget), !seen.contains(.wallet) { seen.insert(.wallet, at: budget + 1) }
		return seen + Screen.sections.filter { !seen.contains($0) }
	}
}

public enum SidebarEntry: Hashable, Sendable {
	case section(Screen)
	case combinedRegisters
	case accountGroups
}

/// The Budget screen's settings.
public enum BudgetPreferences {
	public static let defaultMonthKey = "budget.defaultMonth"
	public static let lastViewedMonthKey = "budget.lastViewedMonth"
	public static let showsSpentKey = "budget.showsSpent"
	public static let showsBarsKey = "budget.showsBars"
	public static let denseKey = "budget.dense"
	public static let groupsStartCollapsedKey = "budget.groupsStartCollapsed"
	public static let showsHiddenKey = "budget.showsHidden"
	public static let billsShowDetailsKey = "bills.showDetails"

	public enum DefaultMonth: String, CaseIterable, Sendable, Identifiable {
		case current
		case lastViewed

		public var id: String { rawValue }

		public var title: String {
			switch self {
			case .current: "This month"
			case .lastViewed: "The month you last viewed"
			}
		}
	}

	/// The month the Budget screen opens on.
	public static func openingMonth(defaults: UserDefaults = AppPreferences.store, current: Month) -> Month {
		let choice = defaults.string(forKey: defaultMonthKey).flatMap(DefaultMonth.init(rawValue:)) ?? .current
		guard choice == .lastViewed, let text = defaults.string(forKey: lastViewedMonthKey), let month = Month(date: text + "-01") else { return current }
		return month
	}

	public static func rememberViewed(_ month: Month, defaults: UserDefaults = AppPreferences.store) {
		defaults.set(String(format: "%04d-%02d", month.year, month.month), forKey: lastViewedMonthKey)
	}

	public static func bool(_ key: String, defaults: UserDefaults = AppPreferences.store, default fallback: Bool) -> Bool {
		defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
	}
}

/// Dates & numbers: how dates are written, where the week starts, and the
/// month a fiscal year starts in. App preferences, so every budget reads the same.
public enum DatePreferences {
	public static let formatKey = "dates.format"
	public static let weekStartKey = "dates.weekStart"
	public static let fiscalYearStartKey = "dates.fiscalYearStart"

	public enum Format: String, CaseIterable, Sendable, Identifiable {
		case system
		case monthDayYear
		case dayMonthYear
		case yearMonthDay

		public var id: String { rawValue }

		/// The menu's sample, December 16, 2026.
		public var title: String {
			switch self {
			case .system: "Match system (\(Self.sample(.system)))"
			default: Self.sample(self)
			}
		}

		private static func sample(_ format: Format) -> String {
			format.text(year: 2026, month: 12, day: 16, withYear: true)
		}

		/// A date as text. `withYear` false drops the year where the format allows.
		/// The parts are the core's Gregorian civil date. "Match system" writes
		/// it in `calendar`, so a Buddhist or Japanese calendar shows its own year.
		public func text(year: Int, month: Int, day: Int, withYear: Bool, calendar: Calendar = .current) -> String {
			switch self {
			case .system:
				let date = calendar.civil.date(from: DateComponents(year: year, month: month, day: day)) ?? .now
				let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
				return withYear ? date.formatted(style.month(.abbreviated).day().year()) : date.formatted(style.month(.abbreviated).day())
			case .monthDayYear:
				return withYear ? String(format: "%02d/%02d/%04d", month, day, year) : String(format: "%02d/%02d", month, day)
			case .dayMonthYear:
				return withYear ? String(format: "%02d/%02d/%04d", day, month, year) : String(format: "%02d/%02d", day, month)
			case .yearMonthDay:
				return String(format: "%04d-%02d-%02d", year, month, day)
			}
		}

		public func text(_ date: Date, withYear: Bool, calendar: Calendar = .current) -> String {
			let parts = calendar.civil.dateComponents([.year, .month, .day], from: date)
			return text(year: parts.year ?? 0, month: parts.month ?? 1, day: parts.day ?? 1, withYear: withYear, calendar: calendar)
		}
	}

	public enum WeekStart: String, CaseIterable, Sendable, Identifiable {
		case system
		case sunday
		case monday
		case saturday

		public var id: String { rawValue }

		public var title: String {
			switch self {
			case .system: "Match system"
			case .sunday: "Sunday"
			case .monday: "Monday"
			case .saturday: "Saturday"
			}
		}

		/// `Calendar.firstWeekday`: 1 is Sunday.
		public func firstWeekday(system: Int = Calendar.current.firstWeekday) -> Int {
			switch self {
			case .system: system
			case .sunday: 1
			case .monday: 2
			case .saturday: 7
			}
		}
	}

	public static var format: Format { stored(formatKey, default: .system) }
	public static var weekStart: WeekStart { stored(weekStartKey, default: .system) }

	/// 1 for January.
	public static var fiscalYearStart: Int {
		let month = AppPreferences.store.integer(forKey: fiscalYearStartKey)
		return (1...12).contains(month) ? month : 1
	}

	/// The date formats Actual has (`dc/components/settings/Format.tsx:21-28`).
	private static let actualFormats = ["MM/dd/yyyy", "dd/MM/yyyy", "yyyy-MM-dd", "MM.dd.yyyy", "dd.MM.yyyy", "dd-MM-yyyy"]

	/// The closest format Actual has, or `nil` when it has none like it.
	public static func actualFormat(_ format: Format, locale: Locale = .current) -> String? {
		switch format {
		case .monthDayYear: return "MM/dd/yyyy"
		case .dayMonthYear: return "dd/MM/yyyy"
		case .yearMonthDay: return "yyyy-MM-dd"
		case .system:
			let local = DateFormatter.dateFormat(fromTemplate: "yyyyMMdd", options: 0, locale: locale) ?? ""
			return actualFormats.first { $0 == local }
		}
	}

	/// The calendar every week-shaped view lays out with.
	public static func calendar(_ base: Calendar = .current) -> Calendar {
		var calendar = base
		calendar.firstWeekday = weekStart.firstWeekday(system: base.firstWeekday)
		return calendar
	}

	/// A `YYYY-MM-DD` civil date in the chosen format.
	public static func text(civil: String, withYear: Bool = true, calendar: Calendar = .current) -> String {
		let parts = civil.split(separator: "-").compactMap { Int($0) }
		guard parts.count == 3 else { return civil }
		return format.text(year: parts[0], month: parts[1], day: parts[2], withYear: withYear, calendar: calendar)
	}

	/// Statements, report headings and PDF covers: the long date when dates
	/// follow the system, the chosen format otherwise.
	public static func long(civil: String, calendar: Calendar = .current) -> String {
		guard format == .system else { return text(civil: civil, calendar: calendar) }
		return CivilDate.date(civil, calendar: calendar)?.formatted(.dateTime.month(.wide).day().year()) ?? civil
	}

	public static func long(_ date: Date, calendar: Calendar = .current) -> String {
		format == .system ? date.formatted(date: .long, time: .omitted) : format.text(date, withYear: true, calendar: calendar)
	}

	/// The fiscal year that holds `month`, starting in `startMonth`.
	public static func fiscalYear(containing month: Month, startMonth: Int = fiscalYearStart) -> ReportPeriod {
		let start = UInt32(min(max(startMonth, 1), 12))
		let year = month.month >= start ? month.year : month.year - 1
		let first = Month(year: year, month: start)
		return ReportPeriod(first: first, last: first.adding(months: 11))
	}

	/// ST-3.2: the end year of the fiscal year that holds `day` (`YYYY-MM-DD`).
	public static func statementYear(of day: String, startMonth: Int = fiscalYearStart) -> Int {
		let parts = day.split(separator: "-").compactMap { Int($0) }
		guard parts.count >= 2 else { return 0 }
		let start = min(max(startMonth, 1), 12)
		return start > 1 && parts[1] >= start ? parts[0] + 1 : parts[0]
	}

	/// The latest fiscal year that's over in `month`, by the year it ends in.
	public static func lastFullYear(in month: Month, startMonth: Int = fiscalYearStart) -> Int32 {
		fiscalYear(containing: month, startMonth: startMonth).last.year - 1
	}

	/// "2026" on a calendar year, "FY 2026" on a fiscal year, named for the year it ends in.
	public static func yearName(_ year: Int32, startMonth: Int = fiscalYearStart) -> String {
		startMonth == 1 ? "\(year)" : "FY \(year)"
	}

	public static func monthName(_ month: Int) -> String {
		let names = Calendar(identifier: .gregorian).standaloneMonthSymbols
		return names.indices.contains(month - 1) ? names[month - 1] : ""
	}

	private static func stored<Value: RawRepresentable>(_ key: String, default fallback: Value) -> Value where Value.RawValue == String {
		AppPreferences.store.string(forKey: key).flatMap(Value.init(rawValue:)) ?? fallback
	}
}

/// Celebrations & nudges beyond All assigned (`ToBudgetCelebration`).
/// Valuation update reminders join this list with ws/native-model's asset valuations.
public enum NudgePreferences {
	public static let billRemindersKey = "nudges.billReminders"
	public static let billReminderDaysKey = "nudges.billReminderDays"
	public static let billReminderDayChoices = [1, 3, 7]

	public static func remindsAboutBills(defaults: UserDefaults = AppPreferences.store) -> Bool {
		BudgetPreferences.bool(billRemindersKey, defaults: defaults, default: true)
	}

	public static func billReminderDays(defaults: UserDefaults = AppPreferences.store) -> Int {
		let days = defaults.integer(forKey: billReminderDaysKey)
		return billReminderDayChoices.contains(days) ? days : 3
	}
}

public extension ActualExportOptions {
	/// How this app writes dates, for a budget Actual has no date settings for.
	static func following(_ format: DatePreferences.Format, _ weekStart: DatePreferences.WeekStart, addingNotes: Bool) -> Self {
		// Actual counts days from 0 for Sunday, and `Calendar` from 1.
		ActualExportOptions(noteLines: addingNotes, dateFormat: DatePreferences.actualFormat(format), firstDayOfWeek: String(weekStart.firstWeekday() - 1))
	}
}
